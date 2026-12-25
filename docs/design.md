# Design

App und Dashboard sind dasselbe Notizbuch: dunkler Deckel mit roten Ecken und Etikett, kariertes Papier, roter Rand. Uhrzeit und Quelle stehen am Rand, der Eintrag rechts davon, offene Punkte haben ein rotes Kästchen. Der Entwurf ist eigenständig, „Little Wins (Copy)“ wurde dafür nicht geöffnet.

## Wo was definiert ist

| Was | App | Dashboard |
| --- | --- | --- |
| Farben hell und dunkel | `Theme` in `Sources/QuickWinsApp/Theme.swift` | `:root` in `Sources/QuickWinsServer/Dashboard/notizbuch.css` |
| Abstände | `Theme.square`, `Theme.marginWidth` | `--square`, `--margin` |
| Schriften | `Sources/QuickWinsApp/Fonts/` | `Sources/QuickWinsServer/Dashboard/schriften/` |

- Die Farben müssen in beiden Dateien gleich sein. `scripts/test_design.py` prüft das und die Kontraste nach WCAG AA (Text mindestens 4,5:1, auch dort, wo er eine Karolinie kreuzt).
- Ein Karo misst 20 Punkte. Abstände sind Vielfache davon oder die Hälfte.
- Hell und dunkel folgen dem System.
- Das Dashboard kommt ohne Skripte, ohne Stil im HTML und ohne fremde Server aus. Damit passt es zu einer strengen Content Security Policy.
- Das Ziel `QuickWinsServer` gibt es noch nicht. SwiftPM übergeht den Ordner bis dahin.

## Ansichten

- **App:** Tag, Suche, Eintrag bearbeiten, leeres Tagebuch, Fehler. Die Ansichten kennen nur `DiaryModel`. Woher Einträge kommen, bestimmen dessen `load` und `store`. Das Menü „Beispieldaten“ und `SampleData.swift` entfallen mit der Anbindung an den Speicher.
- **Dashboard:** `index.html`, `eintraege.html`, `geraete.html`, `abgleich.html`, dazu die Zustände `leer.html`, `keine-treffer.html` und `fehler.html`.

## Tastatur in der App

| Taste | Wirkung |
| --- | --- |
| ⌘N, ⌘F | neuer Eintrag, suchen |
| Tab | Suche, Tage, Einträge |
| ↑ ↓ | in der Tagesliste den Tag wechseln, auf der Seite blättern (auch Bild auf, Bild ab, Pos1, Ende) |
| Eingabe | Eintrag im Fokus bearbeiten |
| ⌘S, Esc | sichern, abbrechen. Esc leert auch die Suche |

## Schriften

Unverändert aus den Repos der Hersteller, Lizenz SIL Open Font License 1.1. Der Lizenztext liegt jeweils neben den Dateien.

| Schrift | Einsatz | Quelle, Commit |
| --- | --- | --- |
| Playwrite DE Grund | Überschriften | [TypeTogether/Playwrite](https://github.com/TypeTogether/Playwrite), `fbc8d97` |
| Atkinson Hyperlegible Next | Text | [googlefonts/atkinson-hyperlegible-next](https://github.com/googlefonts/atkinson-hyperlegible-next), `7925f50` |

## Bauen ohne Xcode

Ab dem SDK von macOS 27 ist `@State` ein Makro, dessen Plugin nur Xcode mitbringt. Damit `swift test` auch mit den Command Line Tools läuft, nutzt die App dafür `@Observable` und `@StateObject`.
