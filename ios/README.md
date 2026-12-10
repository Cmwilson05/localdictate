# LocalDictate for iPhone

Records speech on the iPhone and turns it into text entirely on the device, with Cohere Transcribe 2.0 Nano (Core ML, run through FluidAudio). Start and stop in the app, from the Live Activity, or from a shortcut (the Action Button can run one); Stop Dictation hands the transcript back as text. The only network use is the one-time model download.

The build plan and the reasons for each decision are in `PLAN.md`.

## Build and install

1. Open `LocalDictate.xcodeproj` in Xcode. FluidAudio 0.18.6 resolves from Swift Package Manager.
2. In **Signing & Capabilities**, set **Team** to your own Apple account for both targets, and change the bundle identifiers (`com.cmwilson.localdictate.ios` and `com.cmwilson.localdictate.ios.activity`) to your own. The project file is written by `tools/genproj.py`, so make the same changes there (`DEVELOPMENT_TEAM` and `PRODUCT_BUNDLE_IDENTIFIER`), or they're lost the next time it runs.
3. Choose your iPhone and press **Run**. The app needs iOS 26 or later.
4. First run: open the app, allow the microphone, tap **Download model** (about 530 MB), and wait for **Ready**.

The Core logic has its own tests: `cd Core && swift test`.

## Shortcuts

The app offers these actions to Shortcuts: Start Dictation, Stop Dictation (returns the text), Is Dictating, Get Latest Transcript and Transcribe Audio File. For the Action Button, one shortcut can do both: if Is Dictating, Stop Dictation and do what you like with the text (copy it, make a note); otherwise Start Dictation. Section 9 of `PLAN.md` has the shortcuts the app was first built around.

## The main screen

- While recording, "Recording m:ss" counts up under the Record/Stop button; a pause shows "Paused at m:ss" and stops the count.
- Each recording: swipe right to share the transcript, swipe left to delete (no confirm), or long-press for Copy, Copy with, Share, Share with, Retry and Delete. The same actions are on its page, where a tap on Copy or Share uses the transcript alone and a hold opens the prompts.
- **Prompts** (top left) lists the prompts that Copy with and Share with put before the transcript, with a blank line between. Add, edit, swipe to delete, or Edit to reorder. A prompt needs a name and some text to show in the menus. It starts with "Meeting summary". The list is kept in the app's settings (`PromptStore`).
- **Share Prompts in a Folder...** (on the Prompts screen) keeps the list in a `Prompts.txt` file in a folder you pick in Files, so the Mac app can use the same list. Pick the folder the Mac shares through, such as a LocalDictate folder in iCloud Drive. If the folder already has a `Prompts.txt`, the iPhone takes that list and adds any prompts of its own that the file doesn't have; with no file, the iPhone's list becomes the file. After that the app reads the file when it comes forward and when the Prompts screen opens, and writes it a second after an edit. The last save wins: there is no merging of two edits made at the same time. The app keeps its own copy, so the prompts still work when the folder can't be reached. Stop Sharing keeps the list on the iPhone and leaves the file where it is. Whatever syncs the folder stores the prompt text; transcripts and audio never go there.
- **Files as prompts.** While prompts are shared, every other `.md` or `.txt` file in the folder is a prompt too: named after the file, with the whole file as its text, top lines and headings included. So a long prompt can stay a file of its own, and a folder that already holds such files can be the shared folder. They show under From Files on the Prompts screen and after the list in Copy with and Share with. They aren't edited in the app: change the file where it lives. The app reads them when it comes forward and when the Prompts screen opens, and keeps its last copy of each for when the folder can't be reached. An empty file or one over 256 KB is left out, and at most 40 files are taken. Stop Sharing drops them from the app and leaves the files alone.
- **Settings** (the gear, top left) chooses Clean (the default) or Verbatim transcripts. A change applies to what's transcribed after it. Below that, About holds the version, the privacy facts, the consent line, the credits and the license.
- **Clear All** (top right) deletes every recording that isn't recording, transcribing or being retried, after one confirm.

## How it is put together

| Path | Job |
| --- | --- |
| `Core/` | Local Swift package `DictateCore`: WAV writer and repair, piece cutter, silence search, transcript assembly, recording store and launch recovery, the state machine, the pinned model manifest, and the exact status strings. Tested with `swift test`; the app compiles the same files by path. |
| `Core/Sources/DictateEngine` | The recorder (AVAudioEngine to 16 kHz mono segment files), the transcription engine, the audio file loader and the model installer. Shared with the Mac app (`../mac`); the app compiles these files by path too. |
| `LocalDictate/Audio/` | The audio session (category, interruptions, route changes). |
| `LocalDictate/Transcription/` | The model state shown in the UI. The download itself is `ModelInstaller` in `Core`. |
| `LocalDictate/DictationController.swift` | The one owner of state: recorder, engine, store, Live Activity. Intents and views go through it. |
| `LocalDictate/Intents/` | The App Intents and the App Shortcuts. |
| `LocalDictate/Prompts/` | The saved prompts, the Prompts screen and the shared folder (kept as a bookmark). The prompt type, how one is applied, the `Prompts.txt` format, the shared file's read, write and first join (`SharedPrompts`) and the folder's files as prompts (`PromptFiles`) are `Prompts.swift` in `Core`. |
| `Shared/` | Compiled into both targets: the Live Activity attributes and its two button intents. |
| `LocalDictateActivity/` | The widget extension: lock screen and Dynamic Island views. |
| `LocalDictate/Debug/` | DEBUG-only launch arguments for simulator checks. |

## Where files live

- Recordings: `Documents/Recordings/<yyyy-MM-dd HHmmss>/`, visible in Files under On My iPhone > LocalDictate. Each folder holds `segment-NNN.wav`, `recording.json`, `transcript.txt`, and `transcript-retry.txt` after a Retry. The audio is deleted by the app: right after a transcript with text is written, or after a successful Retry. A failed recording or "no speech found" keeps its audio for 1 hour after it finished, so Retry can run, then the audio is deleted. `recording.json` and the transcripts stay until you delete the recording. The rule is `AudioRetention` in `Core`, shared with the Mac app. The whole folder is excluded from backup (`RecordingStore.excludeFromBackup`), so iCloud and Finder backups don't hold it.
- Model: `Application Support/Models/cohere-2.0-nano-q8-98f452ae/`, excluded from backup.

## Notes

- Hyphens, not em dashes, in anything written here.
- The project file is written by `tools/genproj.py` (run it after adding a Swift file); there is no XcodeGen or Tuist.
