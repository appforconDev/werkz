# Werkz rebuild inventory

## Verifiering av källa

Inspektionen gjordes i **`/Users/rickardwinbergh/WORK/own/werkz`**, repo root med `origin` = `https://github.com/appforconDev/werkz.git`. Den enda lokala/remote-branchen är `main`; `origin/main` pekar på `bedf74c`, lokal `main` och HEAD på `2ce2240e1ab70ec97ef83352b102aeafbbd44664` (`docs(rebuild): add phase zero inventory and options`). Checkouten ligger tre commits före `origin/main`; de två andra lokala commitsen är Standing Order-app/daemon i detta monorepo. Ingen separat Werkz-checkout eller remote hittades för `backend` eller `daemon`; båda katalogerna finns i samma repo. Därför bedömer jag att rapporten lästes från Werkz-monorepot som dess historik och filstruktur identifierar.

### Supabase-sökning

Sökning i arbetskopians filer (exklusive denna rapportmapp) och i alla refs som `git log --all` når gav dessa exakta träffar:

| Fil | Träfftext / innebörd |
|---|---|
| `CLAUDE.md:20` | `backend/` — Cloudflare Workers + Supabase; Dashboard-SQL-kopior i `backend/sql/`; RLS från första tabellen. |
| `README.md:16` | backend target beskrivs som Cloudflare Workers + Supabase. |
| `backend/README.md:1,7` | backend-rubrik och migrationspolicy nämner Supabase. |
| `backend/sql/README.md:3` | instruktion om att spara kopior av Dashboard-applied migrations. |
| `docs/AKTUELLT.md:10` | planerad stack nämner CF Workers + Supabase. |
| `docs/AKTUELLT.md:105` | äldre landing FAQ-text säger att Supabase-koppling inte krävs. |
| `docs/MASTERPLAN.md:19,59` | framtida relay/auth-backend planeras med Supabase. |
| `docs/gamedesign.md:141` | Supabase nämns i en infra/LTV-anteckning. |
| `docs/event-model.md:171` | `supabase db reset` listas som ett destruktivt kommando att klassificera. |
| `daemon/src/classifier/destructive.test.ts:33` | testfall för `supabase db reset`. |
| `daemon/src/classifier/destructive-list.json:105` | regex för att känna igen samma destruktiva CLI-kommando. |
| `landing/src/pages/index.astro:22` | FAQ-fråga om GitHub/Supabase/cloud-account-koppling. |

`backend/sql/` finns men innehåller bara `README.md`; `git log --all -- backend/sql` visar endast att den README:n skapades i `fa57941`. Ingen SQL-migration, Supabase-klient, konfiguration, auth/realtime-kod eller Supabase-serverintegration finns i någon branch/commit som `git log --all` når. Historiska Supabase-träffar finns i `fa57941` (monorepo-scaffold) och `677051e` (event-model/destructive classification); historiken bekräftar dokumentation/klassificering, inte backend-implementation. Sökningen bekräftar alltså att husreglerna och produktplanen nämner Supabase, men den faktiska implementeringen är inte i denna checkout.

### Build-stämpel och telefonmatchning

`app/lib/src/build_info.dart` läser `WERKZ_GIT_SHA` och `WERKZ_BUILD_NO`; `app/lib/src/ui/settings_screen.dart` visar `App build` → `werkzBuildStamp` (`B<build-no> · <git-sha>`). `app/tool/device-run.sh` och `device-install.sh` sätter SHA till `git rev-parse --short HEAD`, lägger till `+dirty` när appträdet är dirty, och sätter build-numret till `git rev-list --count HEAD`.

Vid källkontrollen var appkällan ren och HEAD `2ce2240`, commiträknare `103`. En build från just den revisionen ska alltså visa **`B103 · 2ce2240`**. Jag har ingen läsning från den fysiska telefonens Settings-vy, så jag kan inte hävda att installerad app matchar denna checkout. Verifieringskriteriet är att telefonens Settings-stämpel motsvarar SHA/buildnummer som injicerades när just den appen installerades; en äldre stämpel betyder att den installerade appen byggdes från en annan revision.

**Purpose:** read-only baseline for a visual-layer rebuild. Inspected 2026-12-12. The current app is Flutter, not SwiftUI. This report separates implemented code from roadmap and stale comments.

## 1. Architecture

### Targets and modules

