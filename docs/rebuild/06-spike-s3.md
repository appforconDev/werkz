# S3 — Daemon-anslutning, replay och återanslutning

## Omfattning

Godot-spiken ansluter med samma pairing- och WS-protokoll som Flutter: `POST /pair`, `hello` med protocolVersion 1 och senaste event-ID, `welcome`, `event`, `released`, `pong` och `error`. Beslut släpps via daemonens autentiserade `GET /release?id=…&decision=…`. Daemonens kod ändras inte.

Event-ID:n dedupliceras och senaste ID sparas tillsammans med pairing-sessionen. Replayed events återställer endast robotarnas tillstånd. De skapar aldrig beslutskort. Beslut från `welcome.pending` är den auktoritativa väntande kön och varje beslut-ID visas högst en gång i appsessionen. En live `decision.requested` läggs till i samma kö.

Worker-state följer Flutter `workerStateForEvent`: `worker.dispatched` → går, `task.started` och `decision.requested` → arbetar/väntar, `job.completed`, `job.failed`, `decision.approved` och `decision.denied` → paus. Den provisoriska världen skapar en robot per workerId.

Heartbeat skickas var 20:e sekund. Två uteblivna pong stänger anslutningen. Återförsök använder exponentiell backoff från 1 till 30 sekunder med ±30 % jitter. Förgrundning och ändrat lokalt nätverksgränssnitt startar ett omedelbart nytt försök.

Pairing-payload och session-token sparas tillfälligt i klartext i `user://daemon_pairing.json`. Debug-bygget visar en röd varning. Koden har en TODO för att ersätta detta med QR + Keychain i S4.

## Starta daemonen för enhetstestet

Från repots rot, med Node.js 22.18 eller senare och Claude Code installerat:

```sh
npm --prefix daemon install
node daemon/src/cli.ts --project "$PWD"
```

Låt terminalen vara öppen. Daemonen skriver ut pairing-payloaden efter `or pair by hand:`. Klistra in hela base64url-strängen i Godot-appens pairing-fält och tryck **PAIR / ANSLUT**. `--project "$PWD"` gör att daemonen använder detta repo för Claude Code-hooken. Telefonen och datorn ska vara på samma lokala nätverk.

## iOS-nätverk

Exportens Info.plist deklarerar lokalnätsanvändning, Bonjour-tjänsten `_werkz._tcp` och ATS-undantaget `NSAllowsLocalNetworking` för klartext HTTP på det lokala nätet. Kamera-, mikrofon- och bildbiblioteksbeskrivningarna är explicita om att S3 inte använder dessa resurser; QR-kameran får sin användningsbeskrivning i S4.

## Checklista för enheten

- [ ] Pair: klistra in daemonens payload, anslut och starta ett Claude Code-jobb; se roboten gå och sedan arbeta.
- [ ] Låt ett beslut komma, swipa godkänn och bekräfta att agenten fortsätter.
- [ ] Döda daemonen mitt i ett jobb och starta den igen; appen återansluter själv och visar inget spökkort.
- [ ] Slå på flygplansläge i 30 sekunder och slå sedan av det; appen återansluter.
- [ ] Lägg appen i bakgrunden i 2 minuter medan ett beslut väntar; återgå och bekräfta att kortet visas exakt en gång.
- [ ] Med anslutningen aktiv: kontrollera minst 55 FPS på enheten.

Enhetskörningarna och FPS-mätningen ska fyllas i efter körning. De är inte uppmätta i denna arbetsyta.
