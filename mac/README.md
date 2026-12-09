# LocalDictate

A macOS menu bar app that wraps the local Cohere Transcribe setup (`~/.local/bin/ptt-dictate` and `transcribe-ui`; manual in `~/.local/share/cohere-transcribe/README.md`). It owns the hotkey, the paste and the server's idle stop. The recording and transcription stay in the scripts.

## Build and install

    ./build.sh            # builds build/LocalDictate.app, signed with the Apple Development identity
    ./build.sh --install  # also replaces /Applications/LocalDictate.app (quits the running copy first)

A Swift package, so it also opens in Xcode (File > Open the folder). The stable signature keeps the Microphone and Accessibility grants across rebuilds.

## Use

- Control-Space: hold to talk and release to transcribe. A tap under 0.3 s latches recording on; tap again to transcribe. Esc while latched cancels and deletes the recording.
- The server stops after 10 minutes of no activity (override for testing: `DICTATE_IDLE_SECONDS`). Quitting the app stops it too.
- `DICTATE_TEST_START_SERVER=1` starts the server at launch (testing only).

## Logs

- App: `~/Library/Logs/LocalDictate.log`
- Server: `~/Library/Logs/cohere-transcribe.log`
