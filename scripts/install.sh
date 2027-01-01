#!/bin/sh
# Installs VoiceDive Plus, or updates it. Made for AI agents and for people who like the terminal. The repository is private, so GitHub's own tool has to be signed in:
#   gh api -H "Accept: application/vnd.github.raw" repos/huangsen365/voicedive-plus/contents/scripts/install.sh | sh
# It downloads the latest release, checks its signature, puts it into Applications and opens it.
# It needs no password, changes no system setting and touches nothing but "VoiceDive Plus.app". The original VoiceDive may stay; only one of the two runs at a time.
# VOICEDIVE_ZIP=<file> installs a VoiceDive-Plus.zip that was downloaded before.
set -eu
REPO=huangsen365/voicedive-plus; LEAF=f493cf7b72bd5f115745609c331122c94d6480ab   # the certificate that releases are signed with
fail() { echo "NOT INSTALLED: $*" >&2; exit 1; }
[ "$(uname -s)" = Darwin ] || fail "VoiceDive Plus runs on a Mac only."
[ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ] || fail "VoiceDive Plus needs a Mac with Apple silicon."
V=$(sw_vers -productVersion); [ "${V%%.*}" -ge 26 ] || fail "VoiceDive Plus needs macOS 26 or later; this Mac has $V."

# curl does not know the proxy chosen in System Settings, so it is told. A download that stands still is given up instead of waited for.
if [ -z "${https_proxy:-}${HTTPS_PROXY:-}${all_proxy:-}${ALL_PROXY:-}" ]; then
  P=$(scutil --proxy | awk '$1 == "HTTPSEnable" {on = $3} $1 == "HTTPSProxy" {h = $3} $1 == "HTTPSPort" {p = $3} END {if (on == 1 && h) print "http://" h ":" (p ? p : 443)}')
  [ -z "$P" ] || export https_proxy="$P"
fi
get() { curl -fsSL --connect-timeout 8 --speed-limit 1000 --speed-time 15 "$@" 2>/dev/null; }
# Some networks do not let github.com through, but do let through the address behind it.
fetch() {
  get "$@" -o "$Z" "https://github.com/$REPO/releases/latest/download/VoiceDive-Plus.zip" && return
  U=$(get "$@" "https://api.github.com/repos/$REPO/releases/latest" | sed -n 's/^ *"url": "\(https:[^"]*\/assets\/[0-9]*\)".*/\1/p' | head -1)
  [ -n "$U" ] && get "$@" -H "Accept: application/octet-stream" -o "$Z" "$U"
}

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; Z=$T/VoiceDive-Plus.zip
if [ -n "${VOICEDIVE_ZIP:-}" ]; then cp "$VOICEDIVE_ZIP" "$Z" || fail "$VOICEDIVE_ZIP could not be read."   # a file that is already here
elif command -v gh >/dev/null 2>&1 && gh release download -R "$REPO" -p VoiceDive-Plus.zip -O "$Z" --clobber 2>/dev/null; then :
elif fetch || fetch --noproxy '*'; then :   # works only if the repository is public one day
else fail "the download from github.com/$REPO did not work. The repository is private: run 'gh auth login' with an account that was invited to it, or download VoiceDive-Plus.zip in the browser and run this again with VOICEDIVE_ZIP=<that file>."; fi

ditto -x -k "$Z" "$T/new" 2>/dev/null || fail "the download is damaged. Run this again."
NEW="$T/new/VoiceDive Plus.app"
codesign --verify --strict --deep -R="identifier \"local.voicedive.plus\" and certificate leaf = H\"$LEAF\"" "$NEW" 2>/dev/null || fail "this copy does not carry the signature of VoiceDive Plus. Do not use it."

DIR=${VOICEDIVE_DIR:-/Applications}; [ -w "$DIR" ] || { DIR=$HOME/Applications; mkdir -p "$DIR"; }
APP="$DIR/VoiceDive Plus.app"; print() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }; had=no
number() { /usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" -c "Print CFBundleVersion" "$1/Contents/Info.plist" | paste -sd " " - | sed "s/ / (build /; s/$/)/"; }
if [ -d "$APP" ]; then
  had=yes
  if [ "$(print "$APP")" = "$(print "$NEW")" ]; then echo "UP TO DATE: VoiceDive Plus $(number "$APP") is already in $DIR."; exit 0; fi
  pkill -f "^$APP/Contents/MacOS/VoiceDive" 2>/dev/null && sleep 1 || true
  mv "$APP" "$T/old.app"
fi
ditto "$NEW" "$APP" || { rm -rf "$APP"; [ $had = no ] || mv "$T/old.app" "$APP"; fail "$DIR could not be written to."; }

echo "INSTALLED: VoiceDive Plus $(number "$APP") in $DIR."
if xattr -p com.apple.quarantine "$APP" >/dev/null 2>&1; then
  echo "macOS marked it as a download, and Apple has not notarised it yet. If it refuses to open: System Settings > Privacy & Security > Open Anyway."
fi
[ -z "${VOICEDIVE_NO_OPEN:-}" ] || exit 0
if [ $had = yes ]; then open -g "$APP" --args --quiet; echo "The new version is running. Settings and memory are as before."; exit 0; fi
open "$APP"
cat <<'N'
Its setup window is open. The rest has to be done by the person at this Mac, not by an agent:
  1. Allow the microphone, screen recording and accessibility when the window asks for them.
  2. Connect a model: paste a DeepSeek key, or sign in to OpenRouter in the browser.
  3. Hold Q, tap Space, and talk.
N
