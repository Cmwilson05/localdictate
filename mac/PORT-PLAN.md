# LocalDictate in-process port - build plan

Status: **draft for the user's review. Build NOT approved.** Nothing here runs until the coordinator says the user approved it.

Goal: the Mac menu bar app keeps its Control-Space behaviour, menu and paste, but records and transcribes in-process with the iPhone app's engine (FluidAudio 0.18.6, Cohere Transcribe 2.0 Nano q8, clean mode, English). No Python, no server, no ffmpeg. Both apps get the same audio retention rule.

## 0. Ground rules for the builder

- `S=/private/tmp/claude-505/s/962232231472/scratchpad`, `M=~/Developer/LocalDictate`, `I=~/Developer/LocalDictateiOS`, `BIN=$M/build/LocalDictate.app/Contents/MacOS/LocalDictate`, `UDID=3ED63688-EA21-41F1-B53A-18089D003057` (iPhone 18 Pro simulator).
- Write only to:
  - `$M/` and `$I/`
  - `$S/port/`
  - `~/Library/Application Support/LocalDictate/` (the model, step 6)
  - SwiftPM and Xcode caches and build folders
  - simulator containers, as a side effect
- Never:
  - install to or run on a physical device. Every `xcodebuild` uses `-destination 'platform=iOS Simulator,id=$UDID'`; no `devicectl`.
  - record from the Mac microphone. In particular:
    - no hotkey presses;
    - no test ever constructs `Recorder` or calls `AVCaptureDevice.requestAccess`;
    - the CLI modes of 4.7 never touch audio input;
    - never tap Record in the simulator.
  - synthesize keystrokes or set the clipboard. `PasteQueue` is not exercised.
  - call `AXIsProcessTrustedWithOptions` with prompt.
  - touch any of the following:
    - the Shortcuts library;
    - the Obsidian vault;
    - System Settings or TCC (privacy settings);
    - `~/.local`, `~/Developer/cohere-transcribe-ui` or `~/.cache/huggingface`;
    - `~/Library/Application Support/ptt-dictate`.
  - install anything system-wide (no brew, no sudo).
- The user is using the installed app live:
  - Do not run `./build.sh --install` or `open` any LocalDictate.app.
  - Do not quit or kill `/Applications/LocalDictate.app`.
  - The only GUI run is step 7, started and killed by its own pid.
- Do not run section 9 (cleanup). Only document it.
- Every `swift build`, `swift test` and `swift package` command gets `--disable-keychain`. Run them with a long tool timeout (up to 15 min; FluidAudio takes about 3 min to compile). If one sits on `Downloading binary artifact` for more than 2 minutes, stop and report (D4).
- Git: commit locally in each repo after each step that passes. Messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. **No push**: both repos have GitHub remotes and the user has not approved pushing.
- Hyphens, never em dashes, in everything you write. Check added lines only, because the iPhone PLAN.md already contains one: `git diff HEAD~1 | grep '^+' | grep -c "$(printf '\342\200\224')"` is 0.
- If something here turns out to be impossible, stop and report. Do not redesign it.

## 1. Decisions (fixed)

