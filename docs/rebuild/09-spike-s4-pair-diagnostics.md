# S4 — Pairingdiagnostik efter B121

## Diagnos

B121 bekräftar att QR-skannern läser koden och stänger skannervyn. De efterföljande enhetsobservationerna (pairing-statusrad, daemonens `/pair`-logg och inställningen Lokalt nätverk) saknades i rapporten och är därför inte fastställda.

Källan visar en sannolik orsak till att försöket såg ut att stanna tyst: parsern och `/pair`-felet skrevs till `_pair_error`, som är del av de manuella fälten. De fälten är dolda i skannerflödet. Den synliga pairing-statusen uppdaterades inte konsekvent. Det räcker för att dölja ett nätverksfel, men utan de saknade B121-observationerna går det inte att säga om den verkliga orsaken var lokalnätsbehörighet, nätverksåtkomst, daemonavvisning eller något efter `/pair`.

Protokolljämförelsen visar att Flutter och Godot båda gör `POST http://<host>:<port>/pair`, skickar `Content-Type: application/json` och JSON-kroppen `{"token":"<pairing-token>"}`. Daemonen svarar `200 {"sessionToken":"…"}` vid accept eller `401 {"error":"…"}` vid avvisning. Flutter använder fem sekunders timeout; Godot hade ingen explicit timeout.

Den exporterade B121-Info.plisten innehåller `NSLocalNetworkUsageDescription`, `NSBonjourServices` med `_werkz._tcp` och `NSAppTransportSecurity.NSAllowsLocalNetworking = true`. Godot gör den utgående LAN-anslutningen genom `/pair`-HTTP-anropet. Apples lokalnätsintegritet omfattar även direkt unicast till lokala värdar och visar systemdialogen vid första lokalnätsoperationen om behörigheten inte redan avgjorts. [Apple: TN3179 Local Network Privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy).

## Fix

- Pairing-statusen visas nu i den alltid synliga pairingraden, även när reservfälten är dolda.
- Debugspår följer native-skannerresultat, normalisering, avkodning, `POST /pair`-URL och bodyfält, HTTP-resultat/status/svar, Keychain-sparning, WebSocket-handshake, `hello`, `welcome`, stängningsorsak och timeout. Pairing- och session-token redigeras ur loggar; längd och status loggas.
- HTTP pairing har åtta sekunders timeout. Fel skiljer på Godot-transportresultat, HTTP-status, daemonens avvisningsmeddelande, tomt `sessionToken` och Keychain-fel. Transportfel hänvisar även till iOS Lokal nätverks-inställning och ATS.
- WebSocket-handshake har åtta sekunders timeout. Stängningskod och orsak visas i anslutningsstatusen och loggas.

## Verifiering

- [x] Statisk Flutter/daemon-protokolljämförelse.
- [x] Exporterad Info.plist granskad: lokalnätsbeskrivning, `_werkz._tcp` och `NSAllowsLocalNetworking` finns.
- [x] GDScript parserkontroll med Godot 4.7.2.
- [ ] Installera diagnostikbygget och para mot en körande daemon på iPhone 12.
- [ ] Fyll i B121-statusraden, om daemonen såg `/pair`, och om Lokal nätverks-behörigheten fanns och var på.

Daemonen och Flutter-appen har inte ändrats.
