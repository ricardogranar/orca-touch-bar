#!/usr/bin/env bash
# Builds "Orca Touch Bar.app" next to this script. Usage: ./build.sh [--install]
# The Orca plugin (plugin/worker.mjs) runs it too, with OTB_PLUGIN=1 and OTB_BUILD_DIR outside the plugin's folder.
set -euo pipefail
cd "$(dirname "$0")"

# Xcode refuses to compile until its license is accepted (it asks again after every Xcode update).
# The Command Line Tools have no such gate, so use them when Xcode is in that state.
if ! xcrun --find swiftc >/dev/null 2>&1 && [[ -d /Library/Developer/CommandLineTools ]]; then
  export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi

BUILD="${OTB_BUILD_DIR:-$PWD/build}"
APP="$BUILD/Orca Touch Bar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
# Without a target swiftc builds for the macOS it runs on and nothing older, whatever Info.plist says below.
swiftc -O -target "$(uname -m)-apple-macos11.0" -o "$APP/Contents/MacOS/OrcaTouchBar" Sources/*.swift \
  -framework AppKit -framework CoreAudio
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Orca Touch Bar</string>
  <key>CFBundleIdentifier</key><string>local.orca-touch-bar</string>
  <key>CFBundleExecutable</key><string>OrcaTouchBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

# Sign with a stable identity when there is one, so macOS keeps the Accessibility permission (dictation and
# search buttons) across rebuilds. An ad-hoc signature changes every build and macOS then asks again.
# Create one with ./make-signing-cert.sh, or set ORCA_TOUCH_BAR_SIGN_ID to another identity.
SIGN_ID="${ORCA_TOUCH_BAR_SIGN_ID:-}"
if [[ -z "$SIGN_ID" ]]; then
  for name in "Orca Touch Bar Local Signing" "Orca Deck Local Signing"; do
    if security find-identity -p codesigning 2>/dev/null | grep -q "$name"; then SIGN_ID="$name"; break; fi
  done
fi
if [[ -n "$SIGN_ID" ]] && codesign --force --sign "$SIGN_ID" "$APP" >/dev/null 2>&1; then
  echo "signed: $SIGN_ID"
else
  codesign --force --sign - "$APP" >/dev/null 2>&1 || true
  echo "signed: ad-hoc (Accessibility must be granted again after each build; see ./make-signing-cert.sh)"
fi
echo "built: $APP"

if [[ "${1:-}" == "--install" ]]; then
  AGENT="gui/$(id -u)/local.orca-touch-bar.agent"
  if pgrep -xq OrcaTouchBar; then
    # Ask it to quit, so it takes its bar down itself (a killed full-width bar leaves the Control Strip black)
    # and launchd leaves it stopped: launchd starts it again after anything but a clean quit.
    osascript -e 'tell application id "local.orca-touch-bar" to quit' >/dev/null 2>&1 || true
    for _ in $(seq 1 30); do pgrep -xq OrcaTouchBar || break; sleep 0.2; done
    if pgrep -xq OrcaTouchBar; then launchctl bootout "$AGENT" 2>/dev/null || true; pkill -x OrcaTouchBar || true; sleep 1; fi
  fi
  # Unload the agent before swapping the app. launchd ties a loaded job to the signature of the build it
  # started; left loaded, it refuses the new build's first start ("Launch Constraint Violation") and only
  # tries again 10 s later.
  launchctl bootout "$AGENT" 2>/dev/null || true
  for _ in $(seq 1 30); do launchctl print "$AGENT" >/dev/null 2>&1 || break; sleep 0.1; done
  # Installed by hand the app is nobody's but the user's: forget a plugin that installed it before.
  [[ -n "${OTB_PLUGIN:-}" ]] || rm -f "$HOME/.config/orca-touch-bar/plugin.json"
  rm -rf "$HOME/Applications/Orca Touch Bar.app"; mkdir -p "$HOME/Applications"
  cp -R "$APP" "$HOME/Applications/"
  echo "installed: $HOME/Applications/Orca Touch Bar.app"
  # The copy opened here only hands the app over to launchd and quits. `env -i` because `open` passes this
  # shell's environment on, and the app must not look like part of whatever ran this script.
  env -i HOME="$HOME" /usr/bin/open "$HOME/Applications/Orca Touch Bar.app"
  for _ in $(seq 1 50); do launchctl print "$AGENT" 2>/dev/null | grep -q "state = running" && break; sleep 0.2; done
  if launchctl print "$AGENT" 2>/dev/null | grep -q "state = running"; then
    echo "started Orca Touch Bar (kept running by launchd)"
  elif pgrep -xq OrcaTouchBar; then
    echo "started Orca Touch Bar (not under launchd: see ~/Library/Logs/OrcaTouchBar.log)"
  else
    echo "Orca Touch Bar did not start: see ~/Library/Logs/OrcaTouchBar.log" >&2; exit 1
  fi
fi
