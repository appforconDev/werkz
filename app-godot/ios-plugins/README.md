# WerkzHaptics iOS plugin

This is a local, first-party Godot iOS plugin for UIKit haptics, QR camera scanning, and Keychain pairing storage. It has no dependency on another repository. The native singleton is `WerkzHaptics`; `scripts/haptics.gd` exposes haptics as the `Haptics` autoload and becomes a loud, silent no-op when the native singleton is unavailable (editor/headless included).

## Runtime API

```gdscript
Haptics.prepare_selection()
Haptics.prepare_impact("heavy")
Haptics.selection()
Haptics.impact("heavy")
Haptics.notify("success")

var native = Engine.get_singleton("WerkzHaptics")
native.scan_qr() # signals qr_scanned(raw_value), scan_cancelled(), camera_denied()
native.keychain_save(host, port, session_token, last_event_id)
var pairing = native.keychain_load()
native.keychain_delete()
```

Impacts accept `light`, `medium`, or `heavy`; notifications accept `success`, `warning`, or `error`. Haptic generators are initialized once and prepared at the beginning of each card drag. S2 calls `selection()` on every drag update beyond the existing Flutter threshold and `impact("heavy")` when the swipe commits. A decoded QR emits its original string once and calls `notify("success")`. Keychain uses `kSecClassGenericPassword` and `kSecAttrAccessibleAfterFirstUnlock`. Godot's `Input.vibrate_handheld` is not used.

## Build and install

Prerequisites: macOS with Xcode command line tools, Git, Python 3, SCons (`python3 -m pip install scons`), Godot 4.7.2 stable export templates, signing configured for the phone, and network access to clone the official Godot source tag.

From the repository root:

```sh
./app-godot/ios-plugins/build.sh
./app-godot/tool/device-install.sh
```

The build script checks out `4.7.2-stable` under the ignored `ios-plugins/.build/` directory, runs `scons platform=ios target=editor` to generate matching Godot headers, then compiles device and simulator static archives for both `release_debug` (Godot debug export) and `release`. It assembles the two XCFrameworks and stages them with `WerkzHaptics.gdip` in `res://ios/plugins/WerkzHaptics/`. The manifest links UIKit, AVFoundation, and Security. `device-install.sh` calls this build before export so a missing or failed native build stops the install.

To reproduce from a clean checkout, remove `app-godot/ios-plugins/.build/` and `app-godot/ios-plugins/bin/`, then run the commands above. The staged XCFrameworks are committed because Godot needs them during export; generated source, intermediates, and archives stay ignored.

## Plugin format and references (checked 2026-12-13)

Godot's [4.7 iOS plugin documentation](https://docs.godotengine.org/en/4.7/tutorials/platform/ios/ios_plugin.html) specifies a `.gdip` manifest and a `.a` or `.xcframework` library under `res://ios/plugins`, enabled in the iOS export preset and obtained at runtime with `Engine.get_singleton`. The same page labels its 4.7 content work in progress/outdated, so the build follows the current [official Godot iOS plugins integration instructions](https://github.com/godot-sdk-integrations/godot-ios-plugins), which direct Godot 4 users to check out the matching engine tag, generate iOS headers with SCons, and build device plus simulator XCFrameworks. Its [GameCenter manifest example](https://github.com/godot-sdk-integrations/godot-ios-plugins/blob/master/plugins/gamecenter/gamecenter.gdip) confirms the manifest registration fields and system-framework declaration used here.
