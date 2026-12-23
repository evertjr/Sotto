# Sotto

Minimal voice dictation for macOS. Hold a hotkey, speak, release — text is inserted at the cursor. Runs entirely on-device.

## Project layout

```
Sotto/
├── App/              UserDefaultsKeys, AppConstants, app entry
├── Core/             DictationCoordinator, ModelManager, transcription engines, AudioCaptureService, AIService
├── Indicator/        Floating pill + Dynamic Island indicators (recording UI)
├── Resources/        Localizable.xcstrings, sounds, etc.
├── Services/         TextInsertionService, HotkeyService, AudioDeviceService
├── Settings/         Settings window views (General, Shortcut, Model, Transcribe, AI, About)
└── SottoApp.swift    App entry, windows, and the menu bar menu (`MenuBarContentView`)
```

`DictationCoordinator` is the `@Observable` orchestrator — the rest of the app reads state from it via `@Environment`.

The selected Settings tab is persisted (`UserDefaultsKeys.selectedSettingsTab`, `SettingsTab` in `SettingsView.swift`), so menu items can deep-link to a tab by setting it before opening the window.

## Transcription engines

Four backends behind the `TranscriptionEngine` protocol in `Core/ModelManager.swift`:

- **WhisperKitEngine**: `argmaxinc/WhisperKit`. Multilingual. Reads vocabulary keywords from `UserDefaults` and passes them as `promptTokens` on `DecodingOptions` for keyword biasing.
- **ParakeetEngine**: `FluidInference/FluidAudio` (`AsrManager`). CoreML on the Neural Engine. Ships Parakeet v2, Ultra (retrained v3, 25 languages, the most accurate) and Phonon-2 (English, fastest). **No vocabulary biasing**: FluidAudio's CTC-based custom vocabulary path was tried and removed (see "Rejected: Parakeet vocabulary boosting" below).
- **CohereEngine**: FluidAudio's `CoherePipeline`. Cohere Transcribe 2.0 Nano, 14 languages with automatic detection, CoreML on the Neural Engine. Downloads the `base` variant (no word timestamps) and uses the model's `clean` transcript mode, which drops fillers. The model takes no vocabulary or prompt. It sometimes wraps a whole dictation in quotes, so the engine strips them.
- **MLXEngine**: `Blaizzy/mlx-audio-swift` (`MLXAudioSTT`). Qwen3 ASR (0.6B and 1.7B) and SenseVoice. Kept for languages Parakeet doesn't cover, mainly Chinese, Japanese and Korean. Weights download from `mlx-community` on Hugging Face into `Application Support/Models/mlx-audio/`.

Each engine maps `SottoModel.id` to its backend model with an explicit `switch`. Unknown IDs return `nil` (and `loadModel` throws `TranscriptionError.unknownModel`); never fall back to a default model or match on substrings.

**Retiring a model**: remove it from `availableModels` and from the engine's `switch`, add `ModelManager.replacedModelIds` so a saved selection moves to its successor, and have the engine delete the old files on launch (see `ParakeetEngine.retiredVersions`). Never force-unwrap a lookup by model ID. Retired so far: Parakeet v3 (replaced by Ultra in 0.1.5). Nemotron and Moonshine were removed before they shipped.

`ModelManager` swaps the active engine based on the selected model. The coordinator/UI does not branch on engine type — engine-specific behavior belongs inside the engine. The protocol method `transcribe(samples:language:)` stays simple; engines pull their own per-feature config from services or UserDefaults directly.

### MLX threading

MLX is not thread safe. Everything that touches MLX during transcription (building the `MLXArray`, `generate`) runs on `MLXEngine.mlxQueue`, a single serial queue. Don't use `Task.detached` or `DispatchQueue.global` for MLX work: both hand out a different thread per call. Transcription also holds a `ProcessInfo` activity, because Sotto is an `LSUIElement` app and is eligible for App Nap while another app is frontmost during push-to-talk.

### Dependency pins

FluidAudio is pinned to a minor version (`upToNextMinorVersion`). WhisperKit still tracks `main`; upstream renamed it to `argmax-oss-swift` at v1.0.0 with breaking API changes, so moving it is its own task.

