# S1 — On-device result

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