| Area | Target / language | Framework and responsibility | Main dependencies |
|---|---|---|---|
| `app/` | iOS mobile app; Dart | Flutter Material UI, Riverpod state, Flame world/sprite components. Portrait-first; current iOS runner is a Flutter host. | Flutter; `flame`; `flutter_riverpod`; `mobile_scanner`; `flutter_secure_storage`; `web_socket_channel`; `http`; `audioplayers`; tests use `flutter_test`, `fake_async`, `flutter_lints`. See `app/pubspec.yaml`. |
| `daemon/` | Node.js 22.18+ / TypeScript ESM | Local daemon and Claude Code adapter; pairing, decision routing, event bus/replay, jobs, consultation, standing orders, narration, LAN HTTP/WS and mDNS. Runs locally and is not dependent on the cloud backend. | `ws`, `qrcode-terminal`; optional `bonjour-service`; TypeScript and Node types for development. See `daemon/package.json`. |
| `backend/` | Planned Cloudflare Workers and Supabase; no deployed implementation in this checkout | README describes future relay, auth, push, share cards, Stripe webhooks. Workers folder contains a README only; `backend/sql/` contains only its README. | No Supabase SDK, schema migration, worker implementation, or app/daemon call to Supabase found. Backend is roadmap, not a current app dependency. |
| `landing/` | JavaScript/TypeScript modules | Astro static-first landing site; Tailwind CSS 4. | `astro`, `tailwindcss`, `@tailwindcss/vite`. |
| `assets-pipeline/` | JavaScript ESM and Python | Fal/gpt-image-2 generation and candidate curation; spritesheet/master cutting, part generation, rig manifest, previews and diagnostics. | Runtime services/scripts described by pipeline; `FAL_KEY` is local `.env` only. |
| `npm-placeholder/` | JavaScript ESM | Published-name placeholder; explicitly distinct from the real daemon. | No runtime dependency shown. |

App source is about 7,841 Dart lines under `app/lib` at inspection; that count is a rough scale indicator, not a reuse metric. There are also test/golden files and generated Flutter/iOS scaffolding.

### Phone ↔ daemon protocol

- Pairing QR carries host, port and a one-time pairing token. `POST {httpBase}/pair` exchanges it for a session token; the app stores session token, host, port and pairing token via `flutter_secure_storage` (iOS Keychain-backed plugin storage).
- Phone calls are HTTP JSON over the local network. Pairing is `POST /pair`; observed phone endpoints include `GET /pending`, `/status`, `/preflight`, `/standing-order/list`; `GET /release?id=…&decision=…`; and `POST /unpair`, `/work-order`, `/filing/approve`, `/consult/start`, `/consult/message`, `/consult/end`, `/standing-order/issue`, `/standing-order/revoke`. Phone routes use `Authorization: Bearer <sessionToken>` except the `/ws` token, which is currently passed as a query parameter. `/health` is open. The CC hook calls `/pretooluse` and `/activity` on localhost; those are daemon-facing hook routes, not phone APIs.
- Live updates use a JSON WebSocket at `/ws` with a session token in the URL. Client sends `hello` with `protocolVersion: 1` and optional `lastEventId`, then `ping`, `release`, or `subscribe`; server sends `welcome`, replay/live `event`, `released`, `pong`, or `error`. Welcome includes pending decisions, permission mode/autopilot, optional preflight and standing orders. The phone distinguishes historical replay from live prompts.
- Heartbeats run every 20 seconds from the app; after two missed pongs (about 40 seconds) the app treats the connection as silently dropped. Reconnect uses exponential backoff from 1 to 30 seconds with ±30% jitter. Foregrounding or network change requests an immediate reconnect. Daemon heartbeat is 30 seconds. When the OS suspends the app or the LAN/daemon is unreachable, the app cannot promise a live socket; it reconnects on resume. This is not a background push channel.
- QR pairing token is one-use and exchanged for a longer session token. Phone HTTP bearer requests and WS query tokens are verified by the daemon `PairingManager`. LAN transport is plain HTTP/WS in the current implementation; inspect deployment/device network assumptions before exposing it beyond a trusted local network.

### Supabase

