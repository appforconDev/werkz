# S4 — QR-pairing och Keychain

## Diagnos: Flutter och daemonens QR

Daemonen bygger payloaden som ett JSON-objekt med fälten i denna ordning:

```json
{"v":1,"host":"<LAN-IP>","port":47100,"token":"<engångstoken>"}
```

`encodePayload()` gör UTF-8-JSON av objektet och kodar det med Node `base64url` utan padding. QR-koden innehåller bara den base64url-strängen; den har inget `data:`-prefix. `printPairing()` visar samma sträng under `or pair by hand:`.

Flutter öppnar `MobileScanner` som helskärmsvy och läser första streckkodens `rawValue`. `PairingPayload.tryDecode()` trimmar kanterna, byter base64url-tecknen `-` och `_`, lägger till nödvändig `=`-padding, avkodar UTF-8 och JSON och kräver `host`, `port` och `token` (Flutter validerar inte `v`). Vid träff skickar appen `POST http://<host>:<port>/pair` med `{"token":"<engångstoken>"}`. Daemonen returnerar `sessionToken`; Flutter lagrar därefter session-token, host, port och pairing-token med secure storage. Daemonen avvisar en redan använd token och en token som inte matchar den aktuella workshopen med olika feltext.

Godot följer samma scannerformat och `/pair`-utbyte. S4 sparar host, port, session-token och senaste event-ID i en Keychain generic-password-post. Pairing-token lagras inte. Den temporära S3-filen `user://daemon_pairing.json` raderas vid start utan migrering.

## Implementerat

- iOS-pluginen presenterar en native helskärmsvy med AVFoundation `AVCaptureMetadataOutput`, filtrerad till QR, och en **Avbryt**-knapp. Träff stänger vyn, anropar success-haptik och emitterar `qr_scanned(raw_value)`. Avbryt och nekad kamerabehörighet emitterar separata signaler.
- Nekad kamerabehörighet visar en förklaring med **Öppna Inställningar**. iOS-nyckeln `NSCameraUsageDescription` innehåller användningstexten på svenska.
- Keychain använder `kSecClassGenericPassword` och `kSecAttrAccessibleAfterFirstUnlock`.
- Pairingvyn börjar med den stora **SKANNA QR-KOD**-knappen. Reservvägen har payloadfält och **KLISTRA IN FRÅN URKLIPP**; parsern tar bort whitespace och osynliga formattecken och visar separata fel för tomt fält, avkodning, saknade fält, använd/utgången token och daemon som inte nås på host:port.
- Pairingvyn döljer debug-overlayen. I debug-bygget finns **UNPAIR**; den raderar Keychain-posten och skickar `POST /unpair` med session-token.
- iOS-exporten tar bort Godots tomma `NSMicrophoneUsageDescription` och `NSPhotoLibraryUsageDescription` ur den genererade Info.plist. Endast den riktiga kamerabeskrivningen finns kvar bland kamera-, mikrofon- och bildbiblioteksnycklarna.

## Verifiering

- Native plugin byggd för iOS-enhet och simulator i `release_debug` och `release`.
- Godot headless editor-import och scenstart lyckades.
- iOS-export, Xcode-länkning och signerad installation/launch på iPhone 12 lyckades. Den exporterade Info.plist innehåller `NSCameraUsageDescription`, `NSLocalNetworkUsageDescription`, `_werkz._tcp` och ATS `NSAllowsLocalNetworking`; mikrofon- och bildbiblioteksnycklar saknas.
- Kameraskanning och Keychain-flödena kräver interaktion på telefonen. Markera checklistan efter fysisk körning; de interaktiva stegen har inte bekräftats här.

## Checklista på iPhone 12

- [ ] Starta daemonen enligt [S3-testinstruktionen](06-spike-s3.md), visa QR-koden och tryck **SKANNA QR-KOD**. Bekräfta behörighet och att pairing lyckas.
- [ ] Öppna skannern igen och tryck **Avbryt**. Bekräfta att pairingvyn ligger kvar och visar att skanningen avbröts.
- [ ] Återställ kamerabehörigheten, neka den vid skanning och kontrollera att meddelandet visar **Öppna Inställningar**. Ge behörighet där, återgå och skanna igen.
- [ ] Döda appen helt och starta om. Bekräfta att Keychain-sessionen återansluter utan ny pairing.
- [ ] Tryck **UNPAIR** i debug-bygget. Bekräfta att appen visar pairingvyn igen och att samma session inte återställs efter omstart.
