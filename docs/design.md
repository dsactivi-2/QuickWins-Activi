# Design

App und Dashboard sind dasselbe Notizbuch: dunkler Deckel mit roten Ecken und Etikett, kariertes Papier, roter Rand. Uhrzeit und Quelle stehen am Rand, der Eintrag rechts davon, offene Punkte haben ein rotes Kästchen. Der Entwurf ist eigenständig, „Little Wins (Copy)“ wurde dafür nicht geöffnet.

## Wo was definiert ist

| Was | App | Dashboard |
| --- | --- | --- |
| Farben hell und dunkel | `Theme` in `Sources/QuickWinsApp/Theme.swift` | `:root` in `Sources/QuickWinsServer/Dashboard/notizbuch.css` |
| Abstände | `Theme.square`, `Theme.marginWidth` | `--square`, `--margin` |
| Schriften | `Sources/QuickWinsApp/Fonts/` | `Sources/QuickWinsServer/Dashboard/schriften/` |

- Die Farben müssen in beiden Dateien gleich sein. `scripts/test_design.py` prüft das, Fokusrahmen, Dunkelmodus, deutsche Texte und die Kontraste nach WCAG AA (Text mindestens 4,5:1, auch dort, wo er eine Karolinie kreuzt).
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
| Tab, Umschalt-Tab | Suche, Tage, Einträge. Der Eintrag im Fokus rückt ins Bild, von einem langen der Anfang |
| ↑ ↓ | in der Tagesliste den Tag wechseln, auf der Seite blättern (auch Bild auf, Bild ab, Pos1, Ende) |
| Eingabe | Eintrag im Fokus bearbeiten |
| ⌘S, Esc | sichern, abbrechen. Esc leert auch die Suche |

- Ein geänderter Entwurf geht nur nach der Rückfrage „Änderungen verwerfen?“ verloren. Solange das Formular offen ist, tun ⌘N, ⌘W, ⌘Q und der rote Knopf nichts. Leerzeichen am Rand zählen nicht als Änderung.
- Ein Eintrag von Hand gehört zu dem Tag, an dem er angefangen wurde, nicht zu dem, an dem er gesichert wird (Entscheidung vom 25.12.2026).
- Ist das Tagebuch nicht lesbar, entsteht kein neuer Eintrag. „Neuer Eintrag“ tut dann nichts.
- Die Seite baut alle Einträge auf. Eine `LazyVStack` schätzt die Höhe nur und baut den Eintrag im Fokus ab, dann erreicht „Ende“ das Seitenende nicht. Mit 1000 Treffern dauert das 2 bis 4,4 s, mit 10.000 rund 37 s. Mit den echten Daten (#15) braucht es deshalb eine Obergrenze mit „Weitere anzeigen“, auch für Tage mit sehr vielen Einträgen, und eine kurze Verzögerung beim Tippen.

## Schriften

Unverändert aus den Repos der Hersteller, Lizenz SIL Open Font License 1.1. Der Lizenztext liegt jeweils neben den Dateien.

| Schrift | Einsatz | Quelle, Commit |
| --- | --- | --- |
| Playwrite DE Grund | Überschriften | [TypeTogether/Playwrite](https://github.com/TypeTogether/Playwrite), `fbc8d97` |
| Atkinson Hyperlegible Next | Text | [googlefonts/atkinson-hyperlegible-next](https://github.com/googlefonts/atkinson-hyperlegible-next), `7925f50` |

## Bauen ohne Xcode

Ab dem SDK von macOS 27 ist `@State` ein Makro, dessen Plugin nur Xcode mitbringt. Damit `swift test` auch mit den Command Line Tools läuft, nutzt die App dafür `@Observable` und `@StateObject`.