No live Supabase use is present: no client dependency, URL/key configuration, tables, auth flow, realtime subscription, SQL migration or worker source. `backend/README.md` calls Supabase part of planned P3 and states that the daemon must work offline without it. Open questions for a later phase: the eventual table/schema/RLS design, whether auth is user/workshop/device scoped, which events are relayed, and whether Supabase Realtime is even selected for delivery. Do not design a migration from this inventory.

## 2. Screens and flows

### App routes / overlays

| View | What it shows and reads | Interactions / classification |
|---|---|---|
| Root / first launch | Pairing state from secure storage; chooses onboarding, first-run tour or home. | Resolves app entry state. Ordinary app UI. |
| `OnboardScreen` | Product explanation, `npx werkz`, setup steps and always-on/local-machine explanation. Reads build stamp. | Copies command to clipboard; opens pairing. Ordinary explanatory UI. |
| `PairingScreen` | Camera QR scanner or manual payload entry; pairing status/rejection reason. Reads QR/manual payload and daemon response. | Camera scan, manual paste, pair, scan again, toggle camera/manual. Ordinary setup form; camera permission/local network usage. |
| `FirstRunScreen` | Numbered tutorial cards, crew-register illustration and practice requisition card. | Swipe practice decision, continue/skip/reopen path. Ordinary onboarding and form interaction. |
| `HomeScreen` | Main vertically stacked workshop levels (Advisor, Workshop, Archive), worker population/activity, decision queue, work-order status, unread reports, standing-order board, connection/preflight state and event log. Reads Riverpod workshop/feed/pending/work-order/report/standing-order/preflight and worker/transit providers seeded by WebSocket welcome and events. | Scroll rooms/log; scan/pair; CONSULT; issue work order; issue/revoke standing order; open settings; tap report; swipe requisition/completion; open preflight/log. **Robot/floor visualization plus ordinary app UI/HUD.** |
| `AdvisorConsultScreen` | Advisor room header and correspondence transcript, waiting/drafting state, latest plan. Reads persisted consultation response from daemon; transcript state in consultation provider. | Send memo, start/reopen/end conversation; dispatch latest plan into Form 17-B. Mostly ordinary chat/form UI within a robot-room art context. |
| `SettingsScreen` | Connection, daemon/permission mode, pairing/build info and first-run controls. Reads workshop state and pairing/build providers. | Reopen tour, unpair, long-press title to reveal debug tuning panel on home. Ordinary settings UI. |
| `WorkOrderSheet` (Form 17-B) | Directive form, prefilled from Advisor plan when applicable. | Edit directive and dispatch/cancel. Ordinary form. |
| `StandingOrderSheet` (Form 12-A) | Category, duration and mandatory approval cap. Destructive class is excluded. | Issue/cancel. Ordinary form. |
| `RequisitionOverlay` | Pending decision document with decision class/tool/diff core and stamp treatment. | Swipe right to approve, left to deny; animations/haptic/audio as implemented. Ordinary decision UI over the workshop; not a robot animation. |
| `CompletionFilingCard` (Form 22-C) | Files/stat and optional summary when a completed job leaves uncommitted changes. | Right swipe requests commit+push; left holds/logs. Ordinary action card over the workshop. |
| `WorkReportSheet` / unread report card | Job final report and summary/status. Data from job completion/report events; report content is daemon-provided. | Open/collect/read/dismiss report. Ordinary document/notifier UI. |
| Preflight sheet/banner | Dispatch readiness and daemon preflight checks. | Inspect/close and repair environment outside the app. Ordinary diagnostics UI. |
| Log drawer / event list | Event/narration feed; replay is history and must not re-trigger live overlays. | Open/close, inspect activity. Ordinary list UI. |

Room backgrounds are currently flat 2D artwork. The live robot layer is Flame component rendering of cut-up 2D worker parts, overlaid on those rooms. Do not confuse the persistent room art with a 3D floor renderer.

### Flows

1. Install/open → onboarding → scan or paste one-time QR → daemon returns session token → tutorial → workshop screen.
2. Claude Code hook event → daemon event/decision routing → WebSocket event → log/state/worker animation; a pending decision shows a swipe document → phone sends release → daemon releases hook.
3. Operator writes or reuses Advisor plan → `/work-order` → daemon spawns local Claude Code job → worker/room events → report card and, if there are uncommitted changes, completion filing.
4. Issue a standing order with category, duration and cap → visible board updated from live event/welcome snapshot → revoke/expiry removes it.
5. App background/connection loss → socket may be suspended/dropped → reconnect/replay when foregrounded. No push delivery is implemented in this app snapshot.

