# LocalDictate for iPhone - build plan

Status: **draft for the user's review. Build NOT approved.** Nothing in this plan runs until the coordinator says the user approved it.

**No install is needed.** The project is a hand-written `project.pbxproj` modelled on `~/Developer/Portion` (section 3). XcodeGen and Tuist are not used.

## 0. Ground rules for the builder

- Write only to `~/Developer/LocalDictateiOS/` (new) and the scratchpad `/private/tmp/claude-505/s/962232231472/scratchpad/`. Simulator data containers change as a side effect of simulator runs, and that is fine.
- Never install to or run on a physical device. No `-destination 'platform=iOS'`, no `devicectl`, no `ios-deploy`. Every `xcodebuild` uses an iOS Simulator destination. The user installs to his phone himself, or asks for it explicitly later.
- Never touch the following:
  - his Shortcuts library (no `shortcuts` CLI, and don't open the Shortcuts app in a simulator either);
  - the Obsidian vault;
  - System Settings, privacy settings or TCC;
  - `~/Developer/LocalDictate` (the Mac app);
  - any other `~/Developer` project. Reading `Portion` and `PDFListener` is fine.
- Never record from the Mac microphone. Don't grant the simulator microphone access, and don't tap Record in the simulator. Test audio is made with `say` and `afconvert` (step 3).
- Git: local `git init` and commits only. No GitHub repo and no push. Creating the repo waits for the user's OK.
- Prose in README and comments: hyphens, never em dashes.
- If something here turns out to be impossible, stop and report. Don't redesign it.

## 1. Decisions (fixed)

| # | Decision | Reason |
|---|---|---|
| D1 | Folder `~/Developer/LocalDictateiOS`, a separate local repo, project `LocalDictate.xcodeproj`. App target `LocalDictate` (`com.cmwilson.localdictate.ios`), widget extension target `LocalDictateActivity` (`com.cmwilson.localdictate.ios.activity`). Display name "LocalDictate". | The Mac app is a SwiftPM menu bar app that drives a Python server, so it shares no code with this one. A separate repo matches his other iOS apps. |
| D2 | Hand-written `project.pbxproj`, objectVersion 56, fixed hex IDs, copied in shape from `~/Developer/Portion/Portion.xcodeproj/project.pbxproj`. | Portion already has a hand-made app plus app-extension target with an Embed Foundation Extensions phase, so the risky part has a working local template and nothing needs installing. |
| D3 | Pure logic (WAV writer and repair, piece cutter, transcript assembly, storage layout, state machine, manifest check) lives in `Core/`, a local Swift package tested with `swift test` on the Mac. The app target compiles the same files by path. No package reference to `Core` goes in the pbxproj. | This gives real unit tests from the terminal without a test target in the hand-written pbxproj. |
| D4 | FluidAudio pinned to **exactVersion 0.18.6** (tag commit `c95fd7a2b744a70d6c58631093d5b6f8eabc81cd`), product `FluidAudio`. | This is the release that added Nano, and it is Apache 2.0. The pin is exact so an update can't change behaviour silently. |
| D5 | Model: `FluidInference/cohere-transcribe-2.0-nano-coreml`, folder `q8/`, revision **`98f452ae43451bd13c66d9a9ef697f439c5e8a61`**. Only the files under `q8/cohere_encoder.mlmodelc/` and `q8/cohere_decoder_cache_external_v3.mlmodelc/`, plus `q8/vocab.json`, about 530 MB. It is downloaded once on first launch, SHA-256 checked against a manifest compiled into the app, and stored in Application Support, excluded from backup. No alignment head. | Bundling would copy 0.5 GB on every Xcode install, and on-demand resources need TestFlight or App Store hosting. The download is the app's only network use. |
| D6 | Loading: `CoherePipeline.loadModels(encoderDir: dir, decoderDir: dir, vocabDir: dir, model: .transcribe2Nano)` with default compute units (`.cpuAndNeuralEngine`). Never the GPU. | Background GPU work is restricted, and FluidAudio warns that the GPU encoder costs about 10 GB. |
| D7 | Transcription runs **while recording**, in non-overlapping pause-aligned pieces of at most 30 s. Each piece is cut at the quietest 100 ms of its last 10 s and decoded with `CoherePipeline.transcribe(audio:models:language:.english, transcriptMode:.clean)`. The texts are joined with a space. | One call per piece fits incremental work. It is the same rule FluidAudio's `.pauseAligned` uses (max 30 s, inside the 35 s window), and it needs no overlap stitching. |
| D8 | Retry runs `transcribeLong(audio: whole recording, language: .english, transcriptMode: .clean, chunking: .sliding)`, which is the 35 s window with 5 s overlap, the Mac pipeline's method. A piece that comes back empty while its audio is not silent, or with `cappedWindows > 0`, is split once at its quietest 100 ms near the middle and its halves are decoded. | This is the Mac's "empty result is retried in pieces" guarantee, made automatic per piece and available by hand per recording. |
| D9 | Clean mode always. No mode UI in v1. | User decision D. |
| D10 | Audio session category `.playAndRecord`, mode `.default`, options `[.mixWithOthers, .allowBluetoothHFP]`, and no `setPreferredInput`: the system's default input is used, so a connected headset's mic (Bluetooth or wired) records, and the built-in mic when none is connected. User decision 12-09: "if I have headphones connected, those"; he dictates on a treadmill and bike, and he doesn't own AirPods. The cost he accepted: with a Bluetooth headset in use, its playback drops to call quality while recording. Call `setPrefersNoInterruptionsFromSystemAlerts(true)` before activating. | The interruptions guide defines an interruption as a competing session that is "not categorized by the system to mix with yours". A mixable session should keep recording while a podcast plays. The mic will pick up any speaker audio, so headphones are the clean case. The phone test decides (P4). |
| D11 | Each recording is written as a series of segment files: a new segment at start, after every resumed interruption, and every 5 minutes. Each is 16 kHz mono 16-bit WAV written by our own writer, with `fsync` every 5 s. Unclosed segments are repaired on launch. | A crash or jetsam kill loses at most the unsynced seconds, and a resumed interruption never overwrites anything. |
| D12 | Intents: `StartDictation`, `StopDictation` (returns text), `IsDictating` (returns Bool), `GetLatestTranscript` (returns text) and `TranscribeAudioFile` (file in, text out), plus two Live Activity buttons: `StopFromLiveActivity` and `ResumeDictation`. Every intent that starts, stops or resumes the mic conforms to `AudioRecordingIntent`. Those that start or change the Live Activity also conform to `LiveActivityIntent`. | `AudioRecordingIntent` (iOS 18+) is Apple's sanctioned way to record from the background, and it requires a Live Activity for the whole recording. Short start and stop intents avoid any long-running intent. |
| D13 | Live Activity Stop: stop the recording immediately in the background, mark the recording `handoffPending`, then try `continueInForeground("Open LocalDictate to make the note", alwaysConfirm: false)` when `systemContext.currentMode.canContinueInForeground`. Once the app is foregrounded (now or whenever he next opens it) and the transcript is complete, it puts the text on the clipboard and opens `shortcuts://run-shortcut?name=LocalDictate%20to%20Note&input=clipboard`. | `supportedModes` and `continueInForeground` are iOS 26 APIs. The `input=clipboard` form is documented by Apple and keeps long text out of the URL. The pending flag makes this degrade to "the note is made the next time the app opens" rather than being lost. Whether the jump to the foreground happens from the lock screen is phone test P7. |
| D14 | Background inference fallback: if a piece's prediction throws while the app is in the background, mark that piece `pending` and stop trying until `UIApplication.didBecomeActiveNotification`, then drain the queue in the foreground. Audio is always on disk first. `StopDictation` and `GetLatestTranscript` return what is done plus a status line (section 4.5). | User decision E. Whether the Neural Engine runs in the background is unverified. |
| D15 | Deployment target iOS 26.0, `SWIFT_VERSION = 5.0`, iPhone only (`TARGETED_DEVICE_FAMILY = 1`), `CODE_SIGN_STYLE = Automatic`, `DEVELOPMENT_TEAM = 25M98A7K39`. Interruptions use the classic `AVAudioSession.interruptionNotification`, plus a reactivation attempt whenever the app becomes active, because an end event is not guaranteed. | The intent modes need iOS 26. The iOS 27 life-cycle notifications would force iOS 27, and the classic API covers both versions. |
| D16 | No App Group, no `BGContinuedProcessingTask`, no keyboard extension, no paste, no Notes writing, no live partial text, no language detection, no word timings, no settings screen. | Over-built for one user. The Live Activity intents run in the app process, so no App Group is needed. |
| D17 | Recordings are never deleted by the app. There is no delete button in v1; the user deletes in the Files app. | The same guarantee as on the Mac: every recording is kept. Superseded 12-09: audio retention per ~/Developer/LocalDictate/PORT-PLAN.md D10. |

## 2. File layout

```
~/Developer/LocalDictateiOS/
  README.md                      short, in Portion's README style: what it is, build/install, the shortcut names, where files live
  .gitignore                     build/  .build/  DerivedData/  *.xcuserstate  xcuserdata/  .DS_Store  .swiftpm/
  LocalDictate.xcodeproj/project.pbxproj
  Core/
    Package.swift                swift-tools-version 5.9; platforms [.iOS(.v26), .macOS(.v15)]; library DictateCore; testTarget DictateCoreTests. No dependencies.
    Sources/DictateCore/
      WAVWriter.swift            44-byte RIFF header with placeholder sizes, append Int16 LE, fsync, patch sizes on close; static repair(url:) patches sizes from file length
      PieceCutter.swift          stateful: append Float samples; emits Piece(startSample, endSample, samples) by rule D7; flush() emits the remainder
      Silence.swift              peak gate (-60 dBFS, 1e-3) and quietest-100-ms search (RMS over 1,600-sample windows, 160-sample hop)
      TranscriptAssembler.swift  ordered pieces -> text; status (done, total, pendingCount, failedCount)
      RecordingStore.swift       folder naming, recording.json read/write (atomic), segment list, latest recording, unclosed-segment discovery
      RecordingModels.swift      Recording, Segment, PieceRecord, RecordingStatus, HandoffState (Codable)
      DictationState.swift       the state machine of section 5 as a pure reducer: (state, event) -> (state, [effect])
      ModelManifest.swift        GENERATED in step 1: revision, [(path, size, sha256)]
      ManifestVerifier.swift     streaming SHA-256 (CryptoKit) of a file against an entry
      StatusLine.swift           the exact status strings of section 4.5
    Tests/DictateCoreTests/      one test file per source file above
  LocalDictate/                  app target sources
    LocalDictateApp.swift        @main; scene; handles didBecomeActive (section 4.8)
    Info.plist                   section 6
    LocalDictate.entitlements    empty dict (kept so the build setting exists; no capabilities)
    Assets.xcassets/             AppIcon (a plain mic glyph is fine), AccentColor
    Audio/AudioSessionController.swift   section 4.2
    Audio/Recorder.swift                 section 4.1
    Transcription/ModelStore.swift       section 4.4
    Transcription/TranscriptionEngine.swift  section 4.3
    DictationController.swift    @MainActor singleton; owns the state machine, Recorder, Engine, Store, Live Activity
    LiveActivity/ActivityManager.swift   start/update/end the Activity
    Intents/RecordingIntents.swift       StartDictation, StopDictation, IsDictating, GetLatestTranscript, TranscribeAudioFile
    Intents/AppShortcuts.swift           AppShortcutsProvider: Start and Stop with phrases
    Handoff/NoteHandoff.swift            clipboard + shortcuts:// URL (section 4.8)
    Views/ContentView.swift      model row, Record/Stop button, recordings list
    Views/RecordingDetailView.swift  transcript text, Copy, Retry, status
    Debug/DebugLaunch.swift      #if DEBUG launch arguments (section 7)
  Shared/                        compiled into BOTH targets
    DictationActivityAttributes.swift
    LiveActivityIntents.swift    StopFromLiveActivity, ResumeDictation; perform() bodies wrapped in #if !WIDGET_EXTENSION
  LocalDictateActivity/          widget extension target
    LocalDictateActivityBundle.swift  @main WidgetBundle with the ActivityConfiguration
    DictationLiveActivity.swift  lock screen and Dynamic Island views (section 4.7)
    Info.plist                   NSExtension > NSExtensionPointIdentifier = com.apple.widgetkit-extension
```

The app target compiles `Core/Sources/DictateCore/*.swift`, `LocalDictate/**` and `Shared/*`. The widget target compiles `Shared/*` and `LocalDictateActivity/*` only. `SWIFT_ACTIVE_COMPILATION_CONDITIONS` in the widget target is `WIDGET_EXTENSION` (plus `DEBUG` in Debug). Core files are compiled straight into the app module, so the app never writes `import DictateCore`.

## 3. Project file (hand-written pbxproj)

Copy Portion's structure and ID scheme (24-hex-digit IDs with a type prefix, for example `A1...` build files, `A2...` file references). Required objects:

- Two `PBXNativeTarget`s: `LocalDictate` (`com.apple.product-type.application`) and `LocalDictateActivity` (`com.apple.product-type.app-extension`). The app target has a `PBXTargetDependency` on the extension and an "Embed Foundation Extensions" `PBXCopyFilesBuildPhase` (`dstSubfolderSpec = 13`), the same as Portion's lines 35-57 and 215.
- `PBXProject.packageReferences` holds one `XCRemoteSwiftPackageReference`: `repositoryURL = "https://github.com/FluidInference/FluidAudio"`, `requirement = { kind = exactVersion; version = 0.18.6; }`. An `XCSwiftPackageProductDependency` with `productName = FluidAudio` goes in the app target's `packageProductDependencies`, and a `PBXBuildFile` with `productRef = <that id>` goes in the app's Frameworks phase. The widget target does not link FluidAudio.
- Groups mirror the folders in section 2. `Core/Sources/DictateCore/*.swift` file references use `path` relative to the project (`sourceTree = "<group>"` under a `Core` group whose path is `Core/Sources/DictateCore`).
- Build settings per target, Debug and Release:
  - **Both targets:** `CODE_SIGN_STYLE = Automatic`, `DEVELOPMENT_TEAM = 25M98A7K39`, `IPHONEOS_DEPLOYMENT_TARGET = 26.0`, `SWIFT_VERSION = 5.0`, `TARGETED_DEVICE_FAMILY = 1`, `GENERATE_INFOPLIST_FILE = YES` with `INFOPLIST_FILE` set, `MARKETING_VERSION = 1.0`, `CURRENT_PROJECT_VERSION = 1`, `SUPPORTS_MACCATALYST = NO`, `SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = NO`.
  - **App target:** `CODE_SIGN_ENTITLEMENTS = LocalDictate/LocalDictate.entitlements`, `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`, and `LD_RUNPATH_SEARCH_PATHS` as in Portion.
  - **Widget target:** `APPLICATION_EXTENSION_API_ONLY = YES`, `SKIP_INSTALL = YES`, `SWIFT_ACTIVE_COMPILATION_CONDITIONS = WIDGET_EXTENSION` (`DEBUG WIDGET_EXTENSION` in Debug), and `LD_RUNPATH_SEARCH_PATHS` as Portion's extension.
- Rely on autogenerated schemes. If `xcodebuild -list` shows no `LocalDictate` scheme, add `LocalDictate.xcodeproj/xcshareddata/xcschemes/LocalDictate.xcscheme`, building the app target (which pulls in the extension).

## 4. Components

### 4.1 Recorder (`Audio/Recorder.swift`)

- `AVAudioEngine`. `installTap(onBus: 0, bufferSize: 4096, format: inputNode.outputFormat(forBus: 0))`. Each buffer goes through one `AVAudioConverter` to 16 kHz mono Float32.
- For each converted buffer, on a serial queue `recorder.io`:
  1. Append it as Int16 to the current segment's `WAVWriter`.
  2. Feed the Float samples to the `PieceCutter`.
  3. Hand each emitted piece to `TranscriptionEngine.enqueue`.
- Segment files are `segment-001.wav`, `segment-002.wav` and so on. The rules for starting a new segment are in D11. Segment sample offsets are cumulative over the whole recording, and each `Segment` records `startSample`.
- `fsync` the writer every 5 s. Close (patch the header) on stop, on interruption, and on segment rollover.
- `recording.json` is rewritten atomically (temporary file, then rename) on every state change and every piece result.
- If the input format changes (an `AVAudioEngineConfigurationChange` notification, for example a headset plugged in): close the segment, rebuild the tap and converter, open a new segment, and keep recording.

### 4.2 Audio session and interruptions (`Audio/AudioSessionController.swift`)

- **Activate:** `setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .allowBluetoothHFP])`, `setPrefersNoInterruptionsFromSystemAlerts(true)`, `setActive(true)`. Deactivate with `.notifyOthersOnDeactivation` on stop.
- **Route changes:** observe `AVAudioSession.routeChangeNotification`. When the input device changes mid-recording (headset connected or disconnected, `.newDeviceAvailable` / `.oldDeviceUnavailable`), keep recording without stopping: close the current segment, reinstall the input tap at the new input's format (converting to 16 kHz mono as before) and open a new segment. Log the old and new input names in the recording's manifest. Never pause or stop the recording because of a route change.
- **Interruption began** (`AVAudioSession.interruptionNotification`, type `.began`): send the `interrupted` event. The Recorder stops the engine and closes the segment, and the Live Activity shows Paused at once (while the app is still running).
- **Interruption ended:** always try to resume, whether or not `.shouldResume` is set. The user wants maximum capture, and the Mac has no equivalent case. Resuming means `setActive(true)`, a new segment, and an engine start. On failure, stay `paused` and log the error.
- **`UIApplication.didBecomeActiveNotification` while `paused`:** try to resume. No end event is guaranteed, per the Audio Session Programming Guide.
- **`ResumeDictation` from the Live Activity:** try to resume.
- **Media services reset** (`mediaServicesWereResetNotification`): close the segment, rebuild the session and engine, and resume if the state was `recording`.
- **Microphone permission:** `AVAudioApplication.requestRecordPermission()` is called only from the in-app Record button or the first-launch "Allow microphone" button. Intents never prompt for it. If permission is not granted, `StartDictation` throws an error with the text "Open LocalDictate once and allow the microphone."

### 4.3 Transcription pipeline (`Transcription/TranscriptionEngine.swift`)

- An actor holding `LoadedModels?` and a FIFO queue of pieces. Load the models on `StartDictation` if they are not loaded, and unload 60 s after the state returns to `idle`.
- Per piece:
  1. If `isEffectivelySilent` (the Core `Silence` peak gate), record an empty text with status `silent` and skip it.
  2. Otherwise call `transcribe(...)` (D7).
  3. If the result is empty, or `cappedWindows > 0`, split the piece once (D8) and concatenate the halves.
  4. Store the text and status `done` in `recording.json`, then update the Live Activity's piece counts.
- On a thrown error:
  - In the background: mark the piece `pending`, set `deferUntilForeground = true`, and stop pulling from the queue.
  - In the foreground: retry once, then mark the piece `failed` with the error text.
- **Foreground drain:** on `didBecomeActive`, clear `deferUntilForeground` and process every `pending` piece of every recording, oldest first. If the models aren't loaded, load them (this shows "Preparing model").
- **Background time:** wrap each piece in `UIApplication.beginBackgroundTask(withName: "transcribe-piece")`, and wrap the post-stop drain in one more background task.
- **Retry (D8):** read all segments into memory as Float (20 min at 16 kHz is 76 MB as Float32, which is acceptable). Run `transcribeLong(... chunking: .sliding)` and write the text to `transcript-retry.txt`. If it succeeds, the detail view shows it as the current transcript. `transcript.txt` (the piece-joined version) is kept.
- **`TranscribeAudioFile`:** decode any file `AVAudioFile` can read to 16 kHz mono Float, then call `transcribeLong(... .clean, .sliding)` and return the text. It doesn't create a Recording.

### 4.4 Model download (`Transcription/ModelStore.swift`)

- **Destination:** `Application Support/Models/cohere-2.0-nano-q8-98f452ae/`, with the directory flagged `isExcludedFromBackup = true`.
- **Download:** a foreground `URLSession` download task per manifest entry from `https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml/resolve/98f452ae43451bd13c66d9a9ef697f439c5e8a61/<path>`. Files go to `<dest>.partial/<path without "q8/">`, keeping the subfolders inside `.mlmodelc`.
- **Verify:** check size and SHA-256 with `ManifestVerifier`. On a mismatch, delete that file and retry it up to 3 times, then show "Model download failed: <file>" with a Retry button.
- **Finish:** when every file verifies, rename `.partial` to the final folder (atomic) and write `verified.json` with the revision.
- **Launch check:** if `verified.json` exists and its revision matches, skip the hashes. Otherwise start again from verification of whatever exists.
- **Prepare:** right after the download, load the models once in the foreground and show "Preparing model (first time only, up to about a minute)". The 20-70 s first-load figure is DreamFoundries' own claim for iPhone 17 Pro Max.
- **No model yet:** if the models are missing when `StartDictation` runs, recording still starts and pieces queue as `pending`. Audio is never blocked by the model.

### 4.5 Intents (`Intents/`, `Shared/LiveActivityIntents.swift`)

All intents run in the app process. `openAppWhenRun` is false unless stated otherwise. Titles are the names below with spaces.

| Intent | Protocols | supportedModes | Behaviour | Returns |
|---|---|---|---|---|
| `StartDictation` | AppIntent, AudioRecordingIntent, LiveActivityIntent | `.background` | If already recording or paused, do nothing. Otherwise start: session, recorder, Live Activity. Throws the mic error of 4.2 if permission is missing. | nothing |
| `StopDictation` | AppIntent, AudioRecordingIntent, LiveActivityIntent | `.background` | If idle, return `GetLatestTranscript`'s text. Otherwise stop, flush the last piece, wait up to 20 s for the queue to empty, and return the text plus a status line. It does NOT set `handoffPending`, because the shortcut makes the note. | String |
| `IsDictating` | AppIntent | `.background` | True when recording or paused. | Bool |
| `GetLatestTranscript` | AppIntent | `.background` | The newest recording's text plus a status line. | String |
| `TranscribeAudioFile` | AppIntent | `.background` | Parameter `file: IntentFile` (audio types). Section 4.3. | String |
| `StopFromLiveActivity` | LiveActivityIntent, AudioRecordingIntent | `[.background, .foreground(.dynamic)]` | Stop and set `handoffPending`. If `systemContext.currentMode.canContinueInForeground`, call `try await continueInForeground("Open LocalDictate to make the note", alwaysConfirm: false)`. Catch `notAllowed` and carry on in the background. | nothing |
| `ResumeDictation` | LiveActivityIntent, AudioRecordingIntent | `.background` | Resume when paused (section 4.2). | nothing |

The status line is appended after a blank line, only when the transcript is not complete. The strings are fixed in `StatusLine.swift`:

- `[LocalDictate: <done> of <total> pieces transcribed. The audio is saved. Open LocalDictate to finish, then run Get Latest Transcript.]`
- `[LocalDictate: <failed> pieces failed. The audio is saved in Files > LocalDictate > <folder>. Use Retry in the app.]`
- `[LocalDictate: no speech found. The audio is saved in Files > LocalDictate > <folder>.]`. This is used when every piece is silent or empty after the split retry.

`AppShortcutsProvider`: "Start dictation in LocalDictate" maps to StartDictation, and "Stop dictation in LocalDictate" maps to StopDictation.

### 4.6 Storage (visible in the Files app)

- `Documents/Recordings/<yyyy-MM-dd HHmmss>/` holds `segment-NNN.wav`, `recording.json`, `transcript.txt` (rewritten after every piece) and, after a Retry, `transcript-retry.txt`.
- `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` make the folder show up under Files > On My iPhone > LocalDictate.
- `recording.json` holds: id, createdAt, status (`recording`, `paused`, `finishing`, `done`, `incomplete`), segments [{file, startSample, sampleCount, closed}], pieces [{index, startSample, endSample, status (`queued`, `pending`, `done`, `silent`, `failed`), text, error?}], `handoffPending: Bool`, and `endedBy` (`stop`, `liveActivity`, `terminated`).
- **Launch recovery:** for any recording whose status is `recording` or `paused` and that isn't the live one, repair unclosed segments (`WAVWriter.repair`), set `endedBy = terminated`, rebuild pieces with `PieceCutter` over the segment audio for any samples past the last piece, queue them, and set the status to `finishing`.

### 4.7 Live Activity (`Shared/DictationActivityAttributes.swift`, `LocalDictateActivity/`)

- **Attributes:** `recordingID: String`.
- **ContentState:** `phase` (`recording`, `paused`, `finishing`, `done`), `runningSince: Date?` (set while recording), `accumulatedSeconds: Double`, `piecesDone: Int`, `piecesTotal: Int`, `pausedReason: String?`.
- **Lock screen:**
  - `recording`: mic glyph, "Recording", and the elapsed time as `Text(timerInterval: runningSince!...Date.distantFuture, countsDown: false)` offset by `accumulatedSeconds` (pass `runningSince = now - accumulatedSeconds`). A Stop button (`Button(intent: StopFromLiveActivity())`).
  - `paused`: "Paused - <pausedReason>" (for example "another app or a call took the mic"), a static duration, and Resume and Stop buttons.
  - `finishing`: "Transcribing <done> of <total>".
  - `done`: "Saved - tap to open".
- **Dynamic Island:** compact leading is the mic glyph (orange when paused), compact trailing is the timer or "II". Expanded is the same as the lock screen. Minimal is the mic glyph.
- **`widgetURL`:** `localdictate://open`.
- **Lifecycle:** start the activity in `StartDictation` or the in-app Record button, before the engine starts, because `AudioRecordingIntent` requires it. Update it on every phase change and every 5 pieces. End it with `.default` dismissal when the state reaches `done` or `incomplete`. Never end it while recording or paused.

### 4.8 Foreground handling and note handoff (`LocalDictateApp.swift`, `Handoff/NoteHandoff.swift`)

On `didBecomeActive`, in this order:

1. If the state is paused, try to resume.
2. Drain the queue (4.3).
3. Check for handoff: for the newest recording with `handoffPending` and a complete transcript, run the handoff below. If a pending recording isn't complete yet, show "Finishing, then making your note" and run the handoff when it completes, as long as the app is still active. Otherwise it waits for the next activation.

The handoff itself:

- `UIPasteboard.general.string = text`.
- `UIApplication.shared.open(URL(string: "shortcuts://run-shortcut?name=LocalDictate%20to%20Note&input=clipboard")!)`.
- Set `handoffPending = false` and save.

The shortcut name is a constant, `"LocalDictate to Note"`. No `LSApplicationQueriesSchemes` entry is needed for `open`. If `open` returns false, show "Shortcut 'LocalDictate to Note' not found. The text is on the clipboard." and still clear the flag.

### 4.9 App UI (`Views/`)

- **Model row:** "Download model (about 530 MB)", then a progress bar, then Verifying, then Preparing, then Ready, or a failure with Retry.
- **Big button:** Record or Stop, with the same code path as the intents.
- **Recordings list:** newest first, showing the date, duration, status and the first line of the text.
- **Detail view:** the full text (selectable), Copy, Retry (section 4.3) and the status line.

There is no Settings screen.

## 5. State machine (`Core/DictationState.swift`, pure and unit-tested)

**States:** `idle`, `starting`, `recording`, `paused(reason)`, `stopping`, `finishing`, `done`.

**Events:** `start`, `started`, `startFailed(err)`, `interrupted(reason)`, `resumeRequested`, `resumed`, `resumeFailed`, `stop(source: intent|liveActivity|app)`, `flushed`, `pieceFinished`, `queueEmpty`, `deferred`, `terminatedRecovered`.

| From | Event | To | Effects |
|---|---|---|---|
| idle | start | starting | create the recording folder, start the Live Activity, activate the session |
| starting | started | recording | open segment 1, start the engine |
| starting | startFailed | idle | end the Live Activity, set the folder status to `incomplete` if any file exists, surface the error |
| recording | interrupted | paused | close the segment, update the Live Activity |
| paused | resumeRequested | paused | try to activate and start a new segment |
| paused | resumed | recording | update the Live Activity |
| paused | resumeFailed | paused | log, no change |
| recording or paused | stop | stopping | stop the engine, close the segment, flush the cutter; set `handoffPending` if the source is liveActivity |
| stopping | flushed | finishing | deactivate the session (notify others) |
| finishing | queueEmpty | done | write `transcript.txt`, status `done` or `incomplete`, end the Live Activity |
| finishing | deferred | finishing | keep the Live Activity at "Transcribing n of m"; resume on foreground |
| any | start while recording, paused, starting or stopping | same | no-op |
| idle, finishing or done | stop | same | no-op; `StopDictation` returns the latest text |
| finishing or done | start | starting | allowed: a new recording starts while the old one keeps transcribing in the queue |

**Edge cases to test in `DictateCoreTests`:**

- start twice;
- stop while idle;
- an interruption during `starting`, which goes to `paused`;
- stop while paused;
- a new start while the previous recording is still `finishing`;
- termination recovery of a recording with an unclosed segment;
- a 31 s piece cut at the quietest point;
- a piece of all silence;
- a 0-sample flush.

## 6. Info.plist keys, entitlements, capabilities

**App `LocalDictate/Info.plist`:**

- `UIBackgroundModes` = [`audio`]
- `NSMicrophoneUsageDescription` = "LocalDictate records your voice so it can transcribe it on this iPhone. Audio never leaves the phone."
- `NSSupportsLiveActivities` = true
- `UIFileSharingEnabled` = true
- `LSSupportsOpeningDocumentsInPlace` = true
- `CFBundleURLTypes` = one entry, scheme `localdictate`
- `ITSAppUsesNonExemptEncryption` = false (as in PDFListener)
- `INFOPLIST_KEY_CFBundleDisplayName = LocalDictate`, `INFOPLIST_KEY_UILaunchScreen_Generation = YES`, `INFOPLIST_KEY_UISupportedInterfaceOrientations = UIInterfaceOrientationPortrait`

**Widget `LocalDictateActivity/Info.plist`:**

- `NSExtension` = { `NSExtensionPointIdentifier` = `com.apple.widgetkit-extension` }

**Entitlements and capabilities:** none. The App Intents, Live Activities and background audio mode need no entitlement. With a paid Individual team and Automatic signing, Xcode registers both bundle IDs the first time the user builds to his phone.

## 7. Ordered build steps, each with its CLI check

`$S` = `/private/tmp/claude-505/s/962232231472/scratchpad`, `$P` = `~/Developer/LocalDictateiOS`. Simulator: `iPhone 18 Pro` (iOS 27.2, UDID 3ED63688-EA21-41F1-B53A-18089D003057). Commit after each step that passes.

1. **Pin the model manifest.**
   - Run `curl -s "https://huggingface.co/api/models/FluidInference/cohere-transcribe-2.0-nano-coreml/revision/98f452ae43451bd13c66d9a9ef697f439c5e8a61?blobs=true"`.
   - Select the paths under `q8/cohere_encoder.mlmodelc/` and `q8/cohere_decoder_cache_external_v3.mlmodelc/`, plus `q8/vocab.json`.
   - Download each to `$S/model-q8/` from the `resolve/<rev>/` URL and compute `shasum -a 256`.
   - Generate `Core/Sources/DictateCore/ModelManifest.swift`.
   - Check: for every LFS file, the local SHA equals the API's `lfs.sha256`, and the summed size is about 530 MB. Expect `weight.bin` sizes of 359,977,728 (encoder) and 167,981,120 (decoder).
2. **Write the Core package and tests.**
   - Check: `cd $P/Core && swift test` passes, including the section 5 edge cases and a WAV round trip: write, kill without closing, `repair`, then `afinfo` reads the right duration.
3. **Mac sanity check of model plus FluidAudio** (no install, scratchpad only).
   - Untar FluidAudio v0.18.6 into `$S/fa-src`, then `swift build -c release --product fluidaudiocli` there.
   - Make test speech: `say -o $S/test.aiff -f <a ~120-second paragraph written by the builder>` and `afconvert -f WAVE -d LEI16@16000 -c 1 $S/test.aiff $S/test.wav`.
   - Check: `$S/fa-src/.../fluidaudiocli cohere-transcribe $S/test.wav --model 2.0-nano --model-dir $S/model-q8 --language en --transcript-mode clean` prints text that matches the paragraph closely. This proves the pinned files and the API before any iOS code.
4. **Write the project file and an empty app shell** (both targets, the package reference, a placeholder `ContentView` and a placeholder Live Activity).
   - Check: `plutil -lint $P/LocalDictate.xcodeproj/project.pbxproj`.
   - Check: `xcodebuild -project $P/LocalDictate.xcodeproj -list` shows both targets and a `LocalDictate` scheme.
   - Check: `xcodebuild -project ... -resolvePackageDependencies` resolves FluidAudio 0.18.6.
   - Check: `xcodebuild -project ... -scheme LocalDictate -destination 'platform=iOS Simulator,id=3ED63688-EA21-41F1-B53A-18089D003057' -derivedDataPath $P/build build` prints `** BUILD SUCCEEDED **`, and `ls $P/build/Build/Products/Debug-iphonesimulator/LocalDictate.app/PlugIns/LocalDictateActivity.appex` exists.
5. **Write all app sources** (section 4).
   - Check: the same build succeeds with zero errors. Grep the build log for `warning:` in our files and fix any concurrency or deprecation warnings that are ours.
   - Check: `plutil -p .../LocalDictate.app/Info.plist` shows every key in section 6.
   - Check: `find .../LocalDictate.app -name "*.appintents*"`, then grep the extracted metadata (`Metadata.appintents/extract.actionsdata`) for all seven intent type names.
6. **Simulator run checks** (no mic, no Shortcuts app).
   - Boot: `xcrun simctl boot <udid>`. Install: `xcrun simctl install <udid> <app>`.
   - Launch: `xcrun simctl launch <udid> com.cmwilson.localdictate.ios -debugDownloadModel YES`. The DEBUG-only argument starts the download without a tap.
   - Wait for `Library/Application Support/Models/cohere-2.0-nano-q8-98f452ae/verified.json` in `xcrun simctl get_app_container <udid> com.cmwilson.localdictate.ios data`. Check that it exists and that its revision matches.
   - Copy `$S/test.wav` into the data container's `Documents/selftest.wav`, then run `xcrun simctl launch ... -debugSelfTest YES`. This runs the PieceCutter plus TranscriptionEngine over the file exactly as live audio (pieces, silence gate, split retry) and writes `Documents/selftest.txt`.
     - Check: the text is close to the paragraph.
     - If Core ML fails on the simulator (it has no Neural Engine), record the error and continue. Step 3 already covers the model, and the phone test decides.
   - Run `xcrun simctl launch ... -debugFakeActivity YES` (DEBUG only: starts the Live Activity without recording and steps it through recording, paused, finishing and done, 8 s each, ; right after launching it, background the app with `xcrun simctl launch <udid> com.apple.Preferences`). During each phase, take `xcrun simctl io <udid> screenshot $S/la-<phase>.png`. The lock screen can't be reached from the CLI, so check the Dynamic Island and banner. Check: the screenshots show the four phases.
   - Repair test: run `-debugCrashMidRecording YES` (DEBUG only: writes a fake recording from `selftest.wav` with an unclosed segment and `exit(0)`), relaunch normally, and check that `recording.json` shows `endedBy: terminated` and that `transcript.txt` exists.
   - Shut down: `xcrun simctl shutdown <udid>`.
7. **Write the README** (Portion style).
   - Check: `grep -c '—' README.md` returns 0.
   - Final `git log --oneline`, and report.

## 8. What the simulator can and cannot verify

| Simulator CAN verify | Simulator CANNOT verify (phone only) |
|---|---|
| Both targets compile and link; FluidAudio resolves | Microphone capture (the simulator would use the Mac mic, which is forbidden here) |
| Model download, SHA check, folder layout, Files visibility | Recording while locked or while switching apps (background audio) |
| Core logic via `swift test` | Interruptions: calls, Siri, other audio (the mixWithOthers question) |
| Transcription of a file, on CPU at best (no Neural Engine); may fail, and that doesn't block | Neural Engine speed, first-compile time, and whether the Neural Engine runs in the background |
| Live Activity layout in each phase | The Live Activity buttons running intents from the lock screen; `continueInForeground` |
| App Intents metadata present | Action Button, real Shortcuts runs, the `shortcuts://` handoff |
| Crash recovery of an unclosed WAV | Jetsam or memory pressure on a 20-minute recording; battery and heat |

## 9. Shortcut recipes for the user to build by hand

The builder must not create these.

**A. "LocalDictate to Note"** (the name must be exact; the app opens it by name).

1. Receive **Text** input, If there's no input: **Continue**.
2. **If** Shortcut Input has no value, then **Get Clipboard** and set the variable `Text`. Otherwise set `Text` to Shortcut Input. End If.
3. **Create Note** with `Text` in folder **transcriptions** (the folder `transcribe-audio-function` already uses), Open When Run off.
4. Optional: **Copy to Clipboard** `Text` (the Live Activity path already did this; harmless).

**B. "LocalDictate Toggle"** (assign to the Action Button).

1. **Is Dictating** (LocalDictate).
2. **If** Is Dictating is true:
   - **Stop Dictation** (LocalDictate);
   - **Copy to Clipboard** the Transcript;
   - **Run Shortcut** "LocalDictate to Note" with input Transcript.
3. Otherwise: **Start Dictation** (LocalDictate).
4. End If.

Then: Settings > Action Button > Shortcut > LocalDictate Toggle.

**C. "LocalDictate Latest"** (catch-up, optional).

1. **Get Latest Transcript**.
2. **Run Shortcut** "LocalDictate to Note" with it.

**First run on the phone:** open the app, allow the microphone, tap Download model, and wait for Ready. Auto-lock can stay on.

## 10. Only the user can test on the phone (after he asks for the install)

- **P1.** Start from the Action Button with the screen locked. Record 2 min with the phone locked, and confirm the recording indicator and the Live Activity timer.
- **P2.** Switch apps during a recording (Safari, Messages) and use the phone normally. Recording continues.
- **P3.** A 20-minute dictation. The Action Button stop gives a note in "transcriptions" and the text on the clipboard, and the status line is absent.
- **P4.** Play a podcast or music during a recording. Does recording continue (mixWithOthers, D10)? Note how much podcast audio ends up in the transcript, with the speaker versus a headset. Also: with a Bluetooth headset, confirm the podcast keeps playing (at call quality) and the transcript holds his voice, not the podcast.
- **P4b.** Connect and disconnect the headset mid-recording. The recording continues on the new mic with no gap longer than about a second, and the manifest names both inputs.
- **P5.** Take a phone call mid-recording, then hang up. The Live Activity shows Paused, then recording resumes. If it doesn't, Resume works. There are two or more segment files in Files.
- **P6.** Trigger Siri mid-recording. Same checks as P5.
- **P7.** The Live Activity Stop from the lock screen. Does it ask to unlock and open the app, then run "LocalDictate to Note"? If it doesn't come forward, opening the app later should make the note.
- **P8.** Background transcription: after P3, is the result complete with no status line, or did pieces defer to the foreground? (This answers D14.)
- **P9.** First model preparation time and per-recording speed. Battery and heat over a 20-minute session.
- **P10.** Force-quit during a recording. The app is relaunched and the recording is recovered, with audio intact and the transcript finished.

## 11. Answered by the user (12-09-26)

1. Mic: the default input at all times, so a connected headset's mic when there is one (any headphones; he doesn't own AirPods). Applied in D10 and 4.2.
2. The phone is an iPhone 17 Pro (not the Pro Max the speed figures come from; he corrected this 12-09), paired with Xcode as `CMW-CXQTKGDGD7`, on iOS 27. The plan keeps its iOS 26.0 deployment target, which runs on 27.
3. Notes folder: "transcriptions". Applied in recipe A.

