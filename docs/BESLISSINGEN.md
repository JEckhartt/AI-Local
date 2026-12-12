# AI Local — beslissingen vóór de bouw

Doel: een native iOS-app die een taalmodel volledig lokaal draait op een iPhone 14 Pro Max
(A16 Bionic, 6 GB RAM). Minimalistisch, gebruiksvriendelijk, offline.

Mockup: https://claude.ai/artifact/MnXpjLmACywX1TvQK6bpUG

Status per beslissing: ✅ voorstel staat vast · ❓ wacht op jouw antwoord

## 1. Inferentie-engine ✅ (voorstel)

| Optie | Voor | Tegen |
|---|---|---|
| **llama.cpp (GGUF) + Metal** | Grootste modelaanbod, volwassen, kant-en-klaar XCFramework, mmap houdt RAM laag, eigen `.gguf` importeren kan | C-API, dunne Swift-wrapper nodig |
| MLX Swift | Snel op Apple-chips, nette Swift-API | Kleiner modelaanbod (mlx-community), zwaarder op geheugen, jonger op iOS |
| Apple Foundation Models | Gratis, ingebouwd | Vereist Apple Intelligence → **werkt niet op 14 Pro Max** |

**Keuze: llama.cpp.** De engine zit achter een `InferenceEngine`-protocol, zodat MLX later kan worden toegevoegd.

## 2. Modellen ✅

- Niet in de IPA verpakt (dan is de IPA meerdere GB): downloaden in de app vanaf Hugging Face, of een `.gguf` importeren via Bestanden.
- Kwantisatie Q4_K_M. Op 6 GB RAM zijn modellen tot ~4B parameters haalbaar.
- Startcatalogus: Qwen3 4B (standaard, goed in het Nederlands), Qwen3 1.7B (snel), Gemma 3 4B, Llama 3.2 3B, Phi-4 mini.
- Geheugen: entitlement `com.apple.developer.kernel.increased-memory-limit` toevoegen (werkt alleen als je sideload-methode entitlements behoudt → zie 6).

## 3. Platform & tech ✅

- Swift 6 + SwiftUI, geen third-party UI-libraries.
- Opslag gesprekken: SwiftData (iOS 17+) — ❓ afhankelijk van je iOS-versie.
- Xcode-project gegenereerd met **XcodeGen** (`project.yml` in de repo, geen onleesbare `.pbxproj`).
- Markdown in antwoorden: native `AttributedString` (code blocks eenvoudig gestyled).

## 4. Functies v1 (MVP) ✅

1. Eerste start: model kiezen + downloaden (met voortgang, hervatbaar).
2. Chat met live streaming, stopknop, kopiëren, opnieuw genereren, snelheid (tok/s).
3. Gesprekkenlijst met zoeken, swipe om te verwijderen.
4. Modelbeheer: downloaden, wisselen, verwijderen, importeren.
5. Instellingen: systeemprompt, creativiteit (temperature), contextlengte, thema.

**Bewust niet in v1:** spraak, afbeeldingen (multimodaal), iCloud-sync, widgets, Shortcuts. Kandidaten voor v2.

## 5. Design ✅

- Licht/donker volgt het systeem. Systeemfont (SF Pro), zwart/wit + één accent (groen = "lokaal/actief").
- Antwoorden zonder ballon (rustiger lezen), eigen vragen in een grijze ballon.
- Modelkeuze altijd bereikbaar via de chip bovenaan de chat.
- Taal van de UI: ❓ Nederlands (mockup) of Engels.

## 6. Bouwen & sideloaden ❓

- Elke versie wordt gebouwd door **GitHub Actions** (macOS-runner, Xcode).
- Output: een **unsigned `.ipa`** die je zelf signeert/installeert, als asset van een **GitHub Release** per versie.
- Directe link-formaat: `https://github.com/jeckhartt/ai-local/releases/download/vX.Y.Z/AI-Local.ipa`
- Let op: de repo is privé → de link werkt alleen als je in de browser op GitHub bent ingelogd.
- Open: welke sideload-methode (TrollStore / SideStore-AltStore / eigen dev-certificaat / andere) en welke iOS-versie.

## 7. Privacy ✅

- Geen analytics, geen account, geen netwerk behalve het downloaden van modellen.
