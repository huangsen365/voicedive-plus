#!/bin/sh
# Builds "VoiceDive Plus.app" into build/, without Xcode; Apple's Command Line Tools are enough. With --zip also build/VoiceDive-Plus.zip, the file of a release.
# The icon in packaging/compiled is packaging/AppIcon.icon as it comes out of Xcode, which is needed to make it. The signature comes from a self-made certificate in a keychain of its own,
# so macOS keeps the permissions from one build to the next.
set -eu
cd "$(dirname "$0")/.."
if [ -z "${SDKROOT:-}" ] && ! xcode-select -p 2>/dev/null | grep -q '\.app/'; then   # SDK 27 needs a SwiftUI plug-in that only comes with Xcode
  SDKROOT=$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.*.sdk 2>/dev/null | sort -V | tail -1)
  [ -n "$SDKROOT" ] || { echo "No macOS 26 SDK found. Install the Command Line Tools: xcode-select --install"; exit 1; }
  export SDKROOT
fi
NAME="VoiceDive Plus"; ID=local.voicedive.plus; SIGN=$HOME/Developer/voicedive-signing
[ -n "${SKIP_BUILD:-}" ] || swift build -c release --product VoiceDive
APP="build/$NAME.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/VoiceDive "$APP/Contents/MacOS/VoiceDive"; strip -S -x "$APP/Contents/MacOS/VoiceDive" 2>/dev/null
cp LICENSE packaging/compiled/Assets.car packaging/compiled/AppIcon.icns "$APP/Contents/Resources/"
sed -n '/^<?xml/,/^<\/dict><\/plist>/p' scripts/bundle.sh > "$APP/Contents/Info.plist"   # the one of the original, changed below
set_() { /usr/libexec/PlistBuddy -c "Set :$1 $2" "$APP/Contents/Info.plist"; }
set_ CFBundleIdentifier $ID; set_ CFBundleName "$NAME"; set_ CFBundleVersion "$(date +%Y%m%d%H%M)"
set_ NSMicrophoneUsageDescription "To hear you while a session is on. Speech is recognised on this Mac and recordings never leave it; the recognised text goes to the models of DeepSeek or OpenRouter."
for l in en zh-Hans; do mkdir -p "$APP/Contents/Resources/$l.lproj"; echo "\"CFBundleDisplayName\" = \"$NAME\";" > "$APP/Contents/Resources/$l.lproj/InfoPlist.strings"; done
cat >> "$APP/Contents/Resources/zh-Hans.lproj/InfoPlist.strings" <<'P'
"NSMicrophoneUsageDescription" = "会话开启时听你说话，识别在本机完成，录音不上传；识别出的文字会发给 DeepSeek 或 OpenRouter 的模型。";
"NSSpeechRecognitionUsageDescription" = "在本机把你说的话转成文字。";
"NSAppleEventsUsageDescription" = "用来调节系统音量。";
P
plutil -lint -s "$APP"/Contents/Info.plist "$APP"/Contents/Resources/*.lproj/InfoPlist.strings

KC="$SIGN/build.keychain-db"
if [ ! -f "$KC" ]; then
  mkdir -p "$SIGN"; chmod 700 "$SIGN"; umask 077; openssl rand -hex 24 > "$SIGN/password"; P=$(cat "$SIGN/password")
  T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
  printf '[req]\ndistinguished_name=d\nx509_extensions=e\nprompt=no\n[d]\nCN=VoiceDive Plus Local\n[e]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > "$T/c"
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$T/c" -keyout "$T/k" -out "$T/crt" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$T/k" -in "$T/crt" -out "$T/p12" -passout "pass:$P" 2>/dev/null
  security create-keychain -p "$P" "$KC"; security set-keychain-settings "$KC"; security unlock-keychain -p "$P" "$KC"
  security import "$T/p12" -f pkcs12 -k "$KC" -P "$P" -T /usr/bin/codesign >/dev/null || { security delete-keychain "$KC"; exit 1; }
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$P" "$KC" >/dev/null 2>&1
fi
security unlock-keychain -p "$(cat "$SIGN/password")" "$KC"
HASH=$(security find-certificate -c "VoiceDive Plus Local" -Z "$KC" | awk '/SHA-1/ {print $3; exit}')
codesign --force --options runtime --entitlements packaging/VoiceDive.entitlements --keychain "$KC" --sign "$HASH" "$APP"
codesign --verify --strict "$APP"; codesign -d -r- "$APP" 2>&1 | grep designated
echo "built $APP"
if [ "${1:-}" = --zip ]; then rm -f build/VoiceDive-Plus.zip; ditto -c -k --norsrc --keepParent "$APP" build/VoiceDive-Plus.zip; echo "built build/VoiceDive-Plus.zip"; fi