## 3. Visual assets and animation today

### Asset sources and paths

- Approved/generated source art and prompt anchors: `assets-pipeline/approved/`, `assets-pipeline/anchors/`. Room source images include `02-room-workshop-floor.png`, `04-room-archive.png`, `06-room-advisors-office.png`, `06b-room-advisors-office-idle.png`, and additional approved concept/decision/sprite sheets. App-bundled room assets are `app/assets/art/{workshop-floor,advisors-office,advisors-office-idle,archive}.png`.
- Worker personas are identified in manifests as 7a19 (Bolt), 3c57 (Checkwell) and 9b72 (Sparkhand). Approved pose/turnaround references and prompts live in `assets-pipeline/approved/sprites/`; generated low-resolution part scaffolds in `assets-pipeline/sprites/parts/<id>/`; hi-res candidate masters and per-part hand-clean overrides in `assets-pipeline/sprites/hires-candidates/<id>/`; final hi-res cuts/previews/logs in `assets-pipeline/sprites/parts-hires/<id>/`; app runtime PNG parts and rig manifests are in `app/assets/images/workers/<id>/` and `app/assets/workers/<id>/rig-manifest.json`.
- Three hand-cleaned masters currently exist: `assets-pipeline/sprites/hires-candidates/{3c57,7a19,9b72}/master-clean.png`. Current individual clean override found: `assets-pipeline/sprites/hires-candidates/3c57/parts-clean/leg-lower.png` and `leg-upper.png`, `7a19/parts-clean/leg-lower.png` and `leg-upper.png`, `9b72/parts-clean/leg-upper.png`. `assets-pipeline/sprites/beam/beam_clean.png` is a protected beam asset, but the current app scene does not bundle it. Other clean inputs may be added by the artist; the locations above are the tracked ones found at inspection.
- Other bundled graphics: `app/assets/images/crew-register.png`, app icon, room art, worker part PNGs and `app/assets/sfx/stamp.wav`. Flutter goldens are in `app/test/goldens/`; golden test harnesses/specs are under `app/test/golden/`. Goldens are UI regression images, not source art or animation frames.
- Product/app logo and icon variants are in `assets-pipeline/vector/` and `assets-pipeline/approved/app-icon/`; app runtime icon is `app/assets/icon/werkz-icon-1024.png` plus platform-generated icon sets.

### Generation / curation pipeline

`assets-pipeline/README.md` documents Fal calls to gpt-image-2 and cut scripts. Approved image candidates are curated by hand; `generate.mjs`, `hires.mjs`, `silhouette.mjs`, `crew-front.mjs`, `clipboard.mjs` and `beam-gen.mjs` drive candidate work; `build-rig-parts.mjs` creates rig/regions; `cut-hires.py` and helpers cut hi-res masters into part images. Hand-clean `master-clean.png` takes priority over an automatic isolate; `parts-clean/<name>.png` replaces machine cuts verbatim. Size/alpha mismatch is meant to fail loudly. `cut-log.json`, bind-pose diagnostics and preview sheets document output/provenance. App bundles checked-in outputs; no generation runs as part of app runtime/build.

### Animation / motion implementation

- No sprite-sheet frame playback is used for the current workers. There are pose/reference sheets for art direction, but app workers are separate PNG layers with rig manifests and pivots.
- `SkeletalWorker` in `app/lib/src/world/skeletal_worker.dart` assembles parts and applies procedurally calculated joint rotations/bob from `worker_animations.dart` to a Flame component. Five coded animation families: idle, walk, work typing, carry walk, coffee/maintenance idle. Rive was chosen in an earlier plan and then dropped; no `.riv` runtime dependency is in `pubspec.yaml`.
- Flame renders the worker world; `StackedWorkshop` / `WorkerLayer` place components against flat room images, room floor bands, perspective scale, workstation positions, wander POIs and cross-room transit. SwiftUI implicit animation is not used. Standard Flutter `AnimationController`s handle document/card entrances, drag/spring/stamp/fly-away effects; other UI transitions are widget-driven. Haptic/audio calls belong to interaction effects, not the robot rig.
- Blender, glTF, USD or USDZ source scenes are not present in the repository. No Blender export pipeline currently exists.

## 4. Per-robot / agent state and visual mapping

### App visual states

