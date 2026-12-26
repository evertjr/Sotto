import UIKit
import WebKit
import os.log

private let logger = Logger(subsystem: "com.sotto.app", category: "WebMicrophone")

/// Records the microphone from inside the keyboard.
///
/// iOS refuses to record from a keyboard extension, but WebKit records in its own process. So a tiny,
/// invisible web view opens the microphone and sends the audio back here. It has to stay in the
/// keyboard's window, because WebKit slows down web views that aren't on screen.
///
/// Based on the capture in Hex (MIT License). See THIRD_PARTY_NOTICES.md.
final class WebMicrophone: NSObject {
    enum Failure {
        /// The microphone isn't allowed in Sotto's settings.
        case notAllowed
        /// Another app is using it, or WebKit can't record here (Lockdown Mode, for example).
        case unavailable
    }

    enum Event {
        /// The microphone is open. Samples follow at this rate.
        case started(sampleRate: Double)
        /// 16-bit mono samples, and how loud they are from 0 to 1.
        case samples(Data, rms: Float)
        /// Recording ended: `stop` was called, or iOS took the microphone away.
        case stopped
        case failed(Failure)
    }

    /// One web view for the whole process. Making one for every keyboard that opens leaks the old ones.
    static let shared = WebMicrophone()

    private let webView: WKWebView
    private var isPageLoaded = false
    private var sessionID = 0
    private var onEvent: ((Event) -> Void)?
    private var heartbeat: Timer?

    private override init() {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        super.init()

        configuration.userContentController.add(self, name: "sotto")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        webView.alpha = 0.01
        loadPage()
    }

    /// Puts the web view in `host`, so it's ready before the first dictation. This doesn't open the microphone.
    func attach(to host: UIView) {
        guard webView.superview !== host else { return }
        host.addSubview(webView)
    }

    /// Takes the web view out of `host`, unless a newer keyboard already has it.
    func detach(from host: UIView) {
        guard webView.superview === host else { return }
        webView.removeFromSuperview()
    }

    func start(onEvent: @escaping (Event) -> Void) {
        sessionID += 1
        self.onEvent = onEvent
        startHeartbeat()
        // Otherwise the page starts it as soon as it loads.
        guard isPageLoaded else { return }
        run("startRecording(\(sessionID))")
    }

    /// Ends the recording. The last samples still arrive before the `stopped` event.
    func stop() {
        guard isPageLoaded else {
            end(with: .stopped)
            return
        }
        run("stopRecording(\(sessionID), false)")
    }

    /// Closes the microphone right away, without any more events.
    func cancel() {
        guard onEvent != nil else { return }
        end(with: nil)
        run("stopRecording(\(sessionID), true)")
    }

    private func end(with event: Event?) {
        let handler = onEvent
        onEvent = nil
        heartbeat?.invalidate()
        heartbeat = nil
        guard let event else { return }
        handler?(event)
    }

    /// The page closes the microphone by itself when these stop, so it never outlives the keyboard.
    private func startHeartbeat() {
        heartbeat?.invalidate()
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.run("beat()")
            }
        }
    }

    private func run(_ script: String) {
        guard isPageLoaded else { return }
        webView.evaluateJavaScript("\(script); null") { _, error in
            guard let error else { return }
            logger.error("Capture script failed: \(error.localizedDescription)")
        }
    }

    private func loadPage() {
        isPageLoaded = false
        // WebKit only allows the microphone on secure pages. `.invalid` never resolves, so nothing is fetched.
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://sotto.invalid/"))
    }
}

// MARK: - WebKit

