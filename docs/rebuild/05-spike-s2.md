# S2 — Requisition swipe card

## Flutter reference values

Verified in `app/lib/src/ui/widgets/requisition_overlay.dart` on 2026-12-13:

| Behavior | Flutter value / curve |
|---|---|
| Enter | 240 ms, linear slide from below the viewport |
| Spring-back | 340 ms, `Curves.elasticOut` (default period 0.4) |
| Fly-off | 260 ms, `Curves.easeIn` = cubic (0.42, 0, 1, 1) |
| Stamp | 1150 ms; slam 0–26%, hold 26–78%, fade 78–100% |
| Reduced-effects stamp | 420 ms, no card fly-off |
| Fly-off to stamp start | 200 ms |
| Commit distance | 0.26 × measured card width |
| Flick | horizontal velocity greater than 900 logical px/s |
| Preview | starts after 44 logical px |
| Rotation | `drag.dx / card.width × 0.30` radians |
| Stamp overshoot | `Curves.easeOutBack` = cubic (0.175, 0.885, 0.32, 1.275) |

Flutter triggers `selectionClick` on drag updates beyond the commit distance. On commit it triggers `heavyImpact` and starts `stamp.wav` immediately. The reduced-effects path also uses the immediate haptic and sound.

## Logical coordinate mapping

Godot's project viewport is 390×844, matching the iPhone 12's Flutter logical layout. Pointer coordinates and card width are used directly in viewport logical pixels; they are not multiplied by the display scale. At the iPhone 12's 3× scale:

- 44 logical px = 132 physical px.
- 900 logical px/s = 2700 physical px/s.
- The Godot card width is 366 logical px (390 minus 12 px side margins), so its 0.26 commit distance is 95.16 logical px.

The Godot card uses the same elastic-out equation and cubic Bezier curves as Flutter's named curves above. It preserves the same thresholds and durations. Its fixture card is built from UI controls in the same steel/manila palette with system monospace fonts; the diff text is a fixed synthetic example.

## Spike implementation

- `app-godot/content/requisition_fixture.json` supplies the fixed card data. The debug-only **SEND NEXT TEST CARD** button issues another card after a decision.
- `app-godot/assets/sfx/stamp.wav` is a byte-for-byte copy of `app/assets/sfx/stamp.wav`.
- The card is a screen-space CanvasLayer above the 3D world. Robot/world processing continues while it is visible. Main-scene camera tap and gesture handling is gated until the stamp sequence completes.
- `card` FPS is added to the existing debug overlay. In debug builds the card is positioned below that overlay to keep the live FPS and p95 readable.
- Flutter bundle ID: `app.werkz.werkzApp`. Godot bundle ID: `com.winberghmedia.werkzcameraspike`. They differ, so both apps can be installed together.
- Review capture: [05-spike-s2-card.png](05-spike-s2-card.png), generated at 390×844 and visually inspected. It is a Godot-rendered review image, not a Flutter golden or an iPhone performance measurement.

### Haptics limitation

Godot's built-in `Input.vibrate_handheld()` is documented for iOS and accepts a duration and amplitude (iOS 13+ for duration). This spike maps the Flutter selection trigger to a short, low-amplitude vibration and the commit trigger to a longer, full-amplitude vibration at the same event points. It does not call UIKit's selection/impact feedback generators, so exact tactile equivalence remains an on-device comparison gate. Source: [Godot 4.7 Input documentation](https://docs.godotengine.org/en/4.7/classes/class_input.html), checked 2026-12-13.

## Verification status

- Flutter source values and curves checked against the implementation, not inferred.
- Fixture JSON validates; the copied WAV matches byte-for-byte.
- Godot 4.7.2 editor import and headless scene launch complete without script parse/runtime errors. Godot emits a macOS CA certificate warning in this sandbox; it does not prevent the project from launching.
- The 390×844 rendered card was reviewed for clipping and hierarchy. It fits; the debug FPS/p95 panel remains visible.
- iPhone 12 frame rate during card display/fly-off/stamp, actual haptic feel, and rapid repeated swipes have not been measured in this session. These remain physical-device gates; the desktop render's 60 FPS is not evidence for the iPhone threshold.
