# Architektur

Zielbild. Fertig sind bisher das gemeinsame Modell, der Speicher, der Leser für Claude Code die [Mac-App](#mac-app) und das [Design](design.md) des Dashboards mit Beispieldaten, der Rest entsteht über die Issues.

```mermaid
flowchart LR
  subgraph Mac
    P["Plugins: Claude Code, Codex, Hermes, Pi"] --> C["quickwins (Kommandozeile, MCP)"]
    A["Mac-App (SwiftUI)"] --> K
    C --> K["QuickWinsCore"]
    K --> D[("SQLite")]
  end
  K <-->|"Abgleich, nur wenn eingerichtet"| S
  subgraph Server
    S["QuickWinsServer mit QuickWinsCore"] --> E[("SQLite je Person")]
    W["Dashboard"] --> S
  end
  B["ChatGPT und Claude im Browser"] -->|MCP| S
```

| Ziel | Aufgabe | Läuft auf |
| --- | --- | --- |
| `QuickWinsCore` | Modell, Speicher, Secret-Filter, Transkripte, Zusammenfassung, Abgleich | macOS, Linux |
| `QuickWinsCLI` (`quickwins`) | Kommandozeile, MCP über stdio, Aufträge abarbeiten | macOS, Linux |
| `QuickWinsApp` | Tagebuch als native App | macOS |
| `QuickWinsServer` | Anmeldung, Schnittstelle, Dashboard, MCP über HTTP | Linux |

## Weg eines automatischen Eintrags

1. Die Sitzung endet, der Hook legt nur einen Auftrag ab.
2. Ein eigener Prozess liest das Transkript und macht daraus eine `Session`.
3. Der [Secret-Filter](secret-filter.md) läuft, danach fasst ein Modell zusammen.
4. Die Antwort wird noch einmal gefiltert und gespeichert. Gleiche Sitzung bedeutet gleicher Eintrag. Hast du ihn von Hand geändert oder gelöscht, bleibt er unverändert.

Der Umweg über einen Auftrag ist nötig, weil Claude Code einem Hook aus einem Plugin am Sitzungsende nur 1,5 Sekunden gibt ([Dokumentation](https://code.claude.com/docs/en/hooks), geprüft am 24.12.2026). Ereignisse, Zeitlimits und Sitzungsdaten aller Programme stehen in [`schnittstellen.md`](schnittstellen.md).

## Transkripte lesen

Je Programm gibt es eine Umsetzung von `TranscriptReader`. Sie liefert eine `Session` und daneben die Zahl der übersprungenen Zeilen. Der Inhalt der `Session` ist ungefiltert: Vor dem Speichern, Loggen oder Senden muss alles daraus durch den Secret-Filter, auch der Projektname. Gelesen wird zeilenweise. Zeilen über 16 MiB werden verworfen und mitgezählt. Ab etwa 4 MB je Zeile kann der Speicherbedarf unter macOS fast mit der Dateigröße wachsen, weil das System freigegebenen Speicher zurückhält. Echte Zeilen lagen bei höchstens 1,5 MB.

`ClaudeCodeReader` übernimmt nur Text, den der Nutzer an den Assistenten schreibt, und dessen Antworten:

- **Mit dabei:** Nachrichten, die während der Arbeit eintreffen, und eigene Befehle wie `/pruefen nur die Einheiten`.
- **Nicht dabei:** Tool-Ausgaben, Gedanken, Systemtexte, Zusammenfassungen von Claude Code, Unteragenten, eingebaute Befehle wie `/model` und Shell-Befehle mit `!`.
- **Systemblöcke** wie `<system-reminder>` verschwinden am Anfang einer Nachricht und am Ende, wenn sie dort auf einer eigenen Zeile beginnen. Im Text zitierte Tags bleiben. Beginnt ein Textblock mit einem Systemtag ohne Ende-Tag, entfällt er ganz.
- **Projekt:** Name des Ordners, in dem die Sitzung begann. In einem Git-Worktree, auch in dessen Unterordnern, zählt der Ordner des Hauptrepos.
- **Neue Zeilentypen:** Das Format ist intern und kann sich mit jeder Version ändern. Unbekannte Typen zählen als übersprungen. Steigt die Zahl nach einem Update, muss der Leser angepasst werden.

## Speicher

`Store` öffnet ein Tagebuch, genau eine SQLite-Datei. Mehrere Prozesse dürfen gleichzeitig schreiben, SQLite reiht sie hintereinander ein.

- **Automatik:** `upsert` erkennt den Eintrag an `source` und `sessionID` und fasst von Hand geänderte oder gelöschte Einträge nicht an.
- **Von Hand:** `update` und `delete` setzen `isEditedByHand`. Gelöschte Einträge verlieren ihren Inhalt, die Zeile bleibt als Markierung. Mit `expected` geschieht beides nur, wenn noch die Fassung gespeichert ist, die der Mensch vor sich hatte.
- **Lesen:** `get` und `list` zeigen keine gelöschten Einträge. `changes(since:)` liefert auch sie, sortiert nach Nummer.
- **Rechte:** Die Tagebuchdatei bekommt 0600 (auch beim Öffnen einer vorhandenen Datei), neue Ordner 0700. Schon vorhandene Nebendateien bekommen ebenfalls 0600, Symlinks und Ordner an ihrer Stelle lässt `Store` unberührt. An Dateien, die `Store` ablehnt, ändert QuickWins weder Inhalt noch Rechte. SQLite selbst räumt beim Öffnen aber nach einem Absturz auf: Ein unterbrochener Schreibvorgang wird zurückgenommen, bei Dateien im WAL-Modus werden festgeschriebene Änderungen in die Hauptdatei übernommen. Dabei können sich die Bytes der Datei ändern und Nebendateien (`-journal`, `-wal`, `-shm`) entstehen oder verschwinden. Festgeschriebene Daten bleiben erhalten.
- **Schema:** Ein Tagebuch trägt in `PRAGMA application_id` die feste Kennung `0x5157494E` („QWIN“), die Version steht in `PRAGMA user_version`. `Store` öffnet Dateien mit Kennung, aktueller Version und Tabelle `entry`, eine leere Datei wird zum neuen Tagebuch. Alles andere, auch Dateien mit der Kennung, aber fremdem Inhalt, lehnt `Store` als fremd ab; eine Datei mit der Kennung und neuerer Version meldet eine neuere Version. Wer `Source` erweitert, erhöht die Schemaversion, weil ältere Programme die neue Quelle sonst nicht lesen können.

Die Wahl von GRDB und dem Journal begründet [ADR 0003](adr/0003-grdb-fuer-sqlite.md).

## Mac-App

Kleinste unterstützte Version ist macOS 14, festgelegt in `Package.swift` und in der `Info.plist`.

- **Ein Weg:** Nur der Actor `DiaryFile` spricht mit dem `Store`. Er filtert Projekt, Text und offene Punkte mit `redact`, bevor er schreibt. Lesen, Gruppieren und Suchen laufen abseits des Main Threads.
- **Neues von anderen Programmen:** Jede Sekunde fragt die App `changes(since:)` ab. Fehlt die letzte bekannte Änderung, wurde sie überholt oder der Inhalt ersetzt, etwa aus einem Backup, dann liest sie alles neu. Liegt unter dem Namen eine andere Datei, öffnet sie diese.
- **Gleichzeitige Änderung:** Hat ein anderes Programm den Eintrag geändert oder gelöscht, während er im Formular stand, bleibt dessen Stand. Der eigene Text bleibt im Formular und wird mit dem nächsten „Sichern“ ein neuer Eintrag desselben Tages. Löschen trifft nur die Fassung, die zu sehen war.
- **Fehler:** Ist die Datei weg oder nicht lesbar, zeigt die App eine Meldung mit „Erneut versuchen“. Sie legt für eine verschwundene Datei keinen leeren Ersatz an, solange sie läuft.
- **Paket:** `scripts/app_bauen.py` baut `Tagebuch.app` und zeichnet das Icon aus `Theme.swift`. Die Kennung ist `io.github.dsactivi-2.quickwins-activi`.

## Abgleich

Jede Änderung bekommt eine fortlaufende Nummer, auf dem Gerät und auf dem Server. Übertragen wird alles seit der letzten bekannten Nummer. Bei gleichzeitiger Änderung gilt, was zuerst beim Server ankam, die andere Fassung bleibt als Konfliktkopie. Uhrzeiten entscheiden nie, weil sie falsch gehen können.

## Welche Daten den Mac verlassen

- **Zusammenfassung:** Der gefilterte Sitzungstext geht an den Anbieter des eingestellten Modells.
- **Abgleich:** Einträge gehen an den eigenen Server, aber erst, wenn einer eingerichtet ist.
- Sonst nichts.