## Sources checked for this plan

- FluidAudio v0.18.6: source tag `c95fd7a2b744a70d6c58631093d5b6f8eabc81cd`; API signatures read from `Sources/FluidAudio/ASR/Cohere/CoherePipeline.swift` (`loadModels`, `transcribe`, `transcribeLong`, `isEffectivelySilent`, `TranscriptionResult.cappedWindows`); `Documentation/ASR/Cohere.md`; Apache 2.0 LICENSE; `Package.swift` declares iOS 17. Its network code is only the downloaders, which this app doesn't call.
- HF model repo `FluidInference/cohere-transcribe-2.0-nano-coreml`: revision `98f452ae...`, last modified 2026-12-08, license apache-2.0; file sizes and LFS hashes from the API.
- Apple: `AudioRecordingIntent` (iOS 18; Live Activity required or recording stops); `LiveActivityIntent` (runs in the app process without opening the app); `AppIntent.supportedModes` and `continueInForeground(_:alwaysConfirm:)` (iOS 26; throws `notAllowed`); `mixWithOthers`; "Handling audio interruptions" (`setPrefersNoInterruptionsFromSystemAlerts`, iOS 27 life-cycle notifications); Audio Session Programming Guide (an interruption is a competing session not categorized to mix with yours; an end event is not guaranteed); Shortcuts user guide "Run a shortcut from a URL" (`input=clipboard`).
- Local: `~/Developer/Portion/Portion.xcodeproj/project.pbxproj` (hand-made app plus extension, objectVersion 56, no shared schemes); `~/Developer/PDFListener/PDFListener/Info.plist` (`UIBackgroundModes` audio); his shortcuts `transcribe-audio-function`, `record-audio-pipeline` and `dictation-plus-output`, read only.
- **Not verified:**
  - Whether a mixable record session survives Podcasts or Music on iOS 26/27 (P4).
  - Whether Live Activity buttons honour `continueInForeground` from the lock screen (P7).
  - Whether the Neural Engine runs in the background (P8).
  - Whether FluidAudio's Cohere path runs on the iOS Simulator.
  - Whether Xcode honours SwiftPM traits in a pbxproj package reference (not used; FluidAudio's default traits are accepted, at the cost of extra binary size).
