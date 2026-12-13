#!/bin/zsh
# Export, sign, install and launch the Godot S4 spike on an iPhone 12.
# Usage: ./tool/device-install.sh [-d <device-udid>]
# Godot must be 4.7.2 with matching iOS export templates already installed.
set -euo pipefail

ROOT=${0:A:h:h}
REPO=${ROOT:h}
GODOT_BIN=${GODOT_BIN:-/Applications/Godot.app/Contents/MacOS/Godot}
TEAM=8SW7D2SD2F
BUNDLE=com.winberghmedia.werkzcameraspike
OUT="$ROOT/build/ios"
DERIVED="$ROOT/build/derived-data"

DEVICE=""
if [[ $# -gt 0 ]]; then
	if [[ "$1" != "-d" || $# -lt 2 ]]; then
		echo "Usage: $0 [-d <device-udid>]" >&2
		exit 2
	fi
	DEVICE="$2"
fi

[[ -x "$GODOT_BIN" ]] || { echo "Godot executable missing: $GODOT_BIN" >&2; exit 1; }
VERSION=$("$GODOT_BIN" --version)
[[ "$VERSION" == 4.7.2.stable.* ]] || {
	echo "Expected Godot 4.7.2 stable; got: $VERSION" >&2
	exit 1
}
command -v xcodebuild >/dev/null || { echo "xcodebuild missing; install/select Xcode first" >&2; exit 1; }

SHA=$(git -C "$REPO" rev-parse --short HEAD)
if [[ -n $(git -C "$REPO" status --porcelain -- app-godot) ]]; then
	SHA="${SHA}+dirty"
fi
BUILD_NO=$(git -C "$REPO" rev-list --count HEAD)
STAMP="B${BUILD_NO} · ${SHA}"
printf '{"stamp":"%s","sha":"%s","build":%s}\n' "$STAMP" "$SHA" "$BUILD_NO" > "$ROOT/build_stamp.json"
echo "Werkz Godot S4 — $STAMP"

"$ROOT/ios-plugins/build.sh"

mkdir -p "$ROOT/build"
touch "$ROOT/build/.gdignore"
mkdir -p "$OUT" "$DERIVED"
"$GODOT_BIN" --headless --path "$ROOT" --export-debug "iOS" "$OUT/WerkzCameraSpike.ipa"

# Godot's iOS template emits blank microphone and photo-library usage keys even
# when those features are unused. Remove them from the generated app plist.
EXPORTED_PLIST="$OUT/WerkzCameraSpike/WerkzCameraSpike-Info.plist"
for key in NSMicrophoneUsageDescription NSPhotoLibraryUsageDescription; do
	/usr/libexec/PlistBuddy -c "Delete :$key" "$EXPORTED_PLIST" >/dev/null 2>&1 || true
done

xcodebuild \
	-project "$OUT/WerkzCameraSpike.xcodeproj" \
	-scheme "WerkzCameraSpike" \
	-configuration Debug \
	-destination 'generic/platform=iOS' \
	-allowProvisioningUpdates \
	-allowProvisioningDeviceRegistration \
	DEVELOPMENT_TEAM="$TEAM" \
	CODE_SIGN_STYLE=Automatic \
	-derivedDataPath "$DERIVED" \
	build

APP="$DERIVED/Build/Products/Debug-iphoneos/WerkzCameraSpike.app"
[[ -d "$APP" ]] || { echo "Built app not found: $APP" >&2; exit 1; }
codesign -dv "$APP" 2>&1 | grep -E 'TeamIdentifier|Authority=Apple Development' || true

if [[ -z "$DEVICE" ]]; then
	DEVICE_LIST=$(xcrun devicectl list devices 2>&1) || {
		echo "Could not query paired iPhones through CoreDevice:" >&2
		echo "$DEVICE_LIST" >&2
		exit 1
	}
	DEVICE=$(print -r -- "$DEVICE_LIST" | awk '/iPhone 12/ && (/connected/ || /available \(paired\)/) {for (i=1; i<=NF; i++) if ($i ~ /^[0-9A-Fa-f-]{36}$/) {print $i; exit}}')
fi
[[ -n "$DEVICE" ]] || { echo "No iPhone 12 found. Connect it or pass -d <device-udid>." >&2; exit 1; }

xcrun devicectl device install app --device "$DEVICE" "$APP"
xcrun devicectl device process launch --device "$DEVICE" --terminate-existing "$BUNDLE"
echo "Installed $BUNDLE on $DEVICE with stamp: $STAMP"
echo "Record cold-start time and Instruments physical footprint separately; the overlay reports FPS, frame-time p95, and Godot static memory."