extension WebMicrophone: WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isPageLoaded = true
        logger.info("Capture page is ready")
        if onEvent != nil {
            run("startRecording(\(sessionID))")
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        logger.error("WebKit ended the capture page")
        end(with: .stopped)
        loadPage()
    }

    /// Skips WebKit's own prompt. The microphone permission in Sotto's settings still applies.
    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String,
              body["id"] as? Int == sessionID else { return }

        switch type {
        case "started":
            guard let sampleRate = body["sampleRate"] as? Double else { return }
            onEvent?(.started(sampleRate: sampleRate))
        case "samples":
            guard let encoded = body["samples"] as? String,
                  let samples = Data(base64Encoded: encoded),
                  let rms = body["rms"] as? Double else { return }
            onEvent?(.samples(samples, rms: Float(rms)))
        case "stopped":
            end(with: .stopped)
        case "failed":
            let name = body["name"] as? String ?? "unknown"
            logger.error("Couldn't open the microphone: \(name)")
            end(with: .failed(name == "NotAllowedError" ? .notAllowed : .unavailable))
        default:
            break
        }
    }
}

// MARK: - Page

private extension WebMicrophone {
    static let page = """
    <!doctype html><meta charset="utf-8"><script>
    let current = null;
    let lastBeat = 0;

    const post = (message) => webkit.messageHandlers.sotto.postMessage(message);
    const beat = () => { lastBeat = Date.now(); };

    function release(session) {
      clearInterval(session.timer);
      if (session.processor) session.processor.disconnect();
      if (session.source) session.source.disconnect();
      if (session.stream) session.stream.getTracks().forEach((track) => track.stop());
      if (session.context) session.context.close().catch(() => {});
    }

    function finish(session, message) {
      if (session.isDone) return;
      session.isDone = true;
      if (current === session) current = null;
      release(session);
      post({ id: session.id, ...message });
    }

    function send(session, input) {
      const samples = new Int16Array(input.length);
      let sum = 0;
      for (let i = 0; i < input.length; i++) {
        const sample = Math.max(-1, Math.min(1, input[i]));
        sum += sample * sample;
        samples[i] = sample < 0 ? sample * 0x8000 : sample * 0x7fff;
      }
      const bytes = String.fromCharCode.apply(null, new Uint8Array(samples.buffer));
      post({ id: session.id, type: "samples", samples: btoa(bytes), rms: Math.sqrt(sum / input.length) });
    }

    // Runs while recording. Another sound (a call, an alarm) can pause the audio or end the
    // track, and the keyboard can go away without saying so.
    function check(session) {
      const track = session.stream.getAudioTracks()[0];
      const isAlone = Date.now() - lastBeat > 5000;
      if (isAlone || !track || track.readyState === "ended") return finish(session, { type: "stopped" });
      if (session.context.state !== "running") session.context.resume().catch(() => {});
    }

    async function startRecording(id) {
      if (current) finish(current, { type: "stopped" });
      const session = { id };
      current = session;
      beat();
      try {
        if (navigator.audioSession) navigator.audioSession.type = "play-and-record";
        session.stream = await navigator.mediaDevices.getUserMedia({
          audio: { channelCount: 1, echoCancellation: false, noiseSuppression: false, autoGainControl: false },
        });
        if (session.isDone) return release(session);

        session.context = new AudioContext({ sampleRate: 16000 });
        await session.context.resume();
        if (session.isDone) return release(session);

        session.source = session.context.createMediaStreamSource(session.stream);
        session.processor = session.context.createScriptProcessor(1024, 1, 1);
        session.processor.onaudioprocess = (event) => {
          if (session.isDone) return;
          send(session, event.inputBuffer.getChannelData(0));
          if (session.isStopping) finish(session, { type: "stopped" });
        };
        post({ id, type: "started", sampleRate: session.context.sampleRate });
        session.source.connect(session.processor);
        session.processor.connect(session.context.destination);
        session.timer = setInterval(() => check(session), 250);
      } catch (error) {
        finish(session, { type: "failed", name: (error && error.name) || "unknown" });
      }
    }

    // The processor still holds the end of the last word, so a stop waits for that buffer.
    function stopRecording(id, isDiscarding) {
      const session = current;
      if (!session || session.id !== id) return;
      if (isDiscarding || !session.processor) return finish(session, { type: "stopped" });
      session.isStopping = true;
      setTimeout(() => finish(session, { type: "stopped" }), 250);
    }
    </script>
    """
}