`WorkerState` in `app/lib/src/world/worker_sprite.dart`: `idle`, `walking`, `working`, `carrying`, `maintenance`. `workerStateForEvent` maps `worker.dispatched → walking`; `task.started → working`; `decision.requested → working` (paused at station); `job.completed`, `job.failed`, `decision.approved`, `decision.denied → maintenance`. Other events do not directly set an animation state. `inputsForState` maps these to speed/mood/carrying; `animForState` maps to the five families above.

There is a separate work-order UI lifecycle `WorkOrderPhase {idle, inProgress, completed, failed}` in `app/lib/src/state/providers.dart`. Decision UI keeps pending/approved/denied lifecycle, work-report unread/collected state, connection `disconnected/connecting/connected` plus unreachable, and preflight status. These are not all robot animation states. There is no direct dedicated robot pose named `blocked`, `done` or `error`: pending approval is still `working`; terminal failure/completion enters maintenance/coffee-idle. Whether future art needs explicit blocked/error visual states is a design question.

Per-worker event envelope includes `workerId` where applicable; worker identity/assignment/room is held in worker model/provider and event-derived room/transit state. The room registry currently renders Advisor office, Workshop floor and Archive; unbuilt canonical rooms fold to the workshop floor. Forced states (`auto`, idle, walk loop, work typing, coffee idle, transit patrol, wander) are debug/tuning controls, not daemon business states. `WorkerMood` values routine/busy/maintenance are visual inputs, not extra job states.

## 5. LAYOUT TUNING and Rule 8 values

Rule 8 in `CLAUDE.md` protects device-calibrated defaults from silent edits. `LayoutTuningPanel` is opened from Settings title long-press, is gated by `kWerkzDebugTools` (currently enabled per `app/lib/src/debug_tools.dart`), and live-updates providers. Layout values persist via `flutter_secure_storage` under `werkz.layoutTuning`; skeletal/room/transit/desk sliders are in memory for the tuning session. Values below are current code defaults, not proposed changes.

### Layout values (`layout_tuning.dart` → `stacked_workshop.dart`, `home_screen.dart`)

| Tuned knob | Current default | Units / panel range | Use |
|---|---:|---|---|
| `appBarTopGap` | 0 | logical px / 0–20 | Status/app-bar row top spacing. |
| `advisorFit`, `workshopFit`, `archiveFit` | `cover` each | enum `cover` or `fitHeight` | Room image crop policy; toggles per room. |
| `alignAdvisorY` | -1.00 | normalized -1…1 | Advisor art alignment (Y band in cover; X pan in fitHeight). |
| `alignWorkshopY` | 0.06 | normalized -1…1 | Workshop art alignment. |
| `alignArchiveY` | -0.20 | normalized -1…1 | Archive art alignment. |
| `advisorHeight` | 241 | relative ratio weight; 120–480 | Storey share in vertical room allocation. |
| `workshopHeight` | 220 | relative ratio weight; 120–480 | Same. |
| `archiveHeight` | 204 | relative ratio weight; 120–480 | Same. |
| `roomMinHeight` | 160 | logical px; 100–280 | Minimum floor/storey height before the stack scrolls. |
| `seamAdvisorFloor` | 5 | logical px; 0–16 | Floor slab at Advisor/Workshop seam. |
| `seamFloorArchive` | 5 | logical px; 0–16 | Floor slab at Workshop/Archive seam. |
| `bottomBarHeight` | 42 | logical px; 28–64 | Bottom steel navigation/status bar height. |
| `bottomBarPad` | 0 | logical px; 0–24 | Additional bottom-bar padding above home indicator. |

Device-verified height ratio source is 241:220:204 (iPhone 12), distributed proportionally rather than as fixed room heights. The panel includes `reset`; a changed default must be explicitly called out and approved under Rule 8.

### Worker/animation values (`worker_animations.dart`, `skel_tuning.dart`, `room_registry.dart`, `transit.dart`)

