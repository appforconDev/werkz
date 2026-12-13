# S4 — QR-skannerfix

## Diagnos

B119 visade kamerabilden men läste inte daemonens inverterade QR-kod. I B119-källan lades `AVCaptureMetadataOutput` till innan `metadataObjectTypes` sattes. QR-typen kontrollerades mot `availableMetadataObjectTypes`, men tilldelades bara villkorligt och utan fel/logg om den saknades. `rectOfInterest` begränsades inte, så AVFoundation använde hela bilden. Det fanns ingen logg i metadata-callbacken. Källordningen var alltså redan korrekt; den bevisar inte att iOS faktiskt levererade någon QR-callback vid den inverterade terminalkoden.

`app/pubspec.lock` låser `mobile_scanner` till **7.3.0**. Paketets iOS-källa i `darwin/mobile_scanner/Sources/mobile_scanner/MobileScannerPlugin.swift` implementerar `AVCaptureVideoDataOutputSampleBufferDelegate`: den tar videoframes, gör en `VNDetectBarcodesRequest` via Apple Vision och skickar resultaten vidare. Den källan har ingen explicit `CIColorInvert`-gren. Flutter får ändå QR-resultatet från Vision-flödet; den gör inte en separat inversion i Dart eller plugin-koden.

## Fix

- Metadata-outputen loggar tillgängliga typer i debug, verifierar att QR stöds, sätter `metadataObjectTypes` efter `addOutput` och anger hela bilden som `rectOfInterest`. Varje metadata-callback loggas i debug med callbacknummer och objekt.
- Samma kamerasession skickar videoframes till Apple Vision. Högst en frame analyseras åt gången och nya analyser startar högst fyra gånger per sekund. Varje försök testar originalbilden med QR-only `VNDetectBarcodesRequest`, och vid utebliven träff provar den `CIColorInvert`-versionen. Träff från metadata eller Vision går genom samma engångsväg.
- Skannervyn följer Flutter-layouten: mörk toppremsa med bakåtpil och `SCAN PAIRING QR`, krämfärgad bakgrund, fullhöjds kameraruta med 16 punkters marginal och 3 punkters gunmetal-ram, samt `ENTER BY HAND` längst ner. Färger och monospaced typsnitt/grad är tagna från `pairing_screen.dart` och `theme.dart`. Länken stänger kameran och visar Godots reservfält med urklippsknapp.

## Verifiering

- [x] iOS-pluginen kompilerar för enhet och simulator, debug och release.
- [x] Godot headless editor import lyckas.
- [ ] Bygg/installera och skanna daemonens riktiga inverterade terminal-QR på iPhone 12.
- [ ] Prova svart-på-vit QR separat. B119-testets resultat saknas ännu.
- [ ] Kontrollera debug-loggar för metadata-typ, full `rectOfInterest`, metadata-callbacks och eventuell Vision-inverterad träff.

Daemonen och Flutter-appen har inte ändrats.
