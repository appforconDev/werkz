# Werkz platform decision

**Decision:** iOS only. Godot owns the complete app runtime: the Blender-authored 3D world, camera-led navigation, and sharp 2D screen-space UI. The decision is based on the camera-first requirements and evidence/limits in [03-camera-world.md](03-camera-world.md).

## Why this path

Camera movement is part of navigation: selecting a door/object moves the camera, opens a function, and restores the previous view when that function closes. Keeping camera picking and transitions inside the same scene/input owner avoids a Flutter↔native renderer protocol for every open/close gesture. Little Town provides useful Godot/Blender/iPhone methodology; its iPhone 12 Pro performance numbers are not Werkz measurements.

## Paths not selected

- **SwiftUI rewrite:** RealityKit is capable, but this would replace the current Flutter client and still require a custom camera director and full behavior/UI migration.
- **Flutter + RealityKit:** viable renderer, but camera hit-testing and focus/restore would cross the Flutter/Swift view boundary and compete with platform-view gestures.
- **Flutter + embedded Godot:** preserves Flutter UI but adds a custom embedding/plugin and two-way camera/navigation lifecycle; SwiftGodotKit is not a ready-made Flutter host integration.
- **Flutter + `flutter_scene`:** keeps camera and widgets in Flutter, but adds a new, rapidly evolving pre-1.0 renderer dependency without Werkz device proof.

No Android target is in scope. No paid API, hosted service, or third-party plugin is approved. Rickard's explicit S1 request authorizes using the Godot engine for this bounded spike; it does not authorize full Flutter retirement or later production phases.

## Migration boundary

The new Godot project belongs in `app-godot/` in this monorepo. The current Flutter project under `app/` must remain buildable and unchanged until the Godot app reaches functional parity and a separate migration gate is approved. The daemon stays local and keeps its existing HTTP/WebSocket protocol. Reuse behavior, protocol schemas, assets, design values and tests as specifications; do not make the Godot project depend on the Little Town checkout.

## Spike order and gates

Each spike is a separate, bounded gate. Do not start the next slice until its prior gate passes on Rickard's **iPhone 12 (4 GB RAM)**. Little Town's iPhone 12 Pro results are only comparative reference data, not Werkz performance measurements.

| Spike | Scope | Gate |
|---|---|---|
| **S1 — Camera navigation** | Primitive room, camera presets, tap-to-focus door/desk form, return transition, pinch/orbit, moving capsule robot, debug performance overlay. | On iPhone 12: mean ≥55 FPS in overview and camera transitions; no transition frame >50 ms; cold start to first frame <2 s; memory <250 MB; 20 door/open/close cycles without camera drift or stuck gestures. Full S1 task and instrumentation are in the active implementation request. |
| **S2 — Swipe card** | Rebuild one requisition overlay with the existing Rule 8 thresholds, timings, polarity and feedback. | Card behavior and haptic/audio sequence match current behavior; a card gesture never moves the camera; camera gestures never commit the card. Rule 8 values remain unchanged. |
| **S3 — Daemon WebSocket/replay** | Connect to unchanged local daemon, `hello`/`welcome`, heartbeat, reconnect/backoff, replay and live decisions. | Pending decision appears exactly once through replay, reconnect and foreground/resume; no stale or ghost card; connection recovers after daemon/network interruption. |
| **S4 — QR + Keychain** | Camera QR pairing, `/pair` exchange, native Keychain bridge, unpair and re-pair. | Camera permission/denial paths are clear; valid QR pairs; session survives cold launch only from Keychain; unpair clears credentials; fresh QR pairs successfully. |

S1 is the current implementation slice. App/daemon parity, production models and wider room conversion remain behind later approval gates.