| Tuned knob | Current default | Units / panel range | Use |
|---|---:|---|---|
| `workerHeightPx` | 80 | logical px; 50–300 | Global robot height; multiplied by room scale and persona scale. |
| `workerX` | 0.50 | normalized 0–1 | Default home x-position on floor band. |
| `walkHz` | 0.50 | cycles/sec; 0.3–3 | Walk cadence. |
| `dispatchSpeedFactor` | 1.20 | multiplier; 1–2 | Errand speed/cadence lens. |
| `idleSway` | 0.05 | radians; 0–0.20 | Symmetric stationary arm swing. |
| `syncSpeedFactor` | 2.50 | multiplier; 1–5 | Hurry-to-room-light/sync movement. |
| `walkSpeedPx` | 13 | logical px/sec; 0–120 | Single base walk speed used by walk/transit. |
| `legSwing` | 0.36 | radians; 0–1.2 | Hip/leg animation amplitude. |
| `armSwing` | 0.41 | radians; 0–1.2 | Shoulder animation amplitude. |
| `bob` | 3 | logical px; 0–20 | Body vertical bob. |
| `headBob` | 0.06 | radians; 0–0.3 | Head nod. |
| `typeHz` | 2.0 | cycles/sec; 1–6 | Typing tap cadence. |
| `typeSwing` | 0.25 | radians; 0–1 | Typing tap amplitude. |
| `typeReach` | 1.25 | radians; 0–1.6 | Forward shoulder reach bias. |
| `backScale` | 0.78 | relative scale; 0.4–1 | Worker scale at rear of room; front is 1.0. |
| `wanderEverySec` | 40 | seconds; 4–120 | Mean idle-wander interval; actual range is half to 1.5×. |
| `dwellSec` | 4 | seconds; 1–15 | Pause at a wander point. |
| `transitParams.beatSec` | 1.0 | seconds; 0–2 | Off-screen pause between room transitions, multiplied by room distance. |
| `transitParams.edgeMargin` | 0.16 | normalized fraction; 0–0.5 | How far the worker exits past the room edge. |
| room scale `advisors-office` | 1.9 in registry; editable | multiplier; 0.3–4 | Advisor camera-distance/close-up scale. |
| room scale `workshop-floor`, `archive` | 1.0 each | multiplier; 0.3–4 | Room-specific scale lens. |
| room speed `advisors-office` | 1.15 in registry; editable | multiplier; 0.5–2 | Room speed lens. |
| room speed `workshop-floor`, `archive` | 1.0 each | multiplier; 0.5–2 | Room-specific walk speed lens. |
| desk x workshop L/R | 0.13 / 0.82 | normalized 0–1 | Arrival points at left/right workshop desks. |
| desk x archive L/R | 0.12 / 0.86 | normalized 0–1 | Arrival points at archive desks. |
| Advisor desk x | none | n/a | Advisor has no registered desk. |
| persona height scale: Checkwell / Bolt / Sparkhand | 1.18 / 1.00 / 0.90 | multiplier | Per-persona rendered height in `worker_model.dart`. |
| persona home x: Checkwell / Bolt / Sparkhand | 0.30 / 0.50 / 0.82 | normalized 0–1 | Initial/resting x-position in `worker_model.dart`. |
| room band bottom / height | 4 / 160 | logical px | Floor line and worker layer band geometry in room registry. |
| `syncSpeedFactor` / `dispatchSpeedFactor` | 2.5 / 1.2 | multiplier | Separate movement contexts: sync-to-light transit uses the sync factor; errand walking uses dispatch urgency. Do not treat them as one product without checking the movement path. |

### Tuned decision-card feel constants (`requisition_overlay.dart`)

These are not sliders in LAYOUT TUNING, but code labels them as tuned interaction feel/device timing and Rule 8 explicitly covers timings. Record before changing them.

| Tuned knob | Current default | Units | Use |
|---|---:|---|---|
| enter / spring-back / fly-off / stamp durations | 240 / 340 / 260 / 1,150 | ms | Requisition card entry, return after a short drag, committed fly-away, stamp sequence. |
| reduced-effects stamp duration | 420 | ms | Short verdict when reduced effects are enabled. |
| fly-off-to-stamp beat `_stampAfterFlyMs` | 200 | ms | Device-tuned gap so the card clears before the stamp lands. |
| `_commitFraction` | 0.26 | fraction of card width | Swipe threshold. |
| `_flickVelocity` | 900 | logical px/sec | Velocity that commits even under distance threshold. |
| `_previewStart` | 44 | logical px | Drag distance before preview feedback. |
| `_maxAngle` | 0.30 | radians | Maximum card rotation at full-width drag. |

