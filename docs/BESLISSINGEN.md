# AI Local — beslissingen vóór de bouw

Doel: een native iOS-app die een taalmodel volledig lokaal draait op een iPhone 14 Pro Max
(A16 Bionic, 6 GB RAM). Minimalistisch, gebruiksvriendelijk, offline.

Mockup: https://claude.ai/artifact/MnXpjLmACywX1TvQK6bpUG

Alle beslissingen zijn bevestigd (KravaSign, iOS 16.5, Nederlands, mockup goedgekeurd).

## 1. Inferentie-engine

| Optie | Voor | Tegen |
|---|---|---|
| **llama.cpp (GGUF) + Metal** | Grootste modelaanbod, volwassen, kant-en-klaar XCFramework, mmap houdt RAM laag, eigen `.gguf` importeren kan | C-API, dunne Swift-wrapper nodig |
| MLX Swift | Snel op Apple-chips, nette Swift-API | Kleiner modelaanbod (mlx-community), zwaarder op geheugen, jonger op iOS |
| Apple Foundation Models | Gratis, ingebouwd | Vereist Apple Intelligence → **werkt niet op 14 Pro Max** |

**Keuze: llama.cpp.** De engine is één afgeschermde klasse (`LlamaEngine`), zodat een andere engine later in te pluggen is.

## 2. Modellen

- Niet in de IPA verpakt (dan is de IPA meerdere GB): downloaden in de app vanaf Hugging Face, of een `.gguf` importeren via Bestanden.
- Kwantisatie Q4_K_M. Op 6 GB RAM zijn modellen tot ~4B parameters haalbaar.
- Startcatalogus: Qwen3 4B (standaard, goed in het Nederlands), Qwen3 1.7B (snel), Gemma 3 4B, Llama 3.2 3B, Phi-4 mini.
- Geheugen: entitlement `com.apple.developer.kernel.increased-memory-limit` toevoegen (blijft bij KravaSign waarschijnlijk niet behouden → zie 6).

## 3. Platform & tech

- Swift + SwiftUI (Swift 5-taalmodus), geen third-party UI-libraries.
- Minimum iOS 16.4 (llama.cpp-framework vereist 16.4; jouw toestel draait 16.5).
- Opslag gesprekken: JSON-bestand in Application Support (SwiftData vereist iOS 17).
- State: `ObservableObject` (geen `@Observable`, dat is iOS 17).
- Xcode-project gegenereerd met **XcodeGen** (`project.yml` in de repo, geen onleesbare `.pbxproj`).
- Markdown in antwoorden: native `AttributedString` (code blocks eenvoudig gestyled).

## 4. Functies v1 (MVP)

1. Eerste start: model kiezen + downloaden (met voortgang, hervatbaar).
2. Chat met live streaming, stopknop, kopiëren, opnieuw genereren, snelheid (tok/s).
3. Gesprekkenlijst met zoeken, swipe om te verwijderen.
4. Modelbeheer: downloaden, wisselen, verwijderen, importeren.
5. Instellingen: systeemprompt, creativiteit (temperature), contextlengte, thema.

**Bewust niet in v1:** spraak, afbeeldingen (multimodaal), iCloud-sync, widgets, Shortcuts. Kandidaten voor v2.

## 5. Design

- Licht/donker volgt het systeem. Systeemfont (SF Pro), zwart/wit + één accent (groen = "lokaal/actief").
- Antwoorden zonder ballon (rustiger lezen), eigen vragen in een grijze ballon.
- Modelkeuze altijd bereikbaar via de chip bovenaan de chat.
- Taal van de UI: Nederlands.

## 6. Bouwen & sideloaden

- Sideload via **KravaSign** (signeerdienst). KravaSign hertekent de IPA met een eigen certificaat; de entitlement voor een hoger geheugenlimiet valt daarbij waarschijnlijk weg.
- Daarom meet de app zelf het toegestane geheugen (`os_proc_available_memory`): modellen die niet passen worden geweigerd met uitleg, en de contextlengte wordt automatisch verlaagd als het krap is.
- Downloads lopen in de app zelf (geen achtergronddaemon) en zijn hervatbaar.
- Elke push bouwt via **GitHub Actions** (macOS-runner): XcodeGen → xcodebuild zonder signing → `ldid` fakesign met entitlements (KravaSign hertekent) → `AI-Local.ipa`.
- Elke build wordt een **GitHub Release** `vX.Y.Z-buildN` met de IPA als bijlage.
- Directe link per versie: `https://github.com/JEckhartt/AI-Local/releases/download/vX.Y.Z-buildN/AI-Local.ipa`
- Altijd de nieuwste: `https://github.com/JEckhartt/AI-Local/releases/latest/download/AI-Local.ipa`
- De repo is publiek, dus de links werken zonder inloggen.

## 7. Privacy

- Geen analytics, geen account, geen netwerk behalve het downloaden van modellen.
