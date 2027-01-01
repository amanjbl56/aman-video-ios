# Aman Video Player (v1)

Persoonlijke iOS-videoapp voor Amaŋ: video's importeren uit Foto's of Bestanden,
bekijken in een eigen speler en naar keuze streamen naar een smart tv.
Structuur, volgorde en labels exact zoals OutPlayer (Library / Settings /
secties / panelen, Engelse labels; korte uitleg in het Nederlands), eigen
naam en eigen design, alles gratis in de app. Extra Aman-opties staan ná de
exacte rijen binnen dezelfde sectie.

- Beginschermnaam: **Aman Video** · titel in de app: **Aman Video Player**
- Bundle ID: `com.aman.videoplayer` · versie 1.0 (build 1) · iOS 17+, iPhone
- Geen externe packages; alleen Apple-frameworks (SwiftUI, AVFoundation, AVKit,
  PhotosUI, Network, MediaPlayer)

## Functies

### Library
- Importeren via de pillen bovenin: **uit Foto's** (meerdere tegelijk),
  **uit Bestanden** (meerdere tegelijk) of **via URL** (direct streamen of
  downloaden naar de bibliotheek, met voortgang).
- 2-koloms raster met grote miniaturen (afgeronde hoeken), titel + duur +
  grootte eronder, voortgangsbalkje en "0:12 Left" op de miniatuur bij
  gestarte video's. Lijstweergave als wisseloptie (⋯-menu).
- Glazen zoekbalk onderaan met URL-knop (ketting-icoon) ernaast; bovenin
  glazen pillen (instellingen/speler links, importeren + ⋯ rechts).
- Zoeken, sorteren (nieuwste/oudste/titel/duur/grootte), hernoemen,
  verwijderen met bevestiging, delen via share sheet.
- **Continue Watching**-sectie (extra); positie wordt per video bewaard en hervat.
- Video's staan in Documents/Videos met JSON-metadata en gecachete
  miniaturen; ook zichtbaar in de Bestanden-app ("Op mijn iPhone" → Aman Video).

### Speler
- Glazen pillen onderin: −skip / play-pauze / +skip in één pil, scrub-pil
  met huidige tijd en totale duur, sporen- en afspeel-knop in een pil rechts.
  X linksboven, PiP-knop rechtsboven, Smart TV-knop (AirPlay + DLNA) en
  screenshot-knop in de bovenbalk. Bediening verdwijnt automatisch.
- **Playback-paneel** (glazen kaart rechts): snelheid 0,1×–4× met fijne −/+,
  Mode (**Play Once** stopt na de video / **Loop** herhaalt dezelfde video /
  **Playlist** speelt automatisch de volgende en na de laatste weer vanaf
  het begin / **Shuffle** kiest willekeurig), Previous/Next, Enhanced Quality (echte scaling-filters op de player layer), **HDR Playback**
  aan/uit (extended dynamic range op de layer; alleen bij HDR-video's/scherm),
  Spatial Audio (**Off / Fixed / Head Tracked** via
  `allowedAudioSpatializationFormats`; Fixed en Head Tracked zetten
  spatialisatie aan voor mono/stereo en meerkanaals — of head tracking echt
  volgt, bepaalt iOS met de koptelefoon, bv. AirPods, en de Spatial
  Audio-instelling in het Bedieningspaneel),
  volume-boost 1×/1,25×/1,5×/1,75×/2× via audio mix, trillingen,
  ondertitels en ondertitelgrootte.
- **Sporen-paneel**: video-info (resolutie + codec, bv. 1920 × 1080 · H264),
  audio-sporen kiezen (uit / taal + codec) en ingebedde ondertitelsporen
  kiezen via AVFoundation media selection, plus "Import Subtitles"
  en "Import Second Subtitle" (.srt uit Bestanden).
- **Subtitle Customization**: lettergrootte, kleur, achtergrond, positie en
  twee ondertitelsporen tegelijk (ingebed + .srt, of twee .srt).
- **Gestures** (Instellingen → Gestures, exact zoals de screenshot):
  Show or Hide Controls (tik overal) en Change Zoom Level (knijpen met
  twee vingers) staan altijd aan, zonder toggle. Met eigen toggle:
  Play or Pause (tik met twee vingers), Play or Pause (Center) (tik in
  het centrumgebied), Seek (horizontaal vegen om te spoelen, met
  tijd-indicator), Skip (dubbeltik op linker-/rechterrand, instelbaar
  interval 5/10/15/20/30/45/60 s), Save Screenshot (veeg omlaag met drie
  vingers, standaard uit), Playback Speed (2×) (tap and hold, standaard
  uit), Volume (verticaal vegen aan de rechterrand) en Brightness
  (verticaal vegen aan de linkerrand).
- **Screenshots**: huidig frame in native resolutie vastleggen, bewaren in
  Foto's of delen.
- Picture-in-Picture, doorgaan op achtergrond (aan/uit), Now Playing +
  bediening via vergrendelscherm/Bedieningspaneel, oriëntatie van de video
  volgen (aan/uit).

### Smart TV (AirPlay + DLNA, Samsung als prioriteit)
- **DLNA/UPnP**: de app vindt smart tv's op je wifi-netwerk via SSDP
  (Samsung staat bovenaan; werkt ook met LG, Sony, Philips, …) en streamt
  het bestand via een lokale HTTP-server in de app met Range-requests en de
  DLNA-headers die Samsung verwacht. Bediening in de app: play/pauze, stop,
  spoelen en volume (als de tv dat ondersteunt). Er hoeft niets op de tv
  geïnstalleerd te worden.
- **AirPlay**: knop in de speler en in het Smart TV-scherm, voor Apple TV en
  AirPlay-tv's (Samsung vanaf 2018 met AirPlay 2: aanzetten op de tv via
  Instellingen → Algemeen/Verbinding → Apple AirPlay-instellingen).
