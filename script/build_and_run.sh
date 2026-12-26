#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/dist/PreviewOn.app"
ART="$ROOT/.build/artwork"
MODE="${1:-run}"
CONFIG="${CONFIGURATION:-release}"
case "$MODE" in
  run|--verify|--debug|--logs|--telemetry|--build-only) ;;
  *) echo "usage: $0 [--verify|--build-only|--debug|--logs|--telemetry]" >&2; exit 2 ;;
esac

# Request a normal quit only for this checkout. Never kill a user's unsaved edits.
if [[ "$MODE" != --build-only ]] && /usr/bin/pgrep -x PreviewOn >/dev/null; then
  /usr/bin/swift script/QuitLocal.swift "$APP"
fi

export MACOSX_DEPLOYMENT_TARGET=14.0
./script/swift_with_kernel.sh build -c "$CONFIG" --product PreviewOn
BIN="$(swift build --disable-automatic-resolution -c "$CONFIG" --show-bin-path)/PreviewOn"
test -x "$BIN"

if [[ ! -e "$ART/PreviewOn.icns" || ! -e "$ART/北境手记.pdf" || script/Artwork.swift -nt "$ART/PreviewOn.icns" ]]; then
  mkdir -p "$ART"
  swift script/Artwork.swift "$ART"
  /usr/bin/iconutil -c icns "$ART/PreviewOn.iconset" -o "$ART/PreviewOn.icns"
fi

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
install -m 755 "$BIN" "$APP/Contents/MacOS/PreviewOn"
cp apps/macos/Resources/Info.plist "$APP/Contents/Info.plist"
cp "$ART/PreviewOn.icns" "$ART/北境手记.pdf" "$APP/Contents/Resources/"
/usr/bin/plutil -lint "$APP/Contents/Info.plist"
/usr/bin/codesign --force --sign - --timestamp=none "$APP"
/usr/bin/codesign --verify --strict "$APP"
echo "Built $APP"

case "$MODE" in
  --build-only) exit 0 ;;
  --debug) exec lldb "$APP/Contents/MacOS/PreviewOn" ;;
  *) /usr/bin/open -n "$APP" ;;
esac
case "$MODE" in
  --verify) sleep 1; /usr/bin/pgrep -x PreviewOn ;;
  --logs) exec /usr/bin/log stream --info --style compact --predicate 'process == "PreviewOn"' ;;
  --telemetry) exec /usr/bin/log stream --info --style compact --predicate 'subsystem == "app.previewon.mac"' ;;
esac
