#!/bin/bash
# Build LocalDictate.app into build/. With --install, also replace /Applications/LocalDictate.app.
set -euo pipefail
cd "$(dirname "$0")"

[ -f ../ios/Core/Package.swift ] || { echo "needs the shared engine at ../ios/Core (build from the repo's mac/ folder)" >&2; exit 1; }

swift build -c release --arch arm64 --disable-keychain
BINDIR="$(swift build -c release --arch arm64 --disable-keychain --show-bin-path)"
BIN="$BINDIR/LocalDictate"
if ls "$BINDIR"/*.bundle >/dev/null 2>&1; then echo "resource bundles not handled: $(ls "$BINDIR"/*.bundle)" >&2; exit 1; fi

APP=build/LocalDictate.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# The identity's name contains an email address, so find its hash instead of hard-coding the name.
# Without one (Xcode > Settings > Accounts makes one for a free Apple account), sign ad hoc: it runs,
# but macOS treats each rebuild as a new app and asks for Microphone and Accessibility again.
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')
if [ -z "$ID" ]; then
  echo "no Apple Development signing identity found; signing ad hoc (permissions reset on each rebuild)" >&2
  ID=-
fi
codesign --force --timestamp=none --sign "$ID" "$APP"
codesign --verify --strict --verbose=2 "$APP"

if [ "${1:-}" = "--install" ]; then
  [ -w /Applications ] || { echo "/Applications is not writable; not using sudo" >&2; exit 1; }
  pkill -x LocalDictate || true
  for _ in $(seq 1 300); do pgrep -x LocalDictate >/dev/null || break; sleep 0.1; done
  if pgrep -x LocalDictate >/dev/null; then echo "LocalDictate did not exit within 30 s" >&2; exit 1; fi
  rm -rf /Applications/LocalDictate.app
  ditto "$APP" /Applications/LocalDictate.app
  echo "installed /Applications/LocalDictate.app"
fi