- iPhone en tv moeten op hetzelfde wifi-netwerk zitten. iOS kan vragen om
  toestemming voor het lokale netwerk; sta dat toe.
- **Chromecast** zit nog niet in v1 (vereist Google's Cast-SDK). DLNA + AirPlay
  dekken Samsung en de meeste smart tv's.

### Settings
Gegroepeerde lijst met gekleurde icoon-tegels en subpagina's, secties exact
in OutPlayer-volgorde (extra Aman-opties ná de exacte rijen per sectie):
- **STORAGE USAGE**: totaal (bv. 42,9 GB), detail per video (grootste eerst,
  swipe om te verwijderen) en opruimen (bekeken video's / alles verwijderen,
  miniaturen opnieuw maken).
- **PLAYBACK**: Languages (voorkeurstaal audio + ondertitels, alle
  populaire talen — 75 talen, doorzoekbaar, "Automatisch" bovenaan),
  Mode (Play Once / Loop / Playlist / Shuffle),
  **Continue in Background** aan/uit (uit = pauzeren op de achtergrond,
  behalve tijdens PiP), **HDR Playback** aan/uit,
  Spatial Audio (Off / Fixed / Head Tracked),
  extra: Playback Speed (0,25×–4×), Skip Interval (5–60 s),
  Subtitle Customization, Enhanced Quality, Resume Playback,
  Auto Picture in Picture.
- **INTERFACE**: Gestures (subpagina met alle 10 gebaren), Haptics,
  Match Video Orientation; extra: Appearance (Day/Night/Automatic +
  accentkleur). Sorteren kan op nieuwste/oudste, titel A–Z/Z–A, duur
  langste/kortste en grootte grootste/kleinste.
- **INTEGRATION**: URL (streamen of downloaden); extra: Smart TV
  (AirPlay + DLNA, uitleg).
- **ABOUT**: About (versie, formaten).

## Formaten — eerlijk

Ondersteund in v1: alles wat iOS zelf afspeelt — **MP4, MOV, M4V, 3GP**,
inclusief HEVC, 4K en HDR als je iPhone dat kan. Directe URL's naar
videobestanden (ook .m3u8-streams) kunnen gestreamd worden.

Nog **niet** ondersteund: **MKV, AVI en WebM**. iOS kan die niet zelf
afspelen; daarvoor is een extra video-engine nodig (mogelijke latere
uitbreiding). De app zegt dit eerlijk bij het importeren en vraagt om het
bestand eerst om te zetten naar MP4.

## Bouwen (GitHub Actions → ongetekende IPA)

Zelfde route als de muziekeditor:

1. Maak een nieuwe GitHub-repo aan, bijvoorbeeld **`aman-video-ios`**.
2. Vink de repo aan in de Muse GitHub App.
3. Voeg zelf het bestand `.github/workflows/build-ipa.yml` toe via de
   GitHub-website (inhoud staat in deze projectmap; Muse mag workflowbestanden
   niet pushen).
4. Elke push naar `main` bouwt daarna automatisch een ongetekende IPA
   (artifact + release `ipa-<nummer>`), die je met je eigen Apple
   Developer-account ondertekent en installeert.

Lokaal project genereren kan met XcodeGen: `xcodegen generate`
(`project.yml` staat in de hoofdmap).

## Projectstructuur

```
aman-video-ios/
├── project.yml                  XcodeGen-configuratie
├── .github/workflows/build-ipa.yml
└── AmanVideo/
    ├── AmanVideoApp.swift       app-entry, tabbladen, cast-balk
    ├── Models.swift             VideoItem, instellingen, formattering
    ├── LibraryStore.swift       bibliotheek, import, download, miniaturen
    ├── Importers.swift          Foto's/Bestanden-pickers, delen, AirPlay-knop
    ├── URLImportView.swift      video via URL (streamen/downloaden)
    ├── LibraryView.swift        bibliotheek (raster/lijst/verder kijken)
    ├── PlayerEngine.swift       AVPlayer, sporen, PiP, Now Playing, boost…
    ├── PlayerView.swift         speler met pillen, panelen en gebaren
    ├── Subtitles.swift          SRT-parser
    ├── DLNADiscovery.swift      SSDP-ontdekking van smart tv's
    ├── LocalMediaServer.swift   lokale HTTP-server (Range + DLNA-headers)
    ├── CastController.swift     DLNA SOAP-bediening (AVTransport)
    ├── CastSheetView.swift      Smart TV-scherm + cast-bediening
    ├── SettingsView.swift       instellingen met subpagina's
    ├── Info.plist
    └── Assets.xcassets/         app-icoon (1024×1024)
```

> Bouwnotitie (1 januari 2027): compileerfouten in v1 hersteld (exhaustieve
> switch, ontbrekende Combine/UIKit-imports, ViewBuilder-groepering en het
> app-icoon-formaat); versie blijft 1.0 (build 1).
>
> Bouwnotitie (1 januari 2027, 18:22): runs 2 en 3 kregen geen
> macOS-runner (GitHub-capaciteit) en hebben niet gecompileerd; opnieuw
> bouwen met dezelfde gerepareerde code.