mlx-audio-swift is pinned to exactly 0.1.4, which keeps mlx-swift on 0.31.6. Its only follow-up, 0.1.5, just moves to mlx-swift 0.32, whose Metal headers raise about 20 `-Wc++17-extensions` warnings instead of 4. Xcode compiles mlx-swift's shaders for the package's own macOS 14 minimum, and an app project can't change a package's compiler flags. Those 4 remaining warnings come from mlx-swift itself (ml-explore/mlx-swift#342); don't try to fix them in Sotto. Revisit the pin once that issue is closed, and don't "Update to Latest Package Versions" without checking that mlx-swift stays on 0.31.

### Rejected: Parakeet vocabulary boosting

We implemented FluidAudio's `CtcKeywordSpotter` + `VocabularyRescorer` flow (a separate ~97 MB English CTC encoder runs alongside the TDT decoder, then dynamic-programming rescoring substitutes keywords). The pipeline wired correctly and ran end-to-end, but real-world tests showed near-zero replacements: the English-only CTC encoder gives weak signals on Portuguese audio, and even on English audio the boost wasn't enough to fix names that the base model got wrong.

Net result: 97 MB download + extra runtime cost + extra UI surface for a feature that didn't measurably help users. We removed it and kept only the WhisperKit `promptTokens` path, which is free (no extra model, just a parameter) and works.

**Don't re-add this without a real evaluation showing meaningful improvement on a held-out audio set.** The README example in FluidAudio's docs (`asrManager.transcribe(audioSamples, customVocabulary: ...)`) suggests an easy path that doesn't actually exist on `AsrManager` — only on `SlidingWindowAsrManager`, which is streaming-oriented and wraps the same encoder + rescorer pieces.

## Dynamic Island indicator

`IslandIndicator` grows out of the notch on notched Macs (a cutout at least 150pt wide). Everywhere else, including Dynamic Island Macs with only a camera hole, it's a capsule floating below the top edge. Don't detect Macs by model identifier.

The glass is `IslandGlass`: `NSGlassEffectView` with private `_variant` (11, `bubbles`), `_subvariant` (`siriSnippet`) and `_setPath:`, called through the runtime with type-encoding checks. SwiftUI's `glassEffect` renders frosted in our panel. `IslandPanel` overrides the private `_hasActiveAppearance` hooks, because glass renders flat in a window that never becomes key. Both are private API: fine for Sparkle distribution, not the Mac App Store. Other variants (`dock`, `avplayer`, `controlCenter`, `loupe`) were tried and rejected.

## Localization

Strings are localized via `Sotto/Resources/Localizable.xcstrings` (Xcode String Catalog).

**Supported languages**: `de`, `es`, `fr`, `ja`, `pt-BR`, `zh-Hans` (plus `en` source). The list lives in `AppLanguage.supported` in `Settings/GeneralSettingsView.swift`.

**When you add or change a user-facing string**:

1. Wrap it in `Text(...)`, `LocalizedStringKey`, or any SwiftUI API that auto-extracts (most do — `Section`, `TextField` label, `Picker`, etc.).
2. Open `Localizable.xcstrings` and add an entry with translations for **all six** languages above. Match the existing format:
   ```json
   "Your new string" : {
     "localizations" : {
       "de" : { "stringUnit" : { "state" : "translated", "value" : "..." } },
       "es" : { ... },
       "fr" : { ... },
       "ja" : { ... },
       "pt-BR" : { ... },
       "zh-Hans" : { ... }
     }
   }
   ```
3. Insert the entry alphabetically (case-insensitive). Validate the file is still valid JSON.
4. Don't add `"extractionState" : "stale"` to new entries — that flag is set by Xcode for strings no longer found in code.

Some existing strings in the catalog only have an auto-generated comment with no translations — those fall back to English. Don't follow that pattern for new strings; translate them.

**User-visible strings**: prefer plain English in code. The catalog is the only place that holds translations.

## Conventions

- Swift, SwiftUI, `@Observable` (no `ObservableObject`/`@Published`).
- `@MainActor` on UI-touching types; engines and services are explicit about isolation.
- `UserDefaults` keys live in `App/UserDefaultsKeys.swift` — never inline string keys.
- Persisted properties on the coordinator follow the `didSet { UserDefaults.standard.set(...) }` pattern.
- New persisted settings need: a key in `UserDefaultsKeys`, a property on `DictationCoordinator` (loaded in `init`), and a UI binding via `@Bindable`.

## Don't

- Don't run build/test commands or start a dev process — the user does that.
- Don't add new top-level dependencies without checking with the user first.
- Don't introduce a per-engine branching path in coordinator/UI code; push engine differences into the engine.
