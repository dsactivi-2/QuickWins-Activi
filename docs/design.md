# Design

App und Dashboard sehen aus wie aus einem Guss: Weiß, Grau und ein Dunkelblau, feine Trennlinien, viel Ruhe. Es gibt keine Verläufe, keine Schatten, keine weiteren Farben und keinen Schmuck, auch Fehler stehen in der Farbe der Überschriften. Der Entwurf ist eigenständig, „Little Wins (Copy)“ wurde dafür nicht geöffnet.

## Wo was definiert ist

| Was | App | Dashboard |
| --- | --- | --- |
| Farben hell und dunkel | `Theme` in `Sources/QuickWinsApp/Theme.swift` | `:root` in `Sources/QuickWinsServer/Dashboard/tagebuch.css` |
| Zeichen | `Mark` in `Theme.swift` | als SVG in jeder HTML-Seite |
| Schriften | `Sources/QuickWinsApp/Fonts/` | `Sources/QuickWinsServer/Dashboard/schriften/` |

| Name | Rolle | hell | dunkel |
| --- | --- | --- | --- |
| `page` | Hintergrund | `#FFFFFF` | `#1C1C1C` |
| `side` | Seitenleiste, Kopfleiste | `#F7F7F7` | `#171717` |
| `selected` | gewählter Tag | `#E9E9E9` | `#2B2B2B` |
| `title` | Überschriften, Fehlermeldungen | `#1B1B1B` | `#F2F2F2` |
| `ink` | Text | `#333333` | `#D6D6D6` |
| `soft` | Nebentext, Kästchen | `#666666` | `#A3A3A3` |
| `line` | Trennlinien | `#E6E6E6` | `#333333` |
| `field` | Rahmen der Eingabefelder, Linie unter der Suche | `#8A8A8A` | `#777777` |
| `accent` | Zeichen, Knöpfe, Fokus | `#082959` | `#C3D3EA` |
| `onAccent` | Schrift auf dem Akzent | `#FFFFFF` | `#141414` |

- `scripts/test_design.py` prüft, dass App und Dashboard genau diese Farben nutzen, dazu Zeichen, Schriftdateien, Fokusrahmen, Dunkelmodus, deutsche Texte und die Kontraste nach WCAG AA (Text mindestens 4,5:1, Rahmen der Eingabefelder 3:1).
- Hell und dunkel folgen dem System.
- Das Dashboard kommt ohne Skripte, ohne Stil im HTML und ohne fremde Server aus. Damit passt es zu einer strengen Content Security Policy.
- Das Ziel `QuickWinsServer` gibt es noch nicht. SwiftPM übergeht den Ordner bis dahin.

## Activi-Zeichen

Das „A“ aus zwei Balken steht einfarbig im Akzent neben „Tagebuch“ und im leeren Tagebuch. Es ist reine Zierde und für VoiceOver verborgen. Es ist das Logo von Activi und fällt nicht unter die Lizenz dieses Projekts.

## Ansichten

- **App:** Tag, Suche, Eintrag bearbeiten, leeres Tagebuch, Fehler. Die Ansichten kennen nur `DiaryModel`. Woher Einträge kommen, bestimmen dessen `load` und `store`. Das Menü „Beispieldaten“ und `SampleData.swift` entfallen mit der Anbindung an den Speicher.
- **Aufbau der App:** links Zeichen, „Neuer Eintrag“ und Tage mit der Zahl ihrer Einträge, in der Mitte Suche und Einträge, rechts „Noch offen“. Unter dem Titel des Tages stehen Jahr und Anzahlen. Bis 900 Punkte Fensterbreite steht „Noch offen“ unter den Einträgen. Ohne offene Punkte entfällt der Bereich.
- **„Noch offen“** zeigt die offenen Punkte der gezeigten Einträge mit ihrem Projekt, bei der Suche die der Treffer. Beim Wechsel des Tages beginnt die Liste wieder oben. Die Kästchen sind nur Anzeige und für VoiceOver und Tastatur nicht da.
- **Fenster:** ohne eigene Titelleiste, die Fensterknöpfe stehen auf der Seitenleiste.
- **Dashboard:** Kopfleiste mit Zeichen und Navigation, darunter der Inhalt. Übersicht, Geräte und Abgleich stehen ab 960 Pixeln Breite in zwei Spalten, erst links von oben nach unten, dann rechts. `index.html`, `eintraege.html`, `geraete.html`, `abgleich.html`, dazu die Zustände `leer.html`, `keine-treffer.html` und `fehler.html`.

## Tastatur in der App

| Taste | Wirkung |
| --- | --- |
| ⌘N, ⌘F | neuer Eintrag, suchen |
| Tab, Umschalt-Tab | Suche, Tage, Einträge. Der Eintrag im Fokus rückt ins Bild, von einem langen der Anfang. Passt „Noch offen“ rechts nicht ganz ins Fenster, folgt es nach den Einträgen und lässt sich wie die Seite blättern |
| ↑ ↓ | in der Tagesliste den Tag wechseln, auf der Seite blättern (auch Bild auf, Bild ab, Pos1, Ende) |
| Eingabe | Eintrag im Fokus bearbeiten |
| ⌘S, Esc | sichern, abbrechen. Esc leert auch die Suche |

- Ein geänderter Entwurf geht nur nach der Rückfrage „Änderungen verwerfen?“ verloren. Solange das Formular offen ist, tun ⌘N, ⌘W, ⌘Q und der rote Knopf nichts. Leerzeichen am Rand zählen nicht als Änderung.
- Ein Eintrag von Hand gehört zu dem Tag, an dem er angefangen wurde, nicht zu dem, an dem er gesichert wird (Entscheidung vom 25.12.2026).
- Ist das Tagebuch nicht lesbar, entsteht kein neuer Eintrag. „Neuer Eintrag“ tut dann nichts.
- Die Seite baut alle Einträge auf. Eine `LazyVStack` schätzt die Höhe nur und baut den Eintrag im Fokus ab, dann erreicht „Ende“ das Seitenende nicht. Mit 1000 Treffern dauert das 2 bis 4,4 s, mit 10.000 rund 37 s. Mit den echten Daten (#15) braucht es deshalb eine Obergrenze mit „Weitere anzeigen“, auch für Tage mit sehr vielen Einträgen, und eine kurze Verzögerung beim Tippen.

## Schrift

Figtree in Regular und SemiBold für alles, unverändert aus dem Repo des Herstellers [erikdkennedy/figtree](https://github.com/erikdkennedy/figtree), Commit `032dfa7fe219ef3a02890d6d3add84eacc9aebfe`: `fonts/ttf/` für die App, `fonts/webfonts/` für das Dashboard. Lizenz SIL Open Font License 1.1, der Text liegt als `Figtree-OFL.txt` neben den Dateien.

## Bauen ohne Xcode

Ab dem SDK von macOS 27 ist `@State` ein Makro, dessen Plugin nur Xcode mitbringt. Damit `swift test` auch mit den Command Line Tools läuft, nutzt die App dafür `@Observable` und `@StateObject`.
