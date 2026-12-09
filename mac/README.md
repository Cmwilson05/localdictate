# LocalDictate

A macOS menu bar app for local dictation. It records and transcribes in-process with Cohere Transcribe 2.0 Nano (q8, English, clean mode) through FluidAudio, the same engine as the iPhone app. No Python, no server, no ffmpeg. Audio never leaves the Mac.

## Build and install

The engine lives in the iPhone repo's `Core/` package, so `~/Developer/LocalDictateiOS` must sit beside this repo.

    ./build.sh            # builds build/LocalDictate.app, signed with the Apple Development identity
    ./build.sh --install  # also replaces /Applications/LocalDictate.app (quits the running copy first, waits up to 30 s)

A Swift package, so it also opens in Xcode (File > Open the folder). The stable signature keeps the Microphone and Accessibility grants across rebuilds.

## Use

- Control-Space: hold to talk and release to transcribe. A tap under 0.3 s latches recording on; tap again to transcribe. While latched, Esc stops and pastes like a second tap; Shift-Esc cancels and deletes the recording.
- The text pastes at the cursor with Cmd-V (needs Accessibility) and stays on the clipboard. Pastes run in order, one at a time.
- While the model is downloading, verifying or missing, the hotkey refuses to record. While it loads, recording works and the pieces wait for the load.
- The model unloads after 10 minutes idle and reloads on the next dictation.

## Model

`~/Library/Application Support/LocalDictate/Models/cohere-2.0-nano-q8-98f452ae/`, about 530 MB, excluded from Time Machine. It downloads by itself at first launch (progress in the menu), checked against the pinned manifest in `Core`. The iPhone app uses the same manifest.

## Recordings and retention

`~/Library/Application Support/LocalDictate/Recordings/<yyyy-MM-dd HHmmss>/` holds `recording.json`, `segment-NNN.wav`, `transcript.txt` and `transcript-retry.txt`. The audio is deleted right after a transcript with text is written, or after a successful Retry. A failed recording or "no speech found" keeps its audio for 1 hour, then it is deleted (checked at launch and every 5 minutes). The manifest and transcripts stay. The rule is `AudioRetention` in `Core`, the same on the iPhone.

## Recent and Retry

The Recent submenu lists the last 10 recordings. A text item opens Copy and Save to Note; Save to Note puts the text on the clipboard and runs the "LocalDictate to Note" shortcut (synced from the iPhone), which saves it to the Notes folder "transcriptions". A failed or no-speech item with audio still kept says "click to Retry": it transcribes the whole recording again and copies the text (no paste).

## Logs

`~/Library/Logs/LocalDictate.log`

## Test modes

A first argument starting with `--` runs with no UI, no hotkey and no microphone:

    LocalDictate --download-model
    LocalDictate --transcribe-file <audio> --store <dir>   # exit 0 text, 2 no speech, 1 failed
    LocalDictate --sweep --store <dir>
    LocalDictate --retry <id> --store <dir>

`DICTATE_TEST_FAIL_PIECES=1` and `DICTATE_TEST_NOW_OFFSET=<seconds>` apply in these modes only. `DICTATE_NO_HOTKEY=1` starts the app without the hotkey.