| # | Decision | Reason |
|---|---|---|
| D1 | Shared code lives in the iPhone repo's `Core/` package. It gets a second library, `DictateEngine` (`Core/Sources/DictateEngine/`), holding Recorder, TranscriptionEngine, AudioFileLoader and ModelInstaller, which move out of the iPhone app. The Mac package depends on it with `.package(path: "../LocalDictateiOS/Core")`. The iPhone app keeps compiling Core files by path (its D3) and adds the Engine folder through `tools/genproj.py`. | One copy of the engine. The iPhone repo stays fully standalone; the Mac repo needs the sibling checkout (both are local; `build.sh` checks for it). A third shared repo would make both depend on a sibling for no gain. Switching the iPhone app to a package reference would need `import` edits in every file, and a pbxproj package reference cannot set traits (D3). |
| D2 | Engine files compile two ways: as module `DictateEngine` (Mac, SwiftPM) and straight into the iPhone app module (Xcode). Each starts with `#if canImport(DictateCore)` / `import DictateCore` / `#endif`. UIKit code sits under `#if os(iOS)`. Everything the apps call is `public`, including explicit `public init`s for public structs. | No iPhone file needs a new import, and the iPhone behaviour is unchanged. |
| D3 | `Core/Package.swift` moves to tools 6.2 with `swiftLanguageModes: [.v5]` and depends on `.package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.6", traits: [])`. Same URL as the iPhone pbxproj. | Cohere never uses NeMo text processing: nothing under `Sources/FluidAudio/ASR/Cohere` references `TextNormalizer`. `traits: []` drops the `NemoTextProcessing` binary target, whose download is where SwiftPM hung, plus the TTS and Diarizer code. Language mode v5 keeps existing Core code compiling unchanged; the toolchain is Swift 6.4.2. The iPhone Xcode build keeps FluidAudio's default traits, so it is unchanged. |
| D4 | Hang guards: `--disable-keychain` on every SwiftPM command. If SwiftPM still wants the artifact, it is already in `~/Library/Caches/org.swift.swiftpm/artifacts/` (checksum `fdfebc5c...`, 94 MB), where the earlier FluidAudio CLI build fetched it "from cache". | The hang was a keychain credential lookup while downloading that artifact. |
| D5 | Mac minimum is macOS 15.0 (Core declares it). `LSMinimumSystemVersion` 15.0, version 0.2 (build 2). | Required by the dependency; this Mac runs 27. |
| D6 | Mac model location: `~/Library/Application Support/LocalDictate/Models/cohere-2.0-nano-q8-98f452ae/`. It uses the same pinned manifest (`ModelManifest.swift`), the same size and SHA-256 check per file with 3 attempts, the same `.partial` folder, atomic rename and `verified.json`. The `Models` folder and the model folder are flagged `isExcludedFromBackup` (Time Machine honours this; check with `tmutil isexcluded`). The download starts by itself at first launch, with progress in the menu. The iPhone path is unchanged (`Application Support/Models/...`), so the phone does not download again. | Application Support is the place for an unsandboxed app's own data. Caches can be purged, which would mean another 530 MB download. |
| D7 | The Mac unloads the model after 10 minutes idle (user decision 12-09, replacing "keep it loaded"). The engine gets an unload delay: `TranscriptionEngine(unloadDelay:)`, default 60 s so the iPhone is unchanged, and the Mac passes 600 s. The Mac calls `engine.setActive(true)` when a dictation or Retry starts and `setActive(false)` when its transcript is written or it fails, so the 10 minutes count from the last finished dictation. A dictation after an unload reloads the model before transcribing; the menu shows "Loading model" meanwhile and the recording is not blocked. Concurrent loads are merged into one (an engine fix that also helps the iPhone). **Reversed later on 12-09:** a reload after a long idle took about 30 s, so the Mac keeps the model loaded (`unloadDelay: nil`). | He cares about memory, and chose the same 10 minutes as the old server's idle stop. Resident memory is still measured in steps 6 and 7 and reported. |
| D8 | The Mac uses the iPhone recording pipeline: Recorder (fresh AVAudioEngine per start, 16 kHz mono segment WAVs, 5 min rollover, PieceCutter), pieces transcribed while recording, the joined text pasted. Recordings use `RecordingStore` under `~/Library/Application Support/LocalDictate/Recordings/<yyyy-MM-dd HHmmss>/` (`recording.json`, `segment-NNN.wav`, `transcript.txt`, `transcript-retry.txt`). | Same code, same crash repair. The old `ptt-dictate/recordings` folder keeps its .txt files (section 9, C8). |
| D9 | While the model is downloading, verifying, missing or failed, the hotkey refuses to record: Basso sound plus the message "The speech model is not ready. See the LocalDictate menu." While it is loading, recording works and pieces wait for the load. | A paste that lands minutes later in whatever has focus is worse than a clear refusal. |
| D10 | Retention rule, in Core `AudioRetention`, for both apps:<br>- Live states (`recording`, `paused`, `finishing`): keep the audio.<br>- Finished with text (`done` and non-empty text), or a successful Retry: delete the audio now.<br>- Failed (`incomplete`), or "no speech found": keep the audio until 1 hour after `finishedAt` (or `createdAt` if missing), then delete it.<br>Deleting removes the WAVs only and sets `audioDeletedAt`. `recording.json` and the transcripts stay until the user deletes the recording. | The user's rule. "No speech" counts as a failure because the silence gate or the model can be wrong, and Retry is the remedy (Q2). |
| D11 | Deletion runs at these points:<br>(a) in finalize, right after `transcript.txt` is written successfully; a write error records the error and deletes nothing;<br>(b) right after a successful Retry writes `transcript-retry.txt`;<br>(c) a sweep at launch, after crash recovery;<br>(d) a sweep every 5 minutes while the app runs (the Mac always; the iPhone while in the foreground), plus on every iPhone `didBecomeActive`.<br>Sweeps skip the live recording and the one being retried. | It covers success, Retry, crashes and the 1-hour expiry, even when the expiry falls while the app is suspended. The first sweep of the new iPhone build deletes the audio of existing finished recordings (Q3). |
| D12 | Paste goes through `PasteQueue`, which is FIFO and on the main actor. For each text it:<br>1. clears `NSPasteboard.general` and calls `setString`;<br>2. posts Cmd-V down and up, built with `CGEventSource(stateID: .privateState)` and flags `.maskCommand`, to `.cghidEventTap`;<br>3. waits 250 ms before the next item.<br>The text stays on the clipboard, as before. Menu "copy" actions use the same queue (copy only, no Cmd-V). | This fixes audit finding 2: there is one clipboard writer, and pastes are serialized. A private event source ignores a held Control key. |
| D13 | **Microphone:** `NSMicrophoneUsageDescription` is kept.<br>- `.notDetermined`: a hotkey press calls `AVCaptureDevice.requestAccess(for: .audio)`, does not record, and shows "Allow the microphone, then press Control-Space again".<br>- `.denied` or `.restricted`: Basso, plus a menu row that opens `x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone`.<br>**Accessibility:** unchanged. The first paste without the grant prompts once per run, and the text stays on the clipboard. | Same bundle id, team and designated requirement, so the existing grants probably carry over (ffmpeg's microphone use was attributed to LocalDictate as the responsible app). The user confirms this in U1. |
| D14 | **Removed:** Shell, ServerManager, ActivityMonitor and Paster; the Start/Stop Server, Open Transcribe Page and Clean/Verbatim menu items; the `mode` default (cleared at launch); `DICTATE_IDLE_SECONDS` and `DICTATE_TEST_START_SERVER`.<br>**Kept:** the hotkey and the tap/hold/Esc rule, the icon, Start at Login, the log and the Accessibility row.<br>**Added:** a model row, a Recent submenu with Retry, and a Microphone row. | User decision 1. There is no server login item to remove (checked: nothing in `~/Library/LaunchAgents`). |
| D15 | Mac Retry is in the Recent submenu. A failed or no-speech item that still has audio runs `engine.transcribeWhole` (35 s sliding window, as iPhone D8), writes `transcript-retry.txt`, copies the text (no paste, because focus is unknown), then deletes the audio. Without audio the item is disabled. | It replaces `ptt-dictate --retry`. |
| D16 | Test hooks that need no microphone:<br>- The Mac binary's CLI modes (4.7).<br>- `DICTATE_TEST_FAIL_PIECES=1` and `DICTATE_TEST_NOW_OFFSET=<seconds>`, honoured only in CLI mode.<br>- `DICTATE_NO_HOTKEY=1` for the GUI smoke test. | They run the real library, engine and retention code on `say` WAVs. |

## 2. Architecture

```
~/Developer/LocalDictateiOS/
  Core/Package.swift                    tools 6.2; products DictateCore, DictateEngine; FluidAudio exact 0.18.6 traits []
  Core/Sources/DictateCore/
    RecordingModels.swift               + finishedAt: Date?, audioDeletedAt: Date?
    AudioRetention.swift                NEW (D10)
    RecordingStore.swift                + retrySucceeded, hasAudio, deleteAudio, sweepAudio
    StatusLine.swift                    + audioDeleted variants
  Core/Sources/DictateEngine/           NEW
    Recorder.swift                      git mv from LocalDictate/Audio/
    TranscriptionEngine.swift           git mv from LocalDictate/Transcription/ (AudioFileLoader split out)
    AudioFileLoader.swift
    ModelInstaller.swift                FileDownloader (from ModelStore.swift) + ModelLocation + ModelInstaller
  Core/Tests/DictateCoreTests/AudioRetentionTests.swift   NEW, + cases in 3 existing test files
  LocalDictate/Transcription/ModelStore.swift   UI state only, calls ModelInstaller
  LocalDictate/DictationController.swift        retention calls, sweep timer, hasAudio/canRetry/audioNote
  LocalDictate/Views/RecordingDetailView.swift, RecordingActions.swift
  tools/genproj.py, README.md, PLAN.md (one note in D17)

~/Developer/LocalDictate/
  Package.swift          tools 6.2; macOS 15; dep path ../LocalDictateiOS/Core; swiftLanguageModes [.v5]
  build.sh, Resources/Info.plist, README.md
  Sources/LocalDictate/
    main.swift  Config.swift  Log.swift  Hotkey.swift (unchanged)
    ModelManager.swift  RecordingLibrary.swift  DictationController.swift
    PasteQueue.swift  StatusMenu.swift  AppDelegate.swift  CLI.swift
    deleted: Shell.swift ServerManager.swift ActivityMonitor.swift Paster.swift
```

Mac flow:
1. Hotkey down: `DictationController.beginRecording()` runs synchronously. It calls `library.create`, then `recorder.begin(folder)` and `recorder.startCapture()`.
2. `recorder.onPiece` hands each piece to `library.register`, which calls `engine.enqueue`.
3. The engine sink calls `library.handleEngine`, which updates `recording.json`.
4. When the last piece is in, `library.finalize` writes `transcript.txt`, applies retention, and calls `onFinished(id, outcome)`.
5. The controller sends the text to `PasteQueue` (for recordings stopped by the hotkey only).

## 3. Shared code (iPhone repo)

### 3.1 Core

- **`Recording`:** add `public var finishedAt: Date?` and `public var audioDeletedAt: Date?`, and add both to `init` as trailing parameters defaulting to nil. The synthesized Codable omits nil keys and decodes missing keys as nil, so old manifests load.
- **`AudioRetention`:**
  ```swift
  public enum AudioRetention {
      public static let failedAudioLifetime: TimeInterval = 3600
      public enum Decision: Equatable, Sendable { case keep, deleteNow, keepUntil(Date) }
      public static func decide(_ r: Recording, retrySucceeded: Bool, now: Date) -> Decision
  }
  ```
  Rules, in order:
  1. `audioDeletedAt != nil`: `.keep`.
  2. Status `recording`, `paused` or `finishing`: `.keep`.
  3. `retrySucceeded`: `.deleteNow`.
  4. Status `.done` and `TranscriptAssembler.text(for: r.pieces)` not empty: `.deleteNow`.
  5. Otherwise let `d = (r.finishedAt ?? r.createdAt) + failedAudioLifetime`. The result is `now >= d ? .deleteNow : .keepUntil(d)`.
- **`RecordingStore`** gets:
  - `retrySucceeded(in folder: URL) -> Bool`: `transcript-retry.txt` exists and is non-empty after trimming.
  - `hasAudio(_ r: Recording, in folder: URL) -> Bool`: `audioDeletedAt == nil` and at least one segment file exists.
  - `@discardableResult deleteAudio(in folder: URL, now: Date = Date()) throws -> Recording`:
    1. load the recording;
    2. remove every segment file and any other `*.wav` in the folder, ignoring missing files;
    3. set `audioDeletedAt = now`, save, and return it.
  - `sweepAudio(now: Date = Date(), excluding: Set<String> = []) -> (deleted: [String], nextDue: Date?)`: applies `decide` to every listed recording not in `excluding`. On `.deleteNow` it calls `deleteAudio`, skipping errors. `nextDue` is the earliest `.keepUntil` date.
- **`StatusLine`:** add `audioDeleted: Bool = false` to `failed`, `noSpeech`, `line` and `compose`. When it is false, the strings are exactly today's, so the existing tests are untouched. When it is true:
  - `failed`: `[LocalDictate: <n> pieces failed. The audio was deleted after 1 hour.]`
  - `noSpeech`: `[LocalDictate: no speech found. The audio was deleted after 1 hour.]`
- **New tests.** Do not edit any existing assertion.
  - `AudioRetentionTests`, one test each:
    - live states keep;
    - done with text deletes now;
    - incomplete plus `retrySucceeded` deletes now;
    - failed at +3599 s gives `keepUntil(+3600)`, and at +3600 s deletes now;
    - all-silent done is treated as failed;
    - a missing `finishedAt` uses `createdAt`;
    - already deleted keeps.
  - `RecordingStoreTests`:
    - `deleteAudio` removes the WAV, keeps `recording.json` and `transcript.txt`, sets `audioDeletedAt`, and `hasAudio` becomes false;
    - `sweepAudio` skips excluded ids and reports `nextDue`.
  - `RecordingModelsTests`: a round trip with both new dates set.
  - `StatusLineTests`: the two `audioDeleted` strings.

### 3.2 Engine (`Core/Sources/DictateEngine/`)

- Move with `git mv` to keep history. Make the API public (D2):
  - `Recorder`, `RecorderError`, `PieceJob` (with a public init), `PieceResult`, `EngineEvent`, `EngineError`, `TranscriptionEngine` and its methods, `AudioFileLoader`.
- `TranscriptionEngine` changes:
  1. Find the model with `ModelLocation.verifiedDirectory(base: ModelLocation.defaultBase)` instead of `ModelStore.verifiedDirectory()`.
  2. Merge concurrent loads: keep `private var loading: Task<CoherePipeline.LoadedModels, Error>?`; a second caller awaits the same task.
  3. Put `import UIKit`, `BackgroundTaskBox` and the UIKit body of `beginBackgroundTask`/`endBackgroundTask` under `#if os(iOS)`. On macOS those two functions are no-ops returning `0`.
  4. Add `public func cancel(recordingID: String)`: it drops queued jobs for that id and their `inFlight` keys, with no sink events.
  5. `EngineError.modelMissing` text: keep the iPhone text. On macOS (`#else`) it reads "The speech model is not ready. See the LocalDictate menu."
- `ModelInstaller.swift`:
  ```swift
  public enum ModelLocation {
      public static var defaultBase: URL                  // iOS: Application Support; macOS: Application Support/LocalDictate
      public static func directory(base: URL) -> URL     // base/Models/<ModelManifest.folderName>
      public static func partial(base: URL) -> URL       // base/Models/<folderName>.partial
      public static func verifiedDirectory(base: URL) -> URL?   // verified.json revision == ModelManifest.revision
  }
  public enum ModelInstallPhase: Equatable, Sendable { case downloading(Double), verifying }
  public enum ModelInstallError: LocalizedError { case fileFailed(String) }   // "Model download failed: <path>"
  public struct ModelInstaller: Sendable {
      public let base: URL
      public init(base: URL = ModelLocation.defaultBase)
      public func install(progress: @escaping @Sendable (ModelInstallPhase) -> Void) async throws -> URL
  }
  ```
  - If the model is already verified, `install` returns at once.
  - Otherwise its body is today's `ModelStore.run()` from `createDirectory` through the `verified.json` write, with no logic change.
  - `isExcludedFromBackup` is set on the model folder and on `Models/`. `install` returns the model folder.
  - `FileDownloader` moves in unchanged and stays internal.

### 3.3 iPhone app

- **`ModelStore.swift`:**
  - Remove `FileDownloader` and the static path helpers.
  - `init` uses `ModelLocation.verifiedDirectory(base: ModelLocation.defaultBase)`.
  - `run()` calls `ModelInstaller().install`, mapping each phase onto `state` on the main actor, and then prepares as today.
  - A `ModelInstallError` gives `.failed(error.localizedDescription)`; any other error gives `.failed("Model download failed: \(error.localizedDescription)")`.
  - Fix every remaining `ModelStore.destination/partial/verifiedDirectory` caller.
- **`DictationController.swift`:**
  - `finalize(id)`:
    1. set the status (as today) and `finishedAt = Date()`;
    2. write `transcript.txt` in a do/catch;
    3. on success, `applyRetention(id)`. On failure, append "Writing the transcript failed: ..." to `errors` and do not delete.
  - New `applyRetention(_ id:)`:
    1. return if `id == retryingID`;
    2. `decide` with `store.retrySucceeded`;
    3. on `.deleteNow`, `cache[id] = try? store.deleteAudio(in:)`;
    4. `refreshRows()`.
  - `retry(id)`:
    - First guard `store.hasAudio`, else `message = "The audio was deleted, so Retry is not possible."`.
    - After `transcript-retry.txt` is written, `cache[id] = try? store.deleteAudio(in: folder)`.
  - New `sweepAudio()`:
    1. `excluding` = `machineID` (unless the state is idle or done) plus `retryingID`;
    2. call `store.sweepAudio(excluding:)`;
    3. `cache[id] = nil` for each deleted id;
    4. `refreshRows()`.
  - `bootstrap()`: after the recovery loop, call `sweepAudio()`, then start once a `Timer.scheduledTimer(withTimeInterval: 300, repeats: true)` that calls it.
  - `handleDidBecomeActive()`: call `sweepAudio()` first.
  - Add these helpers:
    - `hasAudio(_ id:) -> Bool`;
    - `audioNote(for id:) -> String?`. It returns:
      - nil while the recording is live;
      - "Audio deleted" when `audioDeletedAt` is set;
      - "Audio kept until <time, .shortened> for Retry" on `.keepUntil`;
      - nil otherwise.
  - `currentText` passes `audioDeleted: rec.audioDeletedAt != nil` to `StatusLine.line`.
- **Views:**
  - `RecordingDetailView`: show `audioNote` under the status line (footnote, secondary). Show the Retry button only when `hasAudio(id)`; the ProgressView while retrying is unchanged.
  - `RecordingActions`: wrap Retry in `if controller.hasAudio(id)`.
- **`tools/genproj.py`:**
  - `engine = swift_files('Core/Sources/DictateEngine')`;
  - file refs keyed `'engine/'+f`;
  - append them to `app_src` and `app_src_names`;
  - add a group `g_engine = mk('Engine', [...], path='Core/Sources/DictateEngine', gname='Engine')` to `g_root`;
  - include `engine` in the final print.
- **`README.md`:**
  - In "Where files live", replace "The app never deletes a recording; delete in Files." with the D10 rule.
  - In "How it is put together", add `Core/Sources/DictateEngine` (shared with the Mac app).
- **`PLAN.md`:** append to the D17 reason cell: "Superseded 12-09: audio retention per ~/Developer/LocalDictate/PORT-PLAN.md D10."

## 4. Mac app

### 4.1 Config.swift

- `appSupport = ~/Library/Application Support/LocalDictate`
- `recordingsRoot = appSupport/Recordings`
- `modelBase = ModelLocation.defaultBase`
- `appLog` as today
- Timings and limits:
  - `tapThreshold = 0.3`
  - `sweepInterval = 300`
  - `shutdownWait = 10`
  - `pasteGap = 0.25`
  - `transcribeTimeout = 300` (CLI)
- Hotkey constants unchanged.
- `static var cliMode = false`
- `testFailPieces` (`DICTATE_TEST_FAIL_PIECES == "1"` and `cliMode`)
- `testNowOffset` (`Double(DICTATE_TEST_NOW_OFFSET) ?? 0` when `cliMode`, else 0)
- `noHotkey` (`DICTATE_NO_HOTKEY == "1"`)
- `static func now() -> Date { Date().addingTimeInterval(testNowOffset) }`, used for `finishedAt` and sweeps.

Remove every script, server, ffmpeg, idle, poll and mode constant.

### 4.2 ModelManager.swift (`@MainActor`)

- `enum State: Equatable { notDownloaded, downloading(Double), verifying, loading, ready, failed(String) }`, with `onChange`.
- `launch()`: if the model is verified, run `load()`; otherwise run `download()`.
- `download()`:
  1. If a download is already running, do nothing.
  2. Call `ModelInstaller(base: Config.modelBase).install`; its progress updates the state.
  3. Then run `load()`.
- `load()`:
  1. `state = .loading`;
  2. `await engine.setActive(true)`;
  3. `try await engine.loadModelsIfNeeded()`;
  4. `state = .ready`, then `await engine.setActive(false)` so the 10-minute idle unload is armed (D7). On error: `.failed("Loading the model failed: ...")`.
  5. `.ready` means verified and loadable: after an idle unload it stays `.ready`, and the next dictation's `setActive(true)` plus `loadModelsIfNeeded()` reload it (D7).
- `canRecord`: `.ready` or `.loading`. Log every transition.

### 4.3 RecordingLibrary.swift (`@MainActor`)

The Mac counterpart of the iPhone controller's storage half.

- **State:** `store: RecordingStore(root: Config.recordingsRoot)` (any root in CLI mode), `cache`, `liveID`, `retryingID`.
- **Callbacks:** `onFinished: (String, Outcome) -> Void` with `enum Outcome { case text(String), noSpeech, failed(String) }`, and `onChange`.
- `bootstrap()`:
  1. configure the engine: the sink goes to `handleEngine`, `sampleLoader` is `store.readSamples`, and `isBackground` is `{ false }`;
  2. for each `store.unclosed(excluding: liveID)`, call `recoverTerminated`;
  3. drain: enqueue the queued or pending pieces of every `finishing` recording, oldest first, and finalize those with nothing left;
  4. `sweep()`;
  5. start a `Timer` every `sweepInterval` that runs `sweep()`. Not in CLI mode.
- **Recording lifecycle:**
  - `create() throws -> (URL, String)`.
  - `segmentOpened`, `segmentProgress` and `segmentClosed`: the same mutations as the iPhone's `wireRecorder`.
  - `register(_ pieces: [Piece], for id:)`: as the iPhone's `register`.
  - `markFinishing(_ id:)`: status `.finishing`, `endedBy .stop`, save, then `checkCompletion`.
  - `cancel(_ id:) async`: `await engine.cancel(recordingID:)`, remove the folder, `cache[id] = nil`.
- **Engine results:**
  - `handleEngine`: as the iPhone's, without the Live Activity. With `Config.testFailPieces`, a `.done` result is turned into `.failed` with error "test failure".
  - `checkCompletion`: a `finishing` recording with `progress.pending == 0` is finalized.
  - `finalize(id)`:
    1. status (`.incomplete` if any piece failed, else `.done`), `finishedAt = Config.now()`, save;
    2. write `transcript.txt` in a do/catch; apply retention only on success;
    3. outcome: `.failed(first piece error)` if any failed, `.noSpeech` if the text is empty, else `.text`;
    4. call `onFinished`.
- `sweep() -> [String]`: `store.sweepAudio(now: Config.now(), excluding: [liveID, retryingID])`, then `cache[id] = nil` for the deleted ids. Log "sweep: n audio deleted".
- `retry(_ id:) async throws -> String`:
  1. guard `hasAudio`, else throw "The audio was deleted, so Retry is not possible.";
  2. set `retryingID`;
  3. `readAudio`, then `engine.transcribeWhole`;
  4. write `transcript-retry.txt`;
  5. `deleteAudio`, update the cache, and return the text.
- `recent(limit: 10)`: id, `createdAt`, a kind (`text(firstLine)`, `transcribing`, `failed(hasAudio)`, `noSpeech(hasAudio)`), and the current text (the retry text if present). `pendingCount`: the number of `finishing` recordings.

### 4.4 DictationController.swift (`@MainActor`)

States: `idle`, `held`, `latched`. There is no `starting` or `stopping`: the start is synchronous, so Carbon events that arrive during it are handled afterwards, in order, with their own event times.

| From | Event | Action | To |
|---|---|---|---|
| idle | down | If not `models.canRecord`: error (D9). If the mic is `.notDetermined`: request access, show the message, `ignoreNextUp = true`. If denied: error. Otherwise `beginRecording()`: `library.create`, `recorder.begin`, `recorder.startCapture`, `liveID = id`, `t0 = event time`, Tink. If `startCapture` throws, remove the new folder, Basso, and show the error. | held, or idle on any failure |
| held | up, `time - t0 < 0.3` | register Esc | latched |
| held | up, `>= 0.3` | `stop()` | idle |
| held | down (key repeat) | ignore | held |
| latched | down | `ignoreNextUp = true`, `stop()` | idle |
| any | up while `ignoreNextUp` | clear the flag | same |
| held or latched | Esc, or menu Cancel Recording | `cancel()` | idle |

- `stop()`:
  1. unregister Esc;
  2. `pieces = recorder.finish()`;
  3. Pop;
  4. `awaitingPaste.insert(id)`;
  5. `liveID = nil`, then `state = .idle`;
  6. `Task`: await one main-queue turn (the iPhone's `drainMainQueue`), then `library.register(pieces, for: id)` and `library.markFinishing(id)`.
- `cancel()`: like `stop()`, but it discards the pieces, plays Funk, and calls `await library.cancel(id)`.
- `stopForQuit()`: like `stop()`, but without `awaitingPaste`.
- `onFinished`, only when `awaitingPaste.remove(id) != nil`:
  - `.text`: `paste.enqueue(text)`;
  - `.noSpeech`: the message "No speech found. Audio kept 1 hour: Recent > Retry.";
  - `.failed(e)`: Basso and "Transcription failed (e). Retry from Recent within 1 hour."
- **Recorder callbacks:**
  - `onPiece` and `onSegment*` go to the library with `liveID`.
  - `onCaptureLost(msg)`: if recording, `stop()` and show the message.
  - `onError`: show the message.
- Sounds: `NSSound(named: "Tink"/"Pop"/"Basso"/"Funk")?.play()`.
- `isRecording`; `isTranscribing = library.pendingCount > 0 || library.retryingID != nil`.

### 4.5 PasteQueue.swift

- `enqueue(_ text: String)` and `copy(_ text: String)` add to one FIFO. A single drain loop handles each item:
  1. `clearContents()` and `setString`;
  2. for paste items, check `AXIsProcessTrusted()`. If true, post Cmd-V per D12. If false, prompt with `AXIsProcessTrustedWithOptions` once per run (the only call in the code), then show the message "Text copied. Allow LocalDictate in Accessibility to paste.";
  3. sleep `pasteGap`.
- `static var accessibilityAllowed: Bool { AXIsProcessTrusted() }`.

### 4.6 StatusMenu.swift

**Icon**, highest priority first:
1. recording: `mic.fill`
2. transcribing: `waveform`
3. downloading or verifying: `arrow.down.circle`
4. loading: `hourglass`
5. an error less than 5 s old: `exclamationmark.triangle`
6. model `notDownloaded` or `failed`: `mic.slash`
7. otherwise: `mic`

**Menu**, built in `menuNeedsUpdate` from in-process state:
1. A disabled status line: "Recording", "Transcribing (n)", "Ready", "Model: downloading 42%", "Model: verifying", "Model: loading (first time can take a minute)", "Model: not downloaded", or the failure text. Keep a reference to this item; `ModelManager.onChange` updates its title while the menu is open.
2. The hint "Hold Ctrl-Space to dictate, tap to latch", or "Hotkey unavailable (in use)".
3. The last error, cut to 80 characters (only when there is one).
4. Separator.
5. "Download Model (about 530 MB)" or "Retry Model Download", shown only for `notDownloaded` or `failed`.
6. Cancel Recording, enabled while recording.
7. A Recent submenu, up to 10 items, titled `HH:mm  <text>`:
   - text: the first 50 characters; a click copies it with `paste.copy`;
   - "(transcribing)": disabled;
   - "(failed - click to Retry)" or "(no speech - click to Retry)": a click runs `library.retry`. On success: `paste.copy(text)` and the message "Retry done; text copied". On error: the error.
   - "(failed, audio deleted)" or "(no speech, audio deleted)": disabled;
   - "No recordings yet": disabled, when the list is empty.
8. Open Recordings Folder: create it if needed, then `NSWorkspace.shared.open`.
9. Separator.
10. Start at Login: unchanged.
11. A Microphone row:
    - "Microphone: Allowed";
    - "Microphone: Not allowed - open settings", which opens Privacy_Microphone;
    - "Microphone: Not asked yet".
    
    Read the status with `AVCaptureDevice.authorizationStatus(for: .audio)`, which never prompts.
12. An Accessibility row: unchanged.
13. Separator.
14. Quit LocalDictate.

### 4.7 CLI.swift (test modes)

`main.swift` checks whether `CommandLine.arguments[1]` starts with `--`. If it does:
- it sets `Config.cliMode = true` and `Log.toStderr = true` (add this flag to `Log.swift`; in CLI mode, log lines go to stderr only);
- it runs `Task { @MainActor in exit(await CLI.run(args)) }`, then `RunLoop.main.run()`.

CLI mode never creates NSApplication, a Hotkey, a Recorder or a PasteQueue, never calls AVCaptureDevice, and never touches NSPasteboard.

| Mode | Behaviour | Exit |
|---|---|---|
| `--download-model` | Runs `ModelInstaller(base: Config.modelBase).install`, printing progress every 10% to stderr, then `engine.loadModelsIfNeeded()`. Prints the model folder to stdout. | 0 ok, 1 error |
| `--transcribe-file <audio> --store <dir>` | 1. `RecordingLibrary(root: dir)`, `bootstrap()`.<br>2. Samples from `AudioFileLoader.floats`.<br>3. `create()`.<br>4. Write `segment-001.wav` with `WAVWriter` in 16,000-sample chunks, feeding each chunk to a `PieceCutter` after the write (the same order as `Recorder.consume`), then flush and close.<br>5. Set `segments = [Segment(file: "segment-001.wav", startSample: 0, sampleCount: n, closed: true)]`.<br>6. `register` all the pieces, then `markFinishing`.<br>7. Wait for `onFinished` (`transcribeTimeout`).<br>8. Print the text to stdout, and to stderr `result id=<id> status=<status> pieces=<n> audio=<kept\|deleted>`. | 0 text, 2 no speech, 1 failed or timeout |
| `--sweep --store <dir>` | `library.sweep()`, with no engine needed. Prints the deleted ids, one per line. | 0 |
| `--retry <id> --store <dir>` | `library.retry(id)`. Prints the text. | 0 ok, 1 error |

### 4.8 AppDelegate.swift and shutdown

**Launch:**
1. Log "launch 0.2".
2. `UserDefaults.standard.removeObject(forKey: "mode")`.
3. Create the folders.
4. `library.bootstrap()`.
5. `models.launch()`.
6. Wire the controller, paste and menu.
7. If `Config.noHotkey`, log "hotkey skipped (DICTATE_NO_HOTKEY)"; otherwise register the hotkey.

**`shutdown()`** (Quit menu, SIGTERM, SIGINT; a second request waits for the first):
1. Unregister the hotkeys and set `controller.shuttingDown`.
2. If recording, `stopForQuit()`. Its audio is transcribed but never pasted.
3. Wait in 100 ms steps, up to `shutdownWait` (10 s), while `library.pendingCount > 0`. A paste finishing in this window still goes through `PasteQueue`.
4. Log "quit: done in X.Xs, n left for next launch", then `exit(0)`.

Unfinished pieces stay `queued` in `recording.json`; the next launch's `bootstrap()` finishes them without pasting. `main.swift`'s signal handling is unchanged.

### 4.9 build.sh, Info.plist, Package.swift, README

- **`build.sh`:**
  1. First, `[ -f ../LocalDictateiOS/Core/Package.swift ] || { echo "needs ~/Developer/LocalDictateiOS beside this repo" >&2; exit 1; }`.
  2. `swift build -c release --arch arm64 --disable-keychain`; the bin path comes from the same command with `--show-bin-path`.
  3. After assembling the app, fail if `ls "$BINDIR"/*.bundle` matches anything ("resource bundles not handled").
  4. The install wait becomes 300 x 0.1 s (30 s); the messages say 30 s.
  5. Everything else is unchanged.
- **`Info.plist`:**
  - `LSMinimumSystemVersion` 15.0, `CFBundleShortVersionString` 0.2, `CFBundleVersion` 2;
  - `NSMicrophoneUsageDescription`: "LocalDictate records your voice while you dictate and transcribes it on this Mac. Audio never leaves the Mac."
- **`Package.swift`:**
  ```swift
  // swift-tools-version:6.2
  import PackageDescription
  let package = Package(
      name: "LocalDictate",
      platforms: [.macOS(.v15)],
      dependencies: [.package(path: "../LocalDictateiOS/Core")],
      targets: [.executableTarget(name: "LocalDictate",
          dependencies: [.product(name: "DictateCore", package: "Core"), .product(name: "DictateEngine", package: "Core")],
          path: "Sources/LocalDictate")],
      swiftLanguageModes: [.v5]
  )
  ```
  If SwiftPM names the path package differently, use the identity its error message gives.
- **`README.md`:** rewrite it in the same short style. Cover:
  - what the app is;
  - build and install (it needs the sibling repo);
  - the hotkey rule;
  - the model location and size;
  - Recordings and retention;
  - the Recent submenu and Retry;
  - logs;
  - the CLI test modes.

## 5. Audit findings after the port

| Finding | Result |
|---|---|
| 1. Server status bounces loading/stopped/ready | Disappears: there is no server. |
| 2. Clipboard race between completions | Fixed by the port: `PasteQueue` (D12). |
| 3. Tap misclassified during the 0.4 s start | Fixed by the port: the start is synchronous, with no `starting` state, and events are handled in order with their own timestamps (4.4). The mic-permission path records nothing and ignores its own key-up. |
| 4. Stale menu on open; Open Transcribe Page | Disappears. The menu reads in-process state synchronously, and the page item is gone. The one live value (model progress) updates in place. |
| 5. ActivityMonitor offset race | Disappears: the file is deleted. |
| 6. Shutdown timing vs `build.sh --install` | Must be fixed in the port: shutdown is capped at 10 s with no ffmpeg pid, and the install waits 30 s (4.8, 4.9). |

The script findings (section 2 of the audit) disappear with the scripts.

## 6. Build steps, each with its check

Stop on any failed check. Commit after each step.

0. **Preflight** (read only, except `$S/port`).
   - `git -C $I status --short` and `git -C $M status --short` print nothing.
   - `cd $I/Core && swift test --disable-keychain 2>&1 | tail -3` shows 41 tests passed. This is the baseline.
   - `cd $I && python3 tools/genproj.py && git diff --exit-code LocalDictate.xcodeproj` shows no diff, so the generator reproduces the committed project.
   - `xcrun simctl list devices | grep $UDID` finds the simulator.
   - Test audio:
     1. `mkdir -p $S/port`.
     2. Write `$S/port/para.txt`: about 170 words (about 70 s spoken) containing the words pelican, Saskatchewan, marmalade, telescope and orchestra.
     3. `say -o $S/port/speech.aiff -f $S/port/para.txt && afconvert -f WAVE -d LEI16@16000 -c 1 $S/port/speech.aiff $S/port/speech.wav`
     4. `say -o $S/port/silence.aiff "[[slnc 8000]]" && afconvert -f WAVE -d LEI16@16000 -c 1 $S/port/silence.aiff $S/port/silence.wav`
     5. Check: `afinfo $S/port/speech.wav | grep duration` is over 60 s. If it isn't, lengthen the paragraph.
1. **Core retention** (3.1).
   - `cd $I/Core && swift test --disable-keychain` passes with at least 52 tests.
   - `git diff Tests/ | grep -c '^-[^-]'` is 0, so no existing test line changed.
2. **Engine target** (3.2, Core `Package.swift`). Do not wire the iPhone app yet.
   - `cd $I/Core && swift build --disable-keychain --target DictateEngine` succeeds.
   - `swift test --disable-keychain` still passes.
   - `grep -n -B2 'import UIKit' Sources/DictateEngine/*.swift` shows each one inside `#if os(iOS)`.
   - `swift package --disable-keychain show-dependencies` shows FluidAudio 0.18.6.
   - Record `find .build -iname '*nemotext*' | wc -l` in the report (information only).
   - Commit `Core/Package.resolved`.
3. **iPhone wiring** (3.3).
   - `python3 tools/genproj.py` prints an engine count of 4.
   - `grep -rn 'ModelStore\.\(destination\|partial\|verifiedDirectory\)' LocalDictate` finds nothing.
   - `xcodebuild -project $I/LocalDictate.xcodeproj -scheme LocalDictate -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath $I/build build 2>&1 | tee $S/port/ios.log | tail -1` shows `** BUILD SUCCEEDED **`. Fix any `warning:` in files you touched.
   - Simulator run (no mic):
     1. `xcrun simctl boot $UDID`, then install `$I/build/Build/Products/Debug-iphonesimulator/LocalDictate.app`, and find `C=$(xcrun simctl get_app_container $UDID com.cmwilson.localdictate.ios data)`.
     2. If `$C/Library/Application Support/Models/cohere-2.0-nano-q8-98f452ae/verified.json` exists:
        1. `cp $S/port/speech.wav "$C/Documents/selftest.wav"`.
        2. Launch with `-debugSelfTest YES`. Check that `selftest.txt` contains at least 4 of the 5 words.
        3. Launch with `-debugCrashMidRecording YES`, then launch normally. Within 120 s, the recovered recording's `recording.json` has `"status" : "done"` and `audioDeletedAt`, `transcript.txt` exists, and its folder has no `.wav`.
     3. If the model is not there, or Core ML fails on the simulator, record that and continue.
     4. `xcrun simctl shutdown $UDID`.
4. **Mac sources** (section 4). Delete the four old files.
   - `cd $M && ./build.sh` (no `--install`) succeeds, including `codesign --verify`.
   - `codesign -dv build/LocalDictate.app 2>&1 | grep TeamIdentifier=25M98A7K39`
   - `plutil -lint Resources/Info.plist`
   - `grep -rn -e ptt-dictate -e transcribe-ui -e 8777 -e ffmpeg Sources` finds nothing.
   - `grep -rn AXIsProcessTrustedWithOptions Sources` gives exactly 1 hit, in `PasteQueue`.
   - `grep -rn requestAccess Sources` hits only `DictationController`.
   - `nm $BIN | grep -ci nemo` is 0.
   - Commit `Package.resolved`.
5. **Mac app link check** (no run): `otool -L $BIN` lists only system frameworks and libraries.
6. **Model and CLI pipeline** (no mic).
   - **Model download:**
     - `"$BIN" --download-model` exits 0. It downloads about 530 MB from huggingface.co; run it in the background or with a long timeout.
     - `verified.json` in `~/Library/Application Support/LocalDictate/Models/cohere-2.0-nano-q8-98f452ae/` names revision `98f452ae43451bd13c66d9a9ef697f439c5e8a61`.
     - `find <that dir> -type f ! -name verified.json -exec stat -f %z {} + | awk '{s+=$1} END {print s}'` is 529794507.
     - `tmutil isexcluded "$HOME/Library/Application Support/LocalDictate/Models"` shows `[Excluded]`.
     - A second `--download-model` prints no download progress.
   - **a. Success:**
     - `"$BIN" --transcribe-file $S/port/speech.wav --store $S/port/a > $S/port/a.txt` exits 0.
     - At least 4 of the 5 words appear.
     - The stderr result line shows `pieces=` of at least 3 and `audio=deleted`.
     - `find $S/port/a -name '*.wav' | wc -l` is 0.
     - `recording.json` has status `done` and `audioDeletedAt`; `transcript.txt` exists.
   - **b. No speech:** `silence.wav` into store `b` exits 2, with `audio=kept` and 1 `.wav` file.
   - **c. Failure:** `DICTATE_TEST_FAIL_PIECES=1 "$BIN" --transcribe-file $S/port/speech.wav --store $S/port/c` exits 1. Status `incomplete`, the `.wav` is kept, and `finishedAt` is set.
   - **d.** `"$BIN" --sweep --store $S/port/c` prints nothing, and the `.wav` is still there.
   - **e. Retry:** `"$BIN" --retry <id of c> --store $S/port/c` exits 0 with at least 4 of the 5 words. `transcript-retry.txt` exists, there are 0 `.wav` files, and `audioDeletedAt` is set.
   - **f. Expiry:** `DICTATE_TEST_NOW_OFFSET=3601 "$BIN" --sweep --store $S/port/b` prints b's id. Its `.wav` is gone, and `recording.json` remains.
   - **g. Retry without audio:** `"$BIN" --retry <id of b> --store $S/port/b` exits 1 with "audio was deleted".
   - **h. Memory:** `/usr/bin/time -l "$BIN" --transcribe-file $S/port/speech.wav --store $S/port/h 2>&1 | grep -e 'maximum resident' -e real`. Report both figures.
7. **GUI smoke test** (no hotkey, no mic).
   1. Record `OLD=$(pgrep -f /Applications/LocalDictate.app)` and `N=$(wc -l < ~/Library/Logs/LocalDictate.log)`.
   2. `DICTATE_NO_HOTKEY=1 "$BIN" & PID=$!`
   3. Within 120 s, `tail -n +$((N+1)) ~/Library/Logs/LocalDictate.log` shows "launch 0.2", "hotkey skipped", "sweep:" and "model ready".
   4. Report `ps -o rss= -p $PID`.
   5. `kill -TERM $PID`. It is gone within 15 s, and the log shows "quit: done in".
   6. `pgrep -f /Applications/LocalDictate.app` still equals `$OLD`.
8. **Docs and commits.**
   - Write the READMEs (4.9, 3.3) and the iPhone PLAN.md note.
   - The em-dash check of section 0 passes in both repos.
   - `git status --short` is clean in both repos. `git log --oneline -6` in each.
   - No push.
9. **Report:**
   - each check's result and any deviation;
   - the RSS and time figures;
   - whether the Nemo artifact still appeared.

## 7. Only the user can test (after U0)

- **U0. Install.** `cd ~/Developer/LocalDictate && ./build.sh --install`. This quits the running old app (its quit stops the Python server) and replaces `/Applications/LocalDictate.app`. Then `open /Applications/LocalDictate.app`. The model is already downloaded (step 6), so the menu reaches Ready.
- **U1. Permissions.** The first hold of Control-Space: if macOS asks for Microphone, allow it and press again. The first paste: if Accessibility is not already allowed, allow it.
- **U2. Hotkey.**
  - Hold, talk and release: the text pastes.
  - A tap latches, and a second tap transcribes.
  - Esc while latched cancels, and nothing appears in Recent.
  - Check that the first syllable is not clipped.
- **U3. Overlap.** Two dictations back to back: both paste in order, and the clipboard ends with the second.
- **U4. Length.** A dictation of 2 minutes or more pastes completely. Note the wait after release.
- **U5. No speech.** Latch, stay silent 5 s, tap. You see "No speech found", and Recent shows "(no speech - click to Retry)". After an hour it shows "(no speech, audio deleted)". Clicking a text item copies it.
- **U6. Quit while recording.** On the next launch the transcript appears in Recent and is not pasted.
- **U7. Start at Login** still works. Optionally, switch a headset mid-recording.
- **U8. iPhone** (install from Xcode yourself):
  - The first launch deletes the audio of finished recordings; Files shows only `recording.json` and the transcripts.
  - A failed recording shows "Audio kept until ..." and Retry. After an hour it shows "Audio deleted", with no Retry.
- **U9.** Is the Mac's memory use with the model loaded acceptable (Activity Monitor)? This is Q1.

**Results, 12-09:** U0 to U5 passed, and U8 on the user's word ("Everything on the iPhone is working great"). U9 is settled by D7 (60-72 MB in Activity Monitor). Esc now stops and pastes, Shift-Esc discards; both passed. U6 (quit while recording) and U7 (Start at Login) are not checked yet. The old scripts' recordings lost their audio (C8, 40 WAVs, 42 MB); C1 to C7 wait for the user's go.

## 8. Not part of this build

- No push.
- No Shortcuts changes. You remove the old "Dictate (local)" and "Transcribe UI" shortcuts and their keyboard shortcut in the Shortcuts app yourself, if you want them gone.

## 9. Cleanup - user step after U0 to U5 pass. The builder must NOT run this.

**Measure first.** At plan time (12-09) the sizes were:
- `cohere-transcribe-ui`: 765 MB, of which `.venv` is 764 MB;
- `~/.cache/huggingface`: `hub/blobs` 886 MB, the model folder 4.2 MB, `xet` 404 KB;
- old recordings: 36 MB, with 31 `.wav`, 31 `.txt` and 3 `.log` files. That is the "about 65".

```
du -sh ~/Developer/cohere-transcribe-ui ~/.local/share/cohere-transcribe ~/.cache/huggingface ~/Library/Caches/cohere-transcribe ~/Library/Caches/ptt-dictate
ls -la ~/.local/bin/ptt-dictate ~/.local/bin/transcribe-ui ~/Library/Logs/cohere-transcribe.log "$HOME/Downloads/Transcribe UI.shortcut" "$HOME/Downloads/Dictate (local).shortcut"
ls ~/.cache/huggingface/hub
R="$HOME/Library/Application Support/ptt-dictate/recordings"
find "$R" -name '*.wav' | wc -l; find "$R" -name '*.txt' | wc -l; du -ch "$R"/*.wav | tail -1
```

- **C1. Server off.** `~/.local/bin/transcribe-ui --status`; if it isn't `stopped`, run `~/.local/bin/transcribe-ui --stop`. Then `pgrep -f 'python server.py'` prints nothing.
- **C2.** `rm -rf ~/Developer/cohere-transcribe-ui`
- **C3.** `rm -f ~/.local/bin/ptt-dictate ~/.local/bin/transcribe-ui`
- **C4.** `rm -rf ~/.local/share/cohere-transcribe`
- **C5. Hugging Face cache.**
  - If `ls ~/.cache/huggingface/hub` shows only `CACHEDIR.TAG`, `blobs` and `models--CohereLabs--cohere-transcribe-2.0-nano`, run `rm -rf ~/.cache/huggingface`.
  - If it shows anything else, stop: other models share `blobs`.
- **C6.** `rm -f "$HOME/Downloads/Transcribe UI.shortcut" "$HOME/Downloads/Dictate (local).shortcut"`. This removes the files only, not the Shortcuts library.
- **C7.** `rm -f ~/Library/Logs/cohere-transcribe.log && rm -rf ~/Library/Caches/cohere-transcribe ~/Library/Caches/ptt-dictate`
  - The `ptt-dictate` cache holds the old ffmpeg state (`clip.wav`, `current`, `ffmpeg.log`, `last-error.json`).
  - Keep `~/Library/Logs/LocalDictate.log`.
- **C8. Old recordings' audio** (pre-approved, its own step). Delete the WAVs and keep every `.txt`:
  ```
  R="$HOME/Library/Application Support/ptt-dictate/recordings"
  N=$(find "$R" -name '*.txt' | wc -l)
  find "$R" -type f -name '*.wav' -delete
  find "$R" -name '*.wav' | wc -l       # 0
  find "$R" -name '*.txt' | wc -l       # still $N
  ```

## 10. Open questions and risks

- **Q1. Resolved 12-09:** unload after 10 minutes idle (D7). "No speech found" keeping its audio 1 hour, like a failure, is confirmed. The user approved the build.
- **Q2. Resolved 12-09:** "No speech found" keeps its audio 1 hour, like a failure (D10).
- **Q3. Resolved 12-09:** the first launch of the new iPhone build deletes the audio of every existing finished recording; the user approved the plan with this flagged.
- **Known, minor:** `inputs` in `recording.json` is always empty on the Mac; nothing records input changes there.
- **Risks:**
  - SwiftPM may still fetch the Nemo artifact despite `traits: []` (D4 covers it).
  - A fresh AVAudioEngine per start may clip the first syllable on the Mac (U2).
  - The Mac repo builds only with `~/Developer/LocalDictateiOS` beside it.
