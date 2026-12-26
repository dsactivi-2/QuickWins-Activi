# Architektur

Zielbild. Fertig sind bisher das gemeinsame Modell, der Speicher, der Leser für Claude Code, Sichern und Export über die Kommandozeile und das [Design](design.md) von App und Dashboard mit Beispieldaten, der Rest entsteht über die Issues.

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
- **Von Hand:** `update` und `delete` setzen `isEditedByHand`. Gelöschte Einträge verlieren ihren Inhalt, die Zeile bleibt als Markierung.
- **Lesen:** `get` und `list` zeigen keine gelöschten Einträge. `changes(since:)` liefert auch sie, sortiert nach Nummer.
- **Rechte:** Die Tagebuchdatei bekommt 0600 (auch beim Öffnen einer vorhandenen Datei), neue Ordner 0700. Schon vorhandene Nebendateien bekommen ebenfalls 0600, Symlinks und Ordner an ihrer Stelle lässt `Store` unberührt. An Dateien, die `Store` ablehnt, ändert QuickWins weder Inhalt noch Rechte. SQLite selbst räumt beim Öffnen aber nach einem Absturz auf: Ein unterbrochener Schreibvorgang wird zurückgenommen, bei Dateien im WAL-Modus werden festgeschriebene Änderungen in die Hauptdatei übernommen. Dabei können sich die Bytes der Datei ändern und Nebendateien (`-journal`, `-wal`, `-shm`) entstehen oder verschwinden. Festgeschriebene Daten bleiben erhalten.
- **Schema:** Ein Tagebuch trägt in `PRAGMA application_id` die feste Kennung `0x5157494E` („QWIN“), die Version steht in `PRAGMA user_version`. `Store` öffnet Dateien mit Kennung, aktueller Version und Tabelle `entry`, eine leere Datei wird zum neuen Tagebuch. Alles andere, auch Dateien mit der Kennung, aber fremdem Inhalt, lehnt `Store` als fremd ab; eine Datei mit der Kennung und neuerer Version meldet eine neuere Version. Wer `Source` erweitert, erhöht die Schemaversion, weil ältere Programme die neue Quelle sonst nicht lesen können.

Die Wahl von GRDB und dem Journal begründet [ADR 0003](adr/0003-grdb-fuer-sqlite.md).

## Sichern, Wiederherstellen, Export

Das Tagebuch liegt am Ort aus `QUICKWINS_DB`, sonst unter `~/Library/Application Support/quickwins-activi/tagebuch.sqlite` (macOS) oder `$XDG_DATA_HOME/quickwins-activi/tagebuch.sqlite` (Linux, ohne die Variable `~/.local/share`).

- **`quickwins backup <datei>`** kopiert mit der Online-Sicherung von SQLite, prüft die Kopie und hängt eine Prüfsumme an. Andere Programme dürfen dabei schreiben. Die Sicherung ist wieder ein Tagebuch und enthält alles, auch Markierungen gelöschter Einträge und Änderungsnummern.
- **`quickwins restore <datei>`** prüft zuerst Dateigröße, Prüfsumme, Kennung, Schemaversion, Spalten, alle Seiten (`integrity_check`) und jeden Eintrag. Dann sichert es das vorhandene Tagebuch daneben als `<name>-vor-restore-<zeit>-<kennung>.sqlite` und ersetzt den Inhalt in einer Transaktion. Schreibende Programme warten so lange und arbeiten danach mit dem wiederhergestellten Stand weiter. Bricht es ab, stellt SQLite beim nächsten Öffnen den alten Stand her. Fremde SQLite-Dateien, Tagebücher aus einer neueren Version und schreibgeschützte Tagebücher ersetzt es nicht. Ohne Kopie ersetzt es nur, was fehlt oder nachweislich heil und leer ist.
- **Prüfsumme:** 16 Bytes hinter den Seiten von SQLite: `QWINSUM1` und FNV-1a (64 Bit) über alles davor. SQLite übergeht sie beim Lesen. Sie erkennt zufällige Schäden, schützt aber nicht vor Absicht. Wer eine Sicherung als Tagebuch öffnet und hineinschreibt, macht sie damit ungültig. Eine von Hand kopierte Tagebuchdatei hat keine Prüfsumme: `restore` nimmt sie an und warnt, dass Schäden im Text nicht erkennbar sind.
- **Beschädigtes Tagebuch:** `restore` kopiert die Bytes samt Nebendateien. Kann SQLite die Datei nicht öffnen, tauscht es sie danach aus. Programme, die sie noch offen haben, müssen dann neu starten.
- **`quickwins export <datei>`** schreibt je nach Endung JSON (`.json`) oder Markdown (`.md`), neueste Einträge zuerst. Gelöschte Einträge fehlen, sie haben keinen Inhalt mehr. JSON nutzt die Feldnamen von `Entry` und Zeiten in UTC mit Millisekunden, `sessionID` fehlt bei Einträgen ohne Sitzung. In Markdown stehen die Texte als Zitat, damit ein offener Codeblock oder eine Überschrift darin nicht auf andere Einträge wirkt.

Neue Dateien haben von Anfang an 0600. `backup` und `export` überschreiben nichts und folgen keinem Symlink. Angenommen werden nur normale Dateien, keine Ordner oder Pipes.

**Was liegen bleiben kann:** QuickWins löscht die Kopien `-vor-restore-` nie. Sie können Einträge enthalten, die du später gelöscht hast. Wird `restore` hart beendet (`kill -9`, Stromausfall), bleiben versteckte Dateien `.quickwins-unfertig-*` neben dem Tagebuch zurück. Auch sie enthalten Einträge und dürfen gelöscht werden, sobald kein `restore` läuft. Eine Datei mit `-vor-restore-` im Namen ist dagegen immer vollständig. Ein hart beendetes `backup` oder `export` hinterlässt eine unfertige Datei unter dem angegebenen Namen.

## Abgleich

Jede Änderung bekommt eine fortlaufende Nummer, auf dem Gerät und auf dem Server. Übertragen wird alles seit der letzten bekannten Nummer. Bei gleichzeitiger Änderung gilt, was zuerst beim Server ankam, die andere Fassung bleibt als Konfliktkopie. Uhrzeiten entscheiden nie, weil sie falsch gehen können.

## Welche Daten den Mac verlassen

- **Zusammenfassung:** Der gefilterte Sitzungstext geht an den Anbieter des eingestellten Modells.
- **Abgleich:** Einträge gehen an den eigenen Server, aber erst, wenn einer eingerichtet ist.
- Sonst nichts.
