# LocalDictate for iPhone

Records speech on the iPhone and turns it into text entirely on the device, with Cohere Transcribe 2.0 Nano (Core ML, run through FluidAudio). Start and stop from the Action Button or a Shortcut; the transcript comes back as text, and the Live Activity Stop button hands it to a "LocalDictate to Note" shortcut. The only network use is the one-time model download.

The build plan and the reasons for each decision are in `PLAN.md`.

## Build and install

1. Open `LocalDictate.xcodeproj` in Xcode. FluidAudio 0.18.6 resolves from Swift Package Manager.
2. Check **Signing & Capabilities** for both targets (`Team` is `25M98A7K39`; bundle identifiers `com.cmwilson.localdictate.ios` and `com.cmwilson.localdictate.ios.activity`).
3. Choose your iPhone and press **Run**. The app needs iOS 26 or later.
4. First run: open the app, allow the microphone, tap **Download model** (about 530 MB), and wait for **Ready**.

The Core logic has its own tests: `cd Core && swift test`.

## Shortcut names

The app calls and expects these names exactly. The recipes are in section 9 of `PLAN.md`.

| Shortcut | Job |
| --- | --- |
| `LocalDictate to Note` | Receives text and creates a note in the **transcriptions** folder. The app runs it by name after the Live Activity Stop. |
| `LocalDictate Toggle` | For the Action Button: stops and sends the transcript to the note shortcut when dictating, starts otherwise. |
| `LocalDictate Latest` | Optional catch-up: gets the latest transcript and sends it to the note shortcut. |

App Intents: Start Dictation, Stop Dictation (returns text), Is Dictating, Get Latest Transcript, Transcribe Audio File.

## The main screen

- While recording, "Recording m:ss" counts up under the Record/Stop button; a pause shows "Paused at m:ss" and stops the count.
- Each recording: swipe left to delete (no confirm), or long-press for Copy, Copy with, Share, Share with, Save to Note, Retry and Delete. The same actions are on its page, where a tap on Copy or Share uses the transcript alone and a hold opens the prompts.
- **Prompts** (top left) lists the prompts that Copy with and Share with put before the transcript, with a blank line between. Add, edit, swipe to delete, or Edit to reorder. A prompt needs a name and some text to show in the menus. It starts with "Meeting summary". Save to Note always saves the transcript alone. The list is kept in the app's settings (`PromptStore`), separate from the Mac's.
- **Clear All** (top right) deletes every recording that isn't recording, transcribing or being retried, after one confirm. The app isn't meant to keep anything.

## How it is put together

| Path | Job |
| --- | --- |
| `Core/` | Local Swift package `DictateCore`: WAV writer and repair, piece cutter, silence search, transcript assembly, recording store and launch recovery, the state machine, the pinned model manifest, and the exact status strings. Tested with `swift test`; the app compiles the same files by path. |
| `Core/Sources/DictateEngine` | The recorder (AVAudioEngine to 16 kHz mono segment files), the transcription engine, the audio file loader and the model installer. Shared with the Mac app (`~/Developer/LocalDictate`); the app compiles these files by path too. |
| `LocalDictate/Audio/` | The audio session (category, interruptions, route changes). |
| `LocalDictate/Transcription/` | The model state shown in the UI. The download itself is `ModelInstaller` in `Core`. |
| `LocalDictate/DictationController.swift` | The one owner of state: recorder, engine, store, Live Activity. Intents and views go through it. |
| `LocalDictate/Intents/` | The App Intents and the App Shortcuts. |
| `LocalDictate/Handoff/` | Clipboard plus the `shortcuts://` URL for the note. |
| `LocalDictate/Prompts/` | The saved prompts and the Prompts screen. The prompt type, how one is applied, and the Mac's text-file format are `Prompts.swift` in `Core`. |
| `Shared/` | Compiled into both targets: the Live Activity attributes and its two button intents. |
| `LocalDictateActivity/` | The widget extension: lock screen and Dynamic Island views. |
| `LocalDictate/Debug/` | DEBUG-only launch arguments for simulator checks. |

## Where files live

- Recordings: `Documents/Recordings/<yyyy-MM-dd HHmmss>/`, visible in Files under On My iPhone > LocalDictate. Each folder holds `segment-NNN.wav`, `recording.json`, `transcript.txt`, and `transcript-retry.txt` after a Retry. The audio is deleted by the app: right after a transcript with text is written, or after a successful Retry. A failed recording or "no speech found" keeps its audio for 1 hour after it finished, so Retry can run, then the audio is deleted. `recording.json` and the transcripts stay until you delete the recording. The rule is `AudioRetention` in `Core`, shared with the Mac app.
- Model: `Application Support/Models/cohere-2.0-nano-q8-98f452ae/`, excluded from backup.

## Notes

- Hyphens, not em dashes, in anything written here.
- The project file is hand-written, in the shape of Portion's; there is no XcodeGen or Tuist.
