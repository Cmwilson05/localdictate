# LocalDictate - build plan

A menu bar app that wraps the existing local transcription setup. Everything below is decided; do not redesign. If something here turns out to be impossible, stop and report rather than improvise.

## 0. Ground rules for the builder

- Write only to: `~/Developer/LocalDictate/` (new), `~/.local/bin/transcribe-ui`, `~/.local/bin/ptt-dictate`, `~/.local/share/cohere-transcribe/README.md`, `/Applications/LocalDictate.app`, the scratchpad `/private/tmp/claude-505/s/962232231472/scratchpad/`, and the runtime files the scripts and app create (`~/Library/Caches/cohere-transcribe/`, `~/Library/Logs/cohere-transcribe.log`, `~/Library/Logs/LocalDictate.log`).
- Never touch: the Obsidian vault, Shortcuts, System Settings or TCC (privacy settings), `~/.cache/huggingface`, or any file in `~/Developer/cohere-transcribe-ui` (simonw's repo). `ptt_transcribe.py` is not edited.
- Never record from the mic or synthesize keystrokes: do not run `ptt-dictate start` or the bare toggle, do not press the hotkey, and do not trigger the app's record or paste paths. Never call `AXIsProcessTrustedWithOptions` with prompt during tests.
- Back up every file before editing it (step 1). Replace scripts atomically: write `<file>.new`, `chmod +x`, then `mv` it over. The user may press his hotkey at any moment.
- You may stop and start the transcription server; it restarts in seconds. Leave it running at the end (step 12).
- Git: local `git init` and commit only. No GitHub repo, no push.
- Write prose with hyphens, never em dashes.

## 1. Decisions (fixed)

- **Name:** `LocalDictate`, folder `~/Developer/LocalDictate`, bundle id `com.cmwilson.localdictate`, installed as `/Applications/LocalDictate.app`.
- **Format: SwiftPM package plus `build.sh`.** Reason: `swift build` is deterministic from the CLI and a hand-written `project.pbxproj` is the most error-prone thing to generate. `Package.swift` still opens in Xcode (File > Open the folder).
- **Hotkey:** Control-Space through Carbon `RegisterEventHotKey`, a constant, not configurable in v1. Esc (no modifiers) is registered **only while a recording is latched**, so it never steals Esc otherwise.
- **Tap vs hold:** a press released in under 0.3 s latches recording on; the next press stops and transcribes. A press held 0.3 s or longer is hold-to-talk, transcribed on release. Esc or the menu's Cancel Recording cancels (deletes) the current recording.
- **Idle stop:** 10 min constant. Test-only override: the env var `DICTATE_IDLE_SECONDS`.
- **Server ownership:** the scripts own the process (detached, with a pid file); the app drives them through `transcribe-ui --start|--status|--stop`. The coordinator's change 5 said "child Process"; going through the scripts is the same ownership with one pid file as the source of truth, and an app crash leaves a server the next launch adopts. The app stops the server when it quits (including an adopted one) and when it goes idle.
- **Paste:** the app runs `ptt-dictate` with `PTT_NOPASTE=1 PTT_NONOTIFY=1`, reads the text from stdout (the script has already run `pbcopy`), and posts Cmd-V itself with `CGEvent`. Sounds stay in the script.
- **No hardened runtime, no sandbox, no entitlements file.** The app is local-only. The sandbox would block spawning `~/.local` scripts and ffmpeg.

## 2. Script changes

### 2a. `~/.local/bin/transcribe-ui` (rewrite, same help style)

Constants: `REPO`, `URL=http://127.0.0.1:8777`, `LOG=$HOME/Library/Logs/cohere-transcribe.log`, `RUN=$HOME/Library/Caches/cohere-transcribe`, `PIDF=$RUN/server.pid`, `LOCK=$RUN/start.lock`. `mkdir -p "$RUN"`. Prepend `/opt/homebrew/bin` and the system dirs to `PATH` (same line as `ptt-dictate`).

Functions:
- `is_server PID`: `kill -0 PID` and `ps -p PID -o command=` contains `server.py`.
- `server_pid`:
  1. If `$PIDF` exists and `is_server` holds for it, print it.
  2. Else remove a stale `$PIDF`. Take `p=$(lsof -nP -t -iTCP:8777 -sTCP:LISTEN | head -1)`; if `is_server $p`, write it to `$PIDF` and print it. This adopts a server started some other way.
  3. Else print nothing.
- `ready`: `curl -s --max-time 2 "$URL/info" | grep -q '"status":"ready"'`.
- `port_foreign`: lsof shows a listener on 8777 whose command doesn't contain `server.py`.
- `start_bg` (never blocks on the model):
  1. Acquire the lock with `shlock -f "$LOCK" -p $$`: retry every 0.1 s, up to 10 s, then exit 1 with "could not get start lock".
  2. Under the lock: if `server_pid` is non-empty, do nothing. Else if `port_foreign`, release the lock and exit 1 with "port 8777 in use by <command>". Else:
     - `echo "=== start $(date '+%F %T')" >>"$LOG"`
     - `(cd "$REPO" && PYTHONUNBUFFERED=1 nohup .venv/bin/python server.py >>"$LOG" 2>&1 </dev/null & echo $! >"$PIDF")`
     - `PYTHONUNBUFFERED=1` matters: uvicorn writes access lines to stdout, which is block-buffered when stdout is a file, and the app reads those lines to measure idle.
  3. `rm -f "$LOCK"`.
- `wait_ready`: wait up to 120 x 0.5 s for `ready`. If the pid dies meanwhile, fail early. On failure: "server not ready after 60s; see $LOG", exit 1.

Commands:
- (none) and `--no-open`: `start_bg`, then `wait_ready`. Without `--no-open`, `open "$URL/"`.
- `--start`: `start_bg` only, exit 0.
- `--status`: print exactly one word: `stopped` (no `server_pid`), `ready` (pid and `ready`), or `loading` (pid, not ready). Always exit 0.
- `--stop`:
  1. `p=$(server_pid)`. If empty, print "not running" and exit 0.
  2. `kill -TERM $p`, wait up to 10 s (0.1 s steps) for it to exit, then `kill -KILL` if still alive.
  3. `rm -f "$PIDF"`, print "stopped".
- `--help`: update the header comment lines and the `sed -n` range to match.

### 2b. `~/.local/bin/ptt-dictate` (edit; the toggle and existing flags keep working)

- **Subcommands `start`, `stop`, `cancel`** (bare words, alongside the existing `--cancel`, which stays as an alias). Update the header and help.
- **`start`:**
  - If `recording`, print the current path (`cat "$CUR"`) and exit 0 (idempotent).
  - Otherwise, the existing start block, but:
    - The server kick becomes `"$HOME/.local/bin/transcribe-ui" --start >/dev/null 2>&1 &`.
    - After launching ffmpeg: `sleep 0.4`. If ffmpeg is no longer alive (`recording` fails):
      - `rm -f "$PIDF"`; delete the WAV only if it is missing or 0 bytes.
      - `sound Basso`; `notify` "Recording didn't start: $(tail -2 "$STATE/ffmpeg.log")"; exit 1.
    - On success, print the WAV path and exit 0.
- **`stop`:**
  - If not `recording`, print "not recording" to stderr and exit 2.
  - Otherwise, **read `f=$(cat "$CUR")` before `stop_ffmpeg`.** This fixes a race where a new `start` overwrites `$CUR` while stop waits on ffmpeg.
  - Then `stop_ffmpeg`, `sound Pop`, `transcribe_and_paste "$f"`.
  - Apply the same capture-first fix to the toggle's stop path.
- **`cancel`:** same as `--cancel`. Also capture `f` before `stop_ffmpeg`.
- **Bare toggle:** unchanged behavior, `start` if not recording, else `stop`. Implement as a dispatch to the two functions so the logic exists once.
- **`PTT_NONOTIFY=1`:** `notify()` prints its message to stderr instead of calling `osascript`. The app always sets it, so the app's runs never call `osascript`.
- **Keep untouched:** the recordings folder, file naming, the `.txt`, `.log` and piece retry (`ptt_transcribe.py`), `pbcopy`, `--retry` and `--open`.
- **Exit codes, documented in the help:** 0 ok (with `PTT_NOPASTE`, the text on stdout), 1 failed (recording kept, reason on stderr under `PTT_NONOTIFY`), 2 not recording.

### 2c. `~/.local/share/cohere-transcribe/README.md`

Update:
- The **Pieces** entries for both scripts: new subcommands and flags, the pid file and lock under `~/Library/Caches/cohere-transcribe/`, the log always at `~/Library/Logs/cohere-transcribe.log`, and `PTT_NONOTIFY`.
- Add a **LocalDictate** entry:
  - where the app lives, and how to build and install it (`./build.sh`)
  - the hotkey and the tap/hold rule
  - idle stop after 10 min
  - quitting the app stops the server
  - its log `~/Library/Logs/LocalDictate.log`
- **Permissions:**
  - Microphone and Accessibility now go to LocalDictate.
  - The Shortcuts entries remain for terminal-free use without the app; the keyboard shortcut on "Dictate (local)" should be removed by the user.
- **Known limits:**
  - replace the "Toggle, not hold-to-talk" line (the app does hold-to-talk)
  - replace the "server stays running" line with the idle stop

Keep the file's existing style. No em dashes.

## 3. App file layout

```
~/Developer/LocalDictate/
  Package.swift          swift-tools-version 5.9; platforms [.macOS(.v14)];
                         one executableTarget "LocalDictate", path Sources/LocalDictate;
                         swiftLanguageVersions [.v5]. No dependencies.
  build.sh               build, bundle, sign, install (section 6)
  Resources/Info.plist   section 6
  README.md              what it is, build/install, hotkey rule, where logs are (short, like PDFListener's)
  .gitignore             .build/  build/  .swiftpm/  *.xcuserstate  .DS_Store
  Sources/LocalDictate/
    main.swift             NSApplication.shared, setActivationPolicy(.accessory), delegate, run.
                           SIGTERM and SIGINT via DispatchSource.makeSignalSourceSignal
                           (after signal(SIGTERM, SIG_IGN)) -> AppDelegate.shutdown() then exit(0).
    Config.swift           constants (section 4)
    Log.swift              append "yyyy-MM-dd HH:mm:ss <message>\n" to ~/Library/Logs/LocalDictate.log
    Shell.swift            async run(path, args, env) -> (status, stdout, stderr), Foundation Process;
                           env = ProcessInfo env + PATH "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                           + given vars; also a fire-and-forget variant.
    Hotkey.swift           Carbon wrapper (section 5.1)
    Paster.swift           paste() and accessibility check (section 5.4)
    ServerManager.swift    status polling, start/stop, idle (section 7)
    ActivityMonitor.swift  log tail + connection check (section 7)
    DictationController.swift  state machine (section 5)
    StatusMenu.swift       NSStatusItem, icon, menu (section 8)
    AppDelegate.swift      wires everything; shutdown()
```

All controllers are `@MainActor` classes. Each script call runs off the main thread, with its result delivered back on the main actor.

## 4. Config constants

- `pttPath = ~/.local/bin/ptt-dictate`, `uiPath = ~/.local/bin/transcribe-ui`, expanded from `NSHomeDirectory()`.
- `serverLog = ~/Library/Logs/cohere-transcribe.log`, `appLog = ~/Library/Logs/LocalDictate.log`.
- `ffmpegPidFile = ~/Library/Caches/ptt-dictate/ffmpeg.pid`.
- Timings:
  - `tapThreshold = 0.3` s
  - `idleSeconds = Double(env["DICTATE_IDLE_SECONDS"]) ?? 600` (10 min)
  - `pollReady = 2` s while loading; `pollIdle = min(30, idleSeconds / 4)` s otherwise
- `testStartServer = env["DICTATE_TEST_START_SERVER"] == "1"` (start the server at launch; test only).
- `UserDefaults` key `mode`: `"clean"` (default) or `"verbatim"`.
- Hotkey: `kVK_Space`, `controlKey` only (Control-Space; the input-source shortcut, symbolic hotkey 60, is disabled on this Mac per the user), signature `"LDct"`, id 1. Esc: `kVK_Escape`, modifiers 0, id 2.

## 5. Dictation

### 5.1 Hotkey.swift

- `InstallEventHandler(GetApplicationEventTarget(), handler, 2, [kEventClassKeyboard/kEventHotKeyPressed, kEventClassKeyboard/kEventHotKeyReleased], userData, nil)`.
- The handler is a C function pointer and cannot capture. Pass `Unmanaged.passUnretained(self).toOpaque()` as `userData`.
- In the handler, read `EventHotKeyID` with `GetEventParameter(kEventParamDirectObject, typeEventHotKeyID)` and dispatch `(id, isPressed)` to a closure on the main actor.
- `register(id:keyCode:mods:) -> Bool` and `unregister(id:)`.
- If `RegisterEventHotKey` fails (for example `eventHotKeyExistsErr`), log it, and the menu shows "Hotkey unavailable (in use)".
- No TCC permission is involved.

### 5.2 States

`idle`, `starting` (key down, waiting for `ptt-dictate start` to return), `held` (recording, key down), `latched` (recording, key up), `stopping` (stop issued, waiting for ffmpeg to exit). Kept separately: `inflight: Int` (stop processes still transcribing), `server: stopped|loading|ready` (from ServerManager), `lastError: String?`.

### 5.3 Transitions

| From | Event | Action | To |
|---|---|---|---|
| idle | hotkey down | `t0 = now`; run `ptt-dictate start` (env PTT_NONOTIFY=1, PTT_MODE); ServerManager.noteActivity(); ServerManager shows `loading` if it was `stopped` | starting |
| starting | start returns 0 | if the key is already up: decide by `upTime - t0` (< 0.3 latched, else run stop); else held | held / latched / stopping |
| starting | start returns non-0 | `lastError = stderr`; error icon 5 s | idle |
| starting | hotkey up | record `upTime`; act when start returns (row above) | starting |
| held | hotkey up, `now - t0 < 0.3` | register Esc (id 2); log "latched" | latched |
| held | hotkey up, `>= 0.3` | doStop() | stopping |
| held | hotkey down (key repeat) | ignore | held |
| latched | hotkey down | doStop(); set `ignoreNextUp = true` | stopping |
| latched | hotkey up while `ignoreNextUp` | clear the flag | (same) |
| latched or held | Esc (id 2) or menu Cancel Recording | run `ptt-dictate cancel`; unregister Esc | idle |
| stopping | ffmpeg pid file gone (poll 0.05 s, max 4 s) | unregister Esc if registered | idle |
| stopping | hotkey down | ignore (sub-second window) | stopping |
| any | menu Quit or SIGTERM | shutdown() (section 7.4) | - |

`doStop()`:
1. `inflight += 1`.
2. Launch `ptt-dictate stop` with env PTT_NOPASTE=1, PTT_NONOTIFY=1, PTT_MODE=<mode>, and move to `stopping`.
3. When the process exits, `inflight -= 1` and `noteActivity()`, then by exit code:
   - **0:** `text = stdout` trimmed of its trailing newline; if not empty, `Paster.paste()`.
   - **1:** `lastError = stderr` (the recording is kept, and the message names it); error icon 5 s.
   - **2:** log only.

Edge cases this covers:
- **Accidental or short taps** latch instead of losing audio. Esc throws the recording away.
- **Releasing while the server is loading:** `ptt-dictate stop` runs `transcribe-ui --no-open`, which waits up to 60 s for ready. The icon shows transcribing; nothing is lost.
- **A press during transcription** starts a new recording (`inflight > 0` doesn't block). The server's lock serializes inference, and each result pastes where focus is when it finishes.
- **A release before `start` returns** is held until it does, so `stop` never runs before the recording exists.

### 5.4 Paster.swift

- `paste()`:
  - **If `AXIsProcessTrusted()`:** build two `CGEvent(keyboardEventSource: CGEventSource(stateID: .combinedSessionState), virtualKey: kVK_ANSI_V, keyDown: true/false)`, set `.flags = .maskCommand` on both, and post them to `.cghidEventTap`.
  - **Else:**
    - The text is already on the clipboard.
    - The first time only in this app run, call `AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt: true])`.
    - Set `lastError = "Text copied. Allow LocalDictate in Accessibility to paste."`
- Nothing calls the prompting variant at launch. The menu shows Accessibility status with the non-prompting `AXIsProcessTrusted()`.

## 6. Info.plist, build and signing

`Resources/Info.plist` keys:
- `CFBundleIdentifier` com.cmwilson.localdictate
- `CFBundleName` and `CFBundleDisplayName` LocalDictate
- `CFBundleExecutable` LocalDictate
- `CFBundlePackageType` APPL
- `CFBundleShortVersionString` 0.1
- `CFBundleVersion` 1
- `LSMinimumSystemVersion` 14.0
- `LSUIElement` true
- `NSHighResolutionCapable` true
- `NSMicrophoneUsageDescription` "LocalDictate records your voice while you hold the dictation key. Audio stays on this Mac."

`build.sh` (bash, `set -euo pipefail`, run from the package dir):
1. `swift build -c release --arch arm64`
2. `APP=build/LocalDictate.app`; `rm -rf "$APP"`; `mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"`
3. `cp .build/arm64-apple-macosx/release/LocalDictate "$APP/Contents/MacOS/"`; `cp Resources/Info.plist "$APP/Contents/"`; `printf 'APPL????' > "$APP/Contents/PkgInfo"`
4. Find the signing identity's hash instead of hard-coding the name, which contains an email address: `ID=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')`. If empty, fail with a message.
5. `codesign --force --timestamp=none --sign "$ID" "$APP"`
6. `codesign --verify --strict --verbose=2 "$APP"`
7. With `--install`:
   - `pkill -x LocalDictate || true`, then wait up to 15 s for it to exit (its SIGTERM handler stops the server).
   - `rm -rf /Applications/LocalDictate.app && ditto "$APP" /Applications/LocalDictate.app`
   - If `/Applications` is not writable, stop and report; do not use sudo.

A stable Apple Development signature keeps the designated requirement the same across rebuilds, so the Microphone and Accessibility grants survive. Ad-hoc signing would reset them on every build.

## 7. Server management (ServerManager + ActivityMonitor)

### 7.1 Status

- A timer runs `transcribe-ui --status` every `pollReady` s while `loading`, else every `pollIdle` s, and on menu open. The result sets `server`.
- At launch: one status call. If `ready` or `loading`, log "adopted server (pid from ~/Library/Caches/cohere-transcribe/server.pid)". The app never starts the server at launch except under `DICTATE_TEST_START_SERVER=1`.

### 7.2 Start and stop

- **Start:**
  - Menu "Start Server": `transcribe-ui --start`, then set `server = loading`.
  - Menu "Open Transcribe Page": run `transcribe-ui` with no args, fire-and-forget; it starts, waits, then opens.
  - The hotkey path starts the server through `ptt-dictate start`.
- **Stop:** menu "Stop Server" or idle runs `transcribe-ui --stop`. Disabled while recording or `inflight > 0`.

### 7.3 Idle measurement (no change to server.py)

`lastActivity` starts at app launch. Each idle tick, only while `server != stopped`:

1. **Recording or transcribing:** if the state isn't idle or `inflight > 0`, set `lastActivity = now`.
2. **Open connections:**
   - Run `/usr/sbin/lsof -nP -a -p <server pid> -iTCP -sTCP:ESTABLISHED -t`, with the pid read from `~/Library/Caches/cohere-transcribe/server.pid`.
   - Any output means an open connection to the server (a `/live` WebSocket, or a request in flight); set `lastActivity = now`.
   - Do this **before** the tick's `--status` call, and use `curl --max-time 2` with no keep-alive (the script already does that), so the app's own poll never counts.
3. **Log tail:**
   - Keep a byte offset into `serverLog`. Set it to the end of file at app launch and whenever the server is started, so old lines don't count.
   - Read the new bytes. If the file is now shorter than the offset, reset to 0.
   - Any new line containing `"POST /transcribe`, `"GET / HTTP`, or `WebSocket /live` sets `lastActivity = now`.
   - Lines with `GET /info` and anything else are ignored.
   - Line format, verified: `INFO:     127.0.0.1:56049 - "POST /transcribe HTTP/1.1" 200 OK`. Lines carry no timestamp; tick time is enough.
4. **Stop:** if `now - lastActivity >= idleSeconds`, log "idle stop after Ns" and run `transcribe-ui --stop`.

`noteActivity()` (called on each hotkey down and each stop completion) sets `lastActivity = now`.

### 7.4 shutdown() (Quit menu, SIGTERM, SIGINT)

1. Unregister the hotkeys.
2. If recording (the ffmpeg pid file exists): `kill(pid, SIGINT)` and wait up to 3 s for it to exit. The WAV is finalized and kept; the user can `ptt-dictate --retry`. Do not transcribe.
3. Wait up to 15 s for `inflight` to reach 0.
4. Run `transcribe-ui --stop`, synchronously.
5. Log "quit: server stopped", then `NSApp.terminate` / `exit(0)`.

## 8. Menu and icon (StatusMenu.swift)

Icon (SF Symbols, template images), by priority:
1. recording (`held` or `latched`): `mic.fill`
2. `stopping` or `inflight > 0`: `waveform`
3. server `loading`: `hourglass`
4. `lastError` within the last 5 s: `exclamationmark.triangle`
5. otherwise: `mic`

Menu, rebuilt in `menuNeedsUpdate`:
1. Disabled status line: "Server: stopped / loading / ready", plus " - recording" or " - transcribing (n)" when they apply.
2. Disabled line: "Hold Ctrl-Space to dictate, tap to latch", or "Hotkey unavailable (in use)".
3. Disabled `lastError` line (truncated to 80 chars), only if set.
4. Separator.
5. Start Server / Stop Server: one item whose title follows the state. Stop is disabled while recording or transcribing.
6. Open Transcribe Page.
7. Open Recordings Folder: `ptt-dictate --open`.
8. Cancel Recording: enabled only when `held` or `latched`.
9. Separator.
10. Clean, Verbatim: radio checkmarks, stored in UserDefaults `mode`.
11. Start at Login: checkmark from `SMAppService.mainApp.status == .enabled`; the toggle runs `register()` / `unregister()` and logs the error if it throws.
12. Accessibility: "Allowed" or "Not allowed - open settings". The latter opens `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`. The user opens it; the app never changes it.
13. Separator.
14. Quit LocalDictate: runs shutdown().

## 9. Build steps, each with its check

Run each check and stop on failure. `S=/private/tmp/claude-505/s/962232231472/scratchpad`.

1. **Backups.**
   - `B=$S/backup-$(date +%H%M%S)`; `mkdir -p "$B"`
   - `cp -p ~/.local/bin/transcribe-ui ~/.local/bin/ptt-dictate ~/.local/share/cohere-transcribe/README.md ~/.local/share/cohere-transcribe/ptt_transcribe.py "$B/"`
   - Check: `cmp` each copy against its original.
2. **transcribe-ui.** Write it as in 2a, atomically. Check:
   - `bash -n`, then `transcribe-ui --help`.
   - `transcribe-ui --status` prints `ready`, and `cat ~/Library/Caches/cohere-transcribe/server.pid` equals the lsof listener pid. This adopts the server running now.
   - `transcribe-ui --stop` prints `stopped`; `pgrep -f 'python server.py'` finds nothing; `--status` prints `stopped`.
   - Race: `transcribe-ui --start & transcribe-ui --start & transcribe-ui --no-open; wait` exits 0, and `pgrep -f 'python server.py' | wc -l` is 1.
   - `tail -5 ~/Library/Logs/cohere-transcribe.log` shows `=== start` and `Application startup complete`.
   - Unbuffered: `curl -s 127.0.0.1:8777/robots.txt >/dev/null`, then within 2 s `tail -1` of the log contains `robots.txt`.
   - Foreign-port path: by reading the code only, not by occupying the port.
3. **ptt-dictate.** Edit as in 2b, atomically. Check:
   - `bash -n`; `--help` lists the subcommands.
   - `ptt-dictate stop; echo $?` gives 2. `ptt-dictate cancel; echo $?` gives 0.
   - `grep -c osascript` still shows the paste and notify lines, and `notify()` is guarded by `PTT_NONOTIFY`.
   - Retry on a copy, never on the original: `cp "$(ls -t ~/Library/Application\ Support/ptt-dictate/recordings/*.wav | head -1)" $S/t1.wav`, then `PTT_NOPASTE=1 PTT_NONOTIFY=1 ptt-dictate --retry $S/t1.wav`. It prints text, exits 0, and `$S/t1.txt` exists.
   - Empty-result retry is intact:
     - `ffmpeg -nostdin -loglevel error -f lavfi -i anullsrc=r=16000:cl=mono -t 40 $S/silence.wav`
     - `PTT_NOPASTE=1 PTT_NONOTIFY=1 ptt-dictate --retry $S/silence.wav` exits 1 with a "No text came back ... Recording kept" message on stderr.
     - `$S/silence.log` lists pieces.
     - No notification appears, and `$S/silence.wav` still exists.
   - `diff "$B/ptt-dictate" ~/.local/bin/ptt-dictate` shows the toggle path changed only by the dispatch and the capture-first fix.
4. **README.** Update as in 2c. Check: `grep -n -e '--status' -e '--start' -e PTT_NONOTIFY -e LocalDictate -e 'idle'` hits; `grep -c "$(printf '\342\200\224')"` (an em dash) is 0.
5. **Package scaffold:** `Package.swift`, `main.swift`, `Config.swift`, `Log.swift`, `Shell.swift`, a stub AppDelegate with a status item showing `mic`. Check: `swift build -c release --arch arm64` succeeds.
6. **ServerManager, ActivityMonitor, StatusMenu** (menu items wired; hotkey code not yet registered). Check: it builds.
7. **Hotkey, DictationController, Paster.** Check: it builds, and `grep -n AXIsProcessTrustedWithOptions Sources -r` shows the single call inside `paste()`'s else branch.
8. **Info.plist, build.sh, README.md, .gitignore.** Check:
   - `plutil -lint Resources/Info.plist`
   - `./build.sh --install`
   - `codesign -dv --verbose=4 /Applications/LocalDictate.app 2>&1 | grep -e Authority=Apple -e TeamIdentifier=25M98A7K39`
   - `codesign -d -r- /Applications/LocalDictate.app` shows `certificate leaf` (not cdhash-only).
   - `plutil -p /Applications/LocalDictate.app/Contents/Info.plist | grep -e LSUIElement -e NSMicrophoneUsageDescription`
9. **Runtime: start, adopt, quit.**
   - Let `BIN=/Applications/LocalDictate.app/Contents/MacOS/LocalDictate`.
   - **a. Start:**
     - `transcribe-ui --stop`
     - `DICTATE_TEST_START_SERVER=1 "$BIN" &`; record the pid.
     - Within 90 s (until-loop on `transcribe-ui --status`) it reaches `ready`.
     - `pgrep -f 'python server.py' | wc -l` is 1.
     - The app log shows server start and ready.
   - **b. Quit stops the server:** `kill -TERM <app pid>`. Within 20 s the app is gone, `pgrep -f 'python server.py'` finds nothing, and the log says "quit: server stopped".
   - **c. Adopt:**
     - `transcribe-ui --no-open`, then `"$BIN" &`.
     - The log says "adopted"; still exactly one server pid.
     - `kill -TERM` the app; the server stops.
   - **d. The menu bar icon itself is not checked here** (no screen access); the user checks it.
10. **Runtime: idle stop.**
    - **Idle:**
      - `DICTATE_IDLE_SECONDS=60 DICTATE_TEST_START_SERVER=1 "$BIN" &`; wait for `ready`.
      - Poll `--status` every 5 s, up to 150 s. The server reaches `stopped` between about 60 and 90 s after the last activity.
      - The app log shows "idle stop"; the app is still running.
    - **Activity resets it:**
      - Start the server again with `transcribe-ui --start`; wait for `ready`.
      - At about 40 s, `curl -s -F audio=@$S/t1.wav -F language=en -F mode=clean 127.0.0.1:8777/transcribe >/dev/null`.
      - The server is still `ready` at about 80 s and stops by about 140 s.
    - Then `kill -TERM` the app.
11. **Git.**
    - In `~/Developer/LocalDictate`: `git init`, `git add -A`, `git status` (no `.build/` or `build/`).
    - `git commit -m "LocalDictate: menu bar wrapper for local transcription" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"`
    - Check: `git log --oneline` has one commit. No remote.
12. **Leave things running:**
    - `transcribe-ui --no-open` (server running, logging to the new log).
    - `open /Applications/LocalDictate.app`.
    - Do not toggle Start at Login.
    - Check: `--status` is `ready`, and `pgrep -x LocalDictate` returns one pid.
13. **Report:** the backup dir, each check's result, and the deviations.

## 10. Only the user can test

1. **Microphone grant:** the first hotkey hold asks to allow LocalDictate; then a held dictation pastes.
2. **Accessibility grant:** the first paste prompts; add LocalDictate in System Settings > Privacy & Security > Accessibility. Then confirm the paste lands in the focused app.
3. **Hotkey:**
   - Hold Ctrl-Space, talk, release: the text pastes.
   - A quick tap latches; a second tap transcribes; Esc while latched cancels and deletes.
   - Holding right after an idle stop transcribes after the model loads.
4. **Menu bar icon states and menu items:** mode switch, Open Page, Open Recordings, Start/Stop Server.
5. **Start at Login:** toggle it on, log out and back in, and confirm the app is running (macOS may show a "login item added" notice).
6. **Remove the Shortcuts keyboard shortcut** on "Dictate (local)" so it doesn't fight the new hotkey.
7. **Idle stop at the real 10 min,** including with the transcription page open and a `/live` session running (it must not stop mid-session).
