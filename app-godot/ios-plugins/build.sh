#!/bin/zsh
set -euo pipefail

ROOT=${0:A:h:h}
PLUGIN_DIR="$ROOT/ios-plugins"
BUILD_DIR="$PLUGIN_DIR/.build"
GODOT_DIR="$BUILD_DIR/godot-4.7.2"
BIN_DIR="$PLUGIN_DIR/bin"
RESOURCE_DIR="$ROOT/ios/plugins/WerkzHaptics"
GODOT_TAG="4.7.2-stable"

command -v git >/dev/null || { echo "git is required to fetch Godot headers" >&2; exit 1; }
command -v scons >/dev/null || { echo "scons is required (python3 -m pip install scons)" >&2; exit 1; }
command -v xcodebuild >/dev/null || { echo "xcodebuild is required" >&2; exit 1; }
mkdir -p "$BUILD_DIR" "$BIN_DIR" "$RESOURCE_DIR"

if [[ ! -d "$GODOT_DIR/.git" ]]; then
	git clone --depth 1 --branch "$GODOT_TAG" https://github.com/godotengine/godot.git "$GODOT_DIR"
else
	ACTUAL_TAG=$(git -C "$GODOT_DIR" describe --tags --exact-match 2>/dev/null || true)
	[[ "$ACTUAL_TAG" == "$GODOT_TAG" ]] || { echo "Expected Godot source tag $GODOT_TAG, got $ACTUAL_TAG" >&2; exit 1; }
fi

GODOT_TAG_ACTUAL=$(git -C "$GODOT_DIR" describe --tags --exact-match)
[[ "$GODOT_TAG_ACTUAL" == "$GODOT_TAG" ]] || { echo "Unexpected Godot source tag: $GODOT_TAG_ACTUAL" >&2; exit 1; }

# Godot's iOS build generates the headers a native plugin must compile against.
# Stop after the generated headers are ready; linking the entire editor is not needed.
required_headers=(
	"$GODOT_DIR/core/version_generated.gen.h"
	"$GODOT_DIR/core/object/gdvirtual.gen.h"
	"$GODOT_DIR/core/extension/gdextension_interface.gen.h"
)
headers_ready=true
for header in "${required_headers[@]}"; do
	[[ -s "$header" ]] || headers_ready=false
done
if [[ "$headers_ready" != true ]]; then
	HEADER_LOG="$BUILD_DIR/header-generation.log"
	pushd "$GODOT_DIR" >/dev/null
	scons platform=ios target=editor -j1 >"$HEADER_LOG" 2>&1 &
	HEADER_PID=$!
	while true; do
		headers_ready=true
		for header in "${required_headers[@]}"; do
			[[ -s "$header" ]] || headers_ready=false
		done
		if [[ "$headers_ready" == true ]]; then
			kill -INT "$HEADER_PID" 2>/dev/null || true
			wait "$HEADER_PID" 2>/dev/null || true
			echo "Generated Godot headers; stopped the unused editor compile."
			popd >/dev/null
			break
		fi
		if ! kill -0 "$HEADER_PID" 2>/dev/null; then
			wait "$HEADER_PID" 2>/dev/null || true
			cat "$HEADER_LOG" >&2
			echo "Godot stopped before all required plugin headers were generated." >&2
			exit 1
		fi
		sleep 0.25
	done
fi

build_library() {
	local target="$1" simulator="$2" suffix="$3"
	(cd "$PLUGIN_DIR" && scons -Q -f SConstruct target="$target" arch=arm64 simulator="$simulator" godot_source="$GODOT_DIR" output_dir="$BIN_DIR")
	local built="$BIN_DIR/libWerkzHaptics-$suffix-$target.a"
	[[ -s "$built" ]] || { echo "Plugin archive missing: $built" >&2; exit 1; }
}

write_xcframework_manifest() {
	local framework_path="$1" device_library="$2" simulator_library="$3"
	cat >"$framework_path/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AvailableLibraries</key>
	<array>
		<dict>
			<key>BinaryPath</key><string>$device_library</string>
			<key>LibraryIdentifier</key><string>ios-arm64</string>
			<key>LibraryPath</key><string>$device_library</string>
			<key>SupportedArchitectures</key><array><string>arm64</string></array>
			<key>SupportedPlatform</key><string>ios</string>
		</dict>
		<dict>
			<key>BinaryPath</key><string>$simulator_library</string>
			<key>LibraryIdentifier</key><string>ios-arm64-simulator</string>
			<key>LibraryPath</key><string>$simulator_library</string>
			<key>SupportedArchitectures</key><array><string>arm64</string></array>
			<key>SupportedPlatform</key><string>ios</string>
			<key>SupportedPlatformVariant</key><string>simulator</string>
		</dict>
	</array>
	<key>CFBundlePackageType</key><string>XFWK</string>
	<key>XCFrameworkFormatVersion</key><string>1.0</string>
</dict>
</plist>
EOF
}

for target in release_debug release; do
	build_library "$target" False device
	build_library "$target" True simulator
	local_out="$BIN_DIR/WerkzHaptics.$([[ "$target" == release_debug ]] && echo debug || echo release).xcframework"
	rm -rf "$local_out"
	xcodebuild -create-xcframework \
		-library "$BIN_DIR/libWerkzHaptics-device-$target.a" \
		-library "$BIN_DIR/libWerkzHaptics-simulator-$target.a" \
		-output "$local_out"
	write_xcframework_manifest "$local_out" "libWerkzHaptics-device-$target.a" "libWerkzHaptics-simulator-$target.a"
done

cp "$PLUGIN_DIR/WerkzHaptics.gdip" "$RESOURCE_DIR/WerkzHaptics.gdip"
rm -rf "$RESOURCE_DIR/WerkzHaptics.debug.xcframework" "$RESOURCE_DIR/WerkzHaptics.release.xcframework"
cp -R "$BIN_DIR/WerkzHaptics.debug.xcframework" "$RESOURCE_DIR/WerkzHaptics.debug.xcframework"
cp -R "$BIN_DIR/WerkzHaptics.release.xcframework" "$RESOURCE_DIR/WerkzHaptics.release.xcframework"
echo "Built and staged WerkzHaptics for Godot $GODOT_TAG_ACTUAL (device + simulator, debug + release)."
