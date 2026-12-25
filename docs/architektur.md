# Architektur

Zielbild. Fertig sind bisher das gemeinsame Modell und der Speicher, der Rest entsteht über die Issues.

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
3. Der Secret-Filter läuft, danach fasst ein Modell zusammen.
4. Die Antwort wird noch einmal gefiltert und gespeichert. Gleiche Sitzung bedeutet gleicher Eintrag. Hast du ihn von Hand geändert oder gelöscht, bleibt er unverändert.

Der Umweg über einen Auftrag ist nötig, weil Claude Code einem Hook aus einem Plugin am Sitzungsende nur 1,5 Sekunden gibt ([Dokumentation](https://code.claude.com/docs/en/hooks), geprüft am 24.12.2026).

## Speicher

`Store` öffnet ein Tagebuch, genau eine SQLite-Datei. Mehrere Prozesse dürfen gleichzeitig schreiben, SQLite reiht sie hintereinander ein.

- **Automatik:** `upsert` erkennt den Eintrag an `source` und `sessionID` und fasst von Hand geänderte oder gelöschte Einträge nicht an.
- **Von Hand:** `update` und `delete` setzen `isEditedByHand`. Gelöschte Einträge verlieren ihren Inhalt, die Zeile bleibt als Markierung.
- **Lesen:** `get` und `list` zeigen keine gelöschten Einträge. `changes(since:)` liefert auch sie, sortiert nach Nummer.
- **Rechte:** Die Tagebuchdatei bekommt 0600 (auch beim Öffnen einer vorhandenen Datei), neue Ordner 0700. Schon vorhandene Nebendateien bekommen ebenfalls 0600, Symlinks und Ordner an ihrer Stelle lässt `Store` unberührt. An Dateien, die `Store` ablehnt, ändert QuickWins weder Inhalt noch Rechte. SQLite selbst räumt beim Öffnen aber nach einem Absturz auf: Ein unterbrochener Schreibvorgang wird zurückgenommen, bei Dateien im WAL-Modus werden festgeschriebene Änderungen in die Hauptdatei übernommen. Dabei können sich die Bytes der Datei ändern und Nebendateien (`-journal`, `-wal`, `-shm`) entstehen oder verschwinden. Festgeschriebene Daten bleiben erhalten.
- **Schema:** Ein Tagebuch trägt in `PRAGMA application_id` die feste Kennung `0x5157494E` („QWIN“), die Version steht in `PRAGMA user_version`. Eine Datei mit neuerer Version und SQLite-Dateien ohne diese Kennung lehnt `Store` ab, nur eine leere Datei wird zum neuen Tagebuch. Wer `Source` erweitert, erhöht die Schemaversion, weil ältere Programme die neue Quelle sonst nicht lesen können.

Die Wahl von GRDB und dem Journal begründet [ADR 0003](adr/0003-grdb-fuer-sqlite.md).

## Abgleich

Jede Änderung bekommt eine fortlaufende Nummer, auf dem Gerät und auf dem Server. Übertragen wird alles seit der letzten bekannten Nummer. Bei gleichzeitiger Änderung gilt, was zuerst beim Server ankam, die andere Fassung bleibt als Konfliktkopie. Uhrzeiten entscheiden nie, weil sie falsch gehen können.

## Welche Daten den Mac verlassen

- **Zusammenfassung:** Der gefilterte Sitzungstext geht an den Anbieter des eingestellten Modells.
- **Abgleich:** Einträge gehen an den eigenen Server, aber erst, wenn einer eingerichtet ist.
- Sonst nichts.