**Inventory gap:** the tuning panel is authoritative for some values, but room/animation/transit/desk sliders are currently editable without persisted settings. The exact visual impact of overrides held on a developer device is not encoded in repository defaults. The lists above reflect code defaults, not unknown local overrides.

## 6. iOS/platform-specific code and capabilities

- iOS runner: `app/ios/Runner/AppDelegate.swift`, `SceneDelegate.swift`, Xcode project/workspace, Flutter plugin registration, portrait orientation on phone, `Info.plist` camera usage, local-network usage, Bonjour service `_werkz._tcp`; camera scanner plugin and LAN/mDNS permission path are platform-sensitive.
- `flutter_secure_storage` stores pairing/session and tuning values using secure platform storage (iOS Keychain semantics); its plugin is a portability boundary.
- Flutter lifecycle observer marks app foreground/background and triggers reconnect on resume. It does not keep a continuous WebSocket alive when iOS suspends the app.
- Camera QR scanning, local-network discovery, device installation/signing/TestFlight/App Store packaging, iOS haptics/audio behavior and home-indicator/safe-area layout need device validation.
- No APNs notification registration/delivery implementation, notification service extension, WidgetKit extension, ActivityKit Live Activity/Dynamic Island, background task registration, share extension/sheet integration, or app-group sharing was found in the app target. README/backlog references push as future P3; don't count it as shipped.
- App is mobile-only and portrait-locked for iPhone by main entry. Tablet orientation settings permit landscape in `Info.plist`, so the effective tablet behavior is not established by this inspection.

## 7. Visible technical debt / bug classes

This is a code-based risk inventory, not a test result or claim that each bug is active.

1. **Visual implementation split:** flat, baked room art plus procedural layered 2D sprites and Flutter HUD. Blender 3D floor work needs a new import/render/export contract; room assets, worker rigs and existing HUD each use different coordinate assumptions.
2. **Animation contract/history drift:** code comments still mention Rive and interim phases even though Rive was dropped and Flame-native animation is live. A migration should use current executable code/manifest as truth, not comments/AKTUELLT history.
3. **Rule 8 tuning spread:** values live across layout, animation, room registry, transit, desk providers and persona manifests; some are persistent, others ephemeral. Device overrides can affect comparisons; no single generated tuning export/manifest is evident.
4. **No backend data plane yet:** future relay/push/Supabase plans should not be mistaken for present offline/LAN behavior. Background operation is not equivalent to a daemon connection in foreground.
5. **Session-token transport:** WS token is in the URL query; HTTP/WS are unauthenticated by TLS on LAN. Review logs/proxy exposure and intended network trust model before remote relay or untrusted-network use.
6. **Reconnect/state recovery complexity:** WebSocket event replay, welcome snapshots, event deduplication, and “live only” UI overlays can create ghost/replayed cards if event IDs or replay handling diverge. Existing regression tests indicate this is a known class worth preserving during visual refactors.
7. **Fast job transitions:** real daemon jobs may complete too quickly to inspect animation; forced-state/debug tools compensate, but robot state lifecycle needs a deterministic test seam when renderer changes.
8. **Asset hygiene:** candidate, approved, generated, hi-res and runtime copies coexist. Manifests and clean overrides protect some stages, but copied outputs can drift; exact files and cut logs should be tracked in the Blender/USD pipeline design.
9. **Test/golden layout naming:** rendered goldens live in `app/test/goldens/` while test harness/specs live in `app/test/golden/`; future tooling must preserve the plural output folder convention.
10. **Possible stale hardcoded platform expectation:** screen/docs mention emulator manual QR mode and `Info.plist` permits iPad landscape while app main sets portrait; target support details need an explicit device matrix.

## Open questions (code does not decide these)

- Should the rebuild keep Flutter as the app shell, given the actual existing code, or is a SwiftUI rewrite explicitly intended?
- Which states need distinct canonical poses (blocked, completed, failed/error, maintenance), and should state transitions preserve phase/progress through reconnect/replay?
- What are current app install size, cold/warm start time, steady-state memory, battery/thermal profile and max concurrent robot count? None can be reliably inferred from source; measure on hardware with a spike.
- Which 3D style is desired: true perspective 3D, 2.5D orthographic scene, or rigged 3D characters over painted 2D rooms?
- Will future backend introduce Supabase Auth/Realtime/tables, or remain daemon + APNs relay? The present checkout cannot resolve it.
