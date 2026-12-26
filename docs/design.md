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

Das „A“ aus zwei Balken steht einfarbig im Akzent neben „Tagebuch“ und im leeren Tagebuch. Es ist reine Zierde und für VoiceOver verborgen. Das App-Icon zeigt es weiß auf dem Dunkelblau des Akzents, `scripts/icon/main.swift` zeichnet es aus `Theme.swift`. Es ist das Logo von Activi und fällt nicht unter die Lizenz dieses Projekts.

## Ansichten

- **App:** Tag, Suche, Eintrag bearbeiten, leeres Tagebuch, Fehler. Die Ansichten kennen nur `DiaryModel`, wie es an das Tagebuch kommt, steht in [Architektur](architektur.md#mac-app).
- **Aufbau der App:** links Zeichen, „Neuer Eintrag“ und Tage mit der Zahl ihrer Einträge, in der Mitte Suche und Einträge, rechts „Noch offen“. Unter dem Titel des Tages stehen Jahr und Anzahlen. Bis 900 Punkte Fensterbreite steht „Noch offen“ unter den Einträgen. Ohne offene Punkte entfällt der Bereich.
- **Filter:** Projekt und Quelle stehen als Nebentext rechts neben der Suche, dieselbe Auswahl im Menü „Filter“. Mit Suchwort oder Filter zeigt die Mitte die Treffer aller Tage. Ein Klick auf einen Tag hebt beides auf.
- **Löschen** steht neben „Bearbeiten“ und fragt immer nach. Die Eingabetaste behält den Eintrag.
- **Obergrenze:** Eine Seite zeigt 50 Einträge, „Weitere anzeigen“ jeweils 50 mehr. Die Suche beginnt 0,2 s nach dem letzten Tastendruck.
- **Formular:** höchstens so hoch wie das Fenster. Wird es enger, etwa durch eine lange Fehlermeldung, lassen sich die Felder blättern. Überschrift und Knöpfe bleiben stehen. Solange das Sichern dauert, steht unten „Wird gesichert …“.
- **Zugangsdaten:** Würde der [Secret-Filter](secret-filter.md) den Text ändern, speichert das erste „Sichern“ noch nicht. Der Text bleibt stehen, darüber steht, wie er gespeichert würde, ohne den erkannten Wert. Erst ein zweites „Sichern“ mit genau diesem Text speichert die gefilterte Fassung.
- **„Noch offen“** zeigt die offenen Punkte der gezeigten Einträge mit ihrem Projekt, bei der Suche die der Treffer. Beim Wechsel des Tages beginnt die Liste wieder oben. Die Kästchen sind nur Anzeige und für VoiceOver und Tastatur nicht da.
- **Fenster:** ohne eigene Titelleiste, die Fensterknöpfe stehen auf der Seitenleiste.
- **Dashboard:** Kopfleiste mit Zeichen und Navigation, darunter der Inhalt. Übersicht, Geräte und Abgleich stehen ab 960 Pixeln Breite in zwei Spalten, erst links von oben nach unten, dann rechts. `index.html`, `eintraege.html`, `geraete.html`, `abgleich.html`, dazu die Zustände `leer.html`, `keine-treffer.html` und `fehler.html`.

## Tastatur in der App

| Taste | Wirkung |
| --- | --- |
| ⌘N, ⌘F | neuer Eintrag, suchen |
| Tab, Umschalt-Tab | Suche, Tage, Einträge, „Weitere anzeigen“. Der Eintrag im Fokus rückt ins Bild, von einem langen der Anfang. Passt „Noch offen“ rechts nicht ganz ins Fenster, folgt es nach den Einträgen und lässt sich wie die Seite blättern |
| ↑ ↓ | in der Tagesliste den Tag wechseln, auf der Seite blättern (auch Bild auf, Bild ab, Pos1, Ende) |
| Eingabe, ⌫ | Eintrag im Fokus bearbeiten, löschen (mit Rückfrage) |
| Eingabe, Leertaste | auf „Weitere anzeigen“: nachladen, der Fokus geht zum ersten neuen Eintrag |
| ⌘D | in einer Rückfrage: verwerfen oder löschen |
| ⌘S, Esc | sichern, abbrechen. Esc leert auch die Suche |

- Ein geänderter Entwurf geht nur nach der Rückfrage „Änderungen verwerfen?“ verloren. Solange das Formular offen ist, tun ⌘N, ⌘W, ⌘Q und der rote Knopf nichts. Leerzeichen am Rand zählen nicht als Änderung.
- Ein Eintrag von Hand gehört zu dem Tag, an dem er angefangen wurde, nicht zu dem, an dem er gesichert wird (Entscheidung vom 25.12.2026).
- Ist das Tagebuch nicht lesbar, entsteht kein neuer Eintrag. „Neuer Eintrag“ tut dann nichts.
- Projekt und Quelle erreicht die Tastatur über das Menü „Filter“ (⌃F2). Mit der Systemeinstellung „Tastaturnavigation“ hält Tab auch an allen Knöpfen.
- Nach dem Löschen geht der Fokus zum nächsten Eintrag.
- Die Seite baut alle gezeigten Einträge auf. Eine `LazyVStack` schätzt die Höhe nur und baut den Eintrag im Fokus ab, dann erreicht „Ende“ das Seitenende nicht.

Gemessen mit 10.000 künstlichen Einträgen an 700 Tagen (Release, Apple Silicon, 26.12.2026): erstes Lesen 76 ms, Nachsehen ohne Änderung 0,3 ms, Suche 42 bis 61 ms, alles abseits des Main Threads. Auf dem Main Thread: Fenster aufbauen 129 ms, Tag wechseln 73 ms, „Weitere anzeigen“ 131 bis 168 ms, Tastendruck in der Suche 13 ms.

## Von Hand prüfen

VoiceOver und „Tastaturnavigation“ lassen sich nicht automatisch prüfen, ohne den Mac umzustellen. Beides dauert zusammen etwa fünf Minuten. Vorher im Terminal in den Ordner dieses Repos wechseln, die App bauen und mit einem eigenen Tagebuch starten:

```sh
python3 scripts/app_bauen.py
open -n --env QUICKWINS_DB=/tmp/probe/tagebuch.sqlite .build/Tagebuch.app
```

1. **VoiceOver** mit ⌘F5 einschalten. ⌘N, das Formular beginnt im Feld „Projekt“. Tab, dann Text in „Was wurde erledigt?“ eingeben, ⌘S. Mit ⌃⌥→ durch die Seite gehen: Projekt, Uhrzeit, Text und Quelle werden vorgelesen. ⌃⌥Leertaste auf „Eintrag zu … löschen“ öffnet die Rückfrage, die Eingabetaste behält den Eintrag.
2. **Fehlermeldung:** ⌘N, Tab, Text eingeben, dann im Terminal `mv /tmp/probe/tagebuch.sqlite /tmp/probe/weg.sqlite` und in der App ⌘S. VoiceOver sagt „Nicht gespeichert: …“, die Meldung steht über den Feldern. Mit `mv /tmp/probe/weg.sqlite /tmp/probe/tagebuch.sqlite` und ⌘S wird gesichert. VoiceOver mit ⌘F5 ausschalten.
3. **Tastaturnavigation** unter Systemeinstellungen, Tastatur einschalten. „a“ in die Suche tippen und mit Tab weitergehen: „Suche leeren“, Projekt, Quelle, „Neuer Eintrag“, „Bearbeiten“ und „Löschen“ bekommen nacheinander einen sichtbaren Rahmen. Danach die Einstellung zurücksetzen.

## Schrift

Figtree in Regular und SemiBold für alles, unverändert aus dem Repo des Herstellers [erikdkennedy/figtree](https://github.com/erikdkennedy/figtree), Commit `032dfa7fe219ef3a02890d6d3add84eacc9aebfe`: `fonts/ttf/` für die App, `fonts/webfonts/` für das Dashboard. Lizenz SIL Open Font License 1.1, der Text liegt als `Figtree-OFL.txt` neben den Dateien.

## Bauen ohne Xcode

Ab dem SDK von macOS 27 ist `@State` ein Makro, dessen Plugin nur Xcode mitbringt. Damit `swift test` auch mit den Command Line Tools läuft, nutzt die App dafür `@Observable` und `@StateObject`.
