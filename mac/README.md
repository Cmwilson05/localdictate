# LocalDictate

A macOS menu bar app for local dictation. It records and transcribes in-process with Cohere Transcribe 2.0 Nano (q8, English, clean or verbatim) through FluidAudio, the same engine as the iPhone app. No Python, no server, no ffmpeg. Audio never leaves the Mac.

## Build and install

Needs macOS 15 or later on Apple silicon, and Xcode or its command line tools (Swift 6.2). The engine is the shared `Core` package in `../ios/Core`, so build from this folder inside the repo.

    ./build.sh            # builds build/LocalDictate.app, signed with your Apple Development identity
    ./build.sh --install  # also replaces /Applications/LocalDictate.app (quits the running copy first, waits up to 30 s)

A Swift package, so it also opens in Xcode (File > Open the folder). The stable signature keeps the Microphone and Accessibility grants across rebuilds. Without an Apple Development identity (Xcode > Settings > Accounts makes one for a free Apple account), the app is signed ad hoc: it works, but macOS asks for both permissions again after every rebuild.

## Use

- Control-Space, or the keys picked with Change Shortcut in the menu: hold to talk and release to transcribe. A tap under 0.3 s latches recording on; tap again to transcribe. While latched, Esc stops and pastes like a second tap; Shift-Esc cancels and deletes the recording.
- The text pastes at the cursor with Cmd-V (needs Accessibility) and stays on the clipboard. Pastes run in order, one at a time.
- While the model is downloading, verifying or missing, the hotkey refuses to record. While it loads, recording works and the pieces wait for the load.
- The model loads at launch and stays loaded, so a dictation never waits for it after the first load.

## Model

`~/Library/Application Support/LocalDictate/Models/cohere-2.0-nano-q8-98f452ae/`, about 530 MB, excluded from Time Machine. It downloads by itself at first launch (progress in the menu), checked against the pinned manifest in `Core`. The iPhone app uses the same manifest.

**After a full disk, relaunch.** If the disk fills up while LocalDictate is running, transcripts can turn slow, several seconds where they took about one, and they stay slow until the app is relaunched. Free some space, then quit LocalDictate and open it again.

## Recordings and retention

`~/Library/Application Support/LocalDictate/Recordings/<yyyy-MM-dd HHmmss>/` holds `recording.json`, `segment-NNN.wav`, `transcript.txt` and `transcript-retry.txt`. The audio is deleted right after a transcript with text is written, or after a successful Retry. A failed recording or "no speech found" keeps its audio for 1 hour, then it is deleted (checked at launch and every 5 minutes). The manifest and transcripts stay. The rule is `AudioRetention` in `Core`, the same on the iPhone. The whole folder is excluded from Time Machine, set at each launch; other backup tools may still copy it.

## The menu

- **Recording m:ss** counts up while the menu is open during a recording; the menu bar icon is unchanged.
- **Copy Last Transcript** copies the newest transcript with text. **Copy Last with** copies it with a prompt in front, then a blank line.
- **Recent** lists the last 10 recordings with their time and length. A transcript opens Copy, Copy with, Show in Finder and Delete. A failed or no-speech item opens Retry (while its audio is kept), Show in Finder and Delete. An item still recording or transcribing can't be opened. Retry transcribes the whole recording again and copies the text (no paste). Delete has no confirm.
- **Clear All Recordings...** deletes every recording that isn't recording or transcribing, after one confirm.
- **Edit Prompts...** opens `~/Library/Application Support/LocalDictate/Prompts.txt` in TextEdit, writing it the first time with "Meeting summary". Each prompt is a line `# Name` with its text under it, up to the next `# ` line; anything above the first prompt is ignored. The menu reads the file each time it opens. Until the file exists the menu uses the built-in "Meeting summary". While prompts are shared, it opens the shared file instead.
- **Share Prompts in a Folder...** asks for a folder the iPhone can see too, such as a LocalDictate folder in iCloud Drive, and keeps `Prompts.txt` there. If the folder already has one, the Mac takes that list and adds any prompts of its own that the file doesn't have; with no file, the Mac's list becomes the file. Then choose the same folder on the iPhone (Prompts, Share Prompts in a Folder...). The menu reads the shared file each time it opens, off the main thread, and waits up to 0.4 s for it; if the file is still coming down it shows the last list it read. The last save wins: there is no merging of two edits made at the same time. macOS may ask once to let LocalDictate use files in iCloud Drive. The item becomes **Stop Sharing Prompts**, which copies the shared list into this Mac's own file and leaves the shared file where it is. The folder's path is saved in the app's defaults as `promptsFolder`. Whatever syncs the folder stores the prompt text; transcripts and audio never go there.
- **Files as prompts.** While prompts are shared, every other `.md` or `.txt` file in the folder is a prompt too: named after the file, with the whole file as its text, top lines and headings included. So a long prompt can stay a file of its own, and a folder that already holds such files can be the shared folder. They come after the `Prompts.txt` ones in the Copy with menus, under a line, and are read with the shared file each time the menu opens. An empty file or one over 256 KB is left out, and at most 40 files are taken. Stop Sharing drops them from the menus and leaves the files alone.
- **Transcripts: Clean / Verbatim.** Clean (the default) leaves out fillers like "um" and repeated words; Verbatim writes everything as spoken. A change applies to what's transcribed after it, Retry included. Saved in the app's defaults as `transcriptStyle`, separate from the iPhone's.
- **Change Shortcut...** asks for a press of the keys to use in place of Control-Space: a key with Control, Option or Command, or a function key on its own. Three kinds are refused: Esc (it stops a latched recording), Command-V (the app pastes with it) and a combination macOS has switched on for a shortcut of its own, such as Spotlight's. The current shortcut is let go while the window is open, so pressing it there shows it and doesn't start a recording. Save applies the new one at once and keeps it in the app's defaults as `shortcutKeyCode` and `shortcutModifiers`; Use Control-Space goes back. macOS reports a combination as set up even when another app already has it, so the app can't warn about that one. Not available during a recording.
- Back-to-back pastes: a paste within 60 s of the last, in the same app, starts with a space.

## Logs

`~/Library/Logs/LocalDictate.log`

## Test modes

A first argument starting with `--` runs with no menu bar icon, no hotkey and no microphone:

    LocalDictate --download-model
    LocalDictate --transcribe-file <audio> --store <dir>   # exit 0 text, 2 no speech, 1 failed
    LocalDictate --sweep --store <dir>
    LocalDictate --retry <id> --store <dir>
    LocalDictate --share-prompts <dir>                     # the Share Prompts join on this Mac's list; prints the names, then the folder's file prompts; saves no setting
    LocalDictate --shortcut <key code> <modifier flags>    # how a combination is named and judged (control 4096, option 2048, shift 512, command 256); saves nothing
    LocalDictate --test-shortcut-window [dir]              # shows the Change Shortcut window for about three seconds and works it with made-up presses; saves nothing; with a folder, leaves two pictures of the window there

`DICTATE_TEST_FAIL_PIECES=1` and `DICTATE_TEST_NOW_OFFSET=<seconds>` apply in these modes only. `DICTATE_NO_HOTKEY=1` starts the app without the hotkey.
