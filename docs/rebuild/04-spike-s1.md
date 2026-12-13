# S1 — On-device results

## S1b — Follow camera and room travel

**Device:** Rickard's iPhone 12 (4 GB RAM), as reported by Rickard.
**Build:** B112 · `3448580`.
**Result:** Accepted on device. 10/10 switches between follow and overview completed without error.
**Reported overlay:** transition max 24.8 ms, FPS 59.8, frame-time p95 16.7 ms.

## S1c — Bounded overview and wall fading

**Device:** Rickard's iPhone 12 (4 GB RAM), as reported by Rickard.
**Build:** B113 · `1cca594`.
**Result:** Accepted on device. No camera jumps or visible blinking were observed.
**Reported overlay:** transition max 16.7 ms; FPS 58–60, with one dip to 53.5 FPS and p95 25.8 ms at maximum zoom-out.

The overview limits and wall-fade values in `app-godot/content/camera_presets.json` are the device-approved defaults from B113. They are locked under Rule 8; changing them requires an explicitly flagged deviation and approval.

### Follow-up observations

- The FPS dip to 53.5 occurred at maximum zoom-out. Recheck that framing/performance tradeoff while tuning the building view.
- In portrait, the current overview uses only about one third of the screen height for the wide building. Evaluate a vertically stacked floor layout later.
- Interior walls should also fade out in follow mode.

## S1 — Initial camera navigation

**Device:** Rickard's iPhone 12 (4 GB RAM), as reported by Rickard.  
**Result:** S1 accepted on device. Rickard reports that tapping the door or desk produced a smooth camera transition and opened the form.  
**Evidence:** The overlay values below are transcribed from the screenshot supplied with the S1b request. The screenshot does not show the build stamp, so its exact build SHA cannot be established from the image.

| Metric | Screenshot value |
|---|---:|
| FPS, rolling 5-second average | 59.8 |
| Frame-time p95 | 16.7 ms |
| Godot static memory | 37.8 MiB |
| Overview average | 59.7 FPS |
| Transition average | 59.9 FPS |
| Maximum frame observed during camera transition | 24.8 ms |
| Engine first frame | 12 ms |

The displayed frame-rate and transition metrics meet S1's reported 55 FPS and 50 ms transition-frame limits. The 37.8 MiB value is Godot's static-memory counter, not iOS process physical footprint. The 12 ms value is engine first-frame timing, not cold launch-to-first-frame timing. No cold-start sample or Instruments physical-memory measurement is included in the supplied evidence.

The request that preceded this report called for five door/open/close cycles. Rickard's acceptance message confirms door/desk navigation but does not state a cycle count, so this report does not claim that five cycles were completed.
