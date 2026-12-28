# Architektur

Zielbild. Fertig sind bisher das gemeinsame Modell, der Speicher, der Leser für Claude Code, der MCP-Server und das [Design](design.md) von App und Dashboard mit Beispieldaten, der Rest entsteht über die Issues.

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
- **Lesen:** `get`, `list` und `page` zeigen keine gelöschten Einträge. `page` liefert höchstens `limit` Einträge und eine Position zum Weiterblättern. Sie besteht aus Zeit und Kennung des letzten Eintrags, deshalb verschieben neue Einträge nichts. `changes(since:)` liefert auch sie, sortiert nach Nummer.
- **Rechte:** Die Tagebuchdatei bekommt 0600 (auch beim Öffnen einer vorhandenen Datei), neue Ordner 0700. Schon vorhandene Nebendateien bekommen ebenfalls 0600, Symlinks und Ordner an ihrer Stelle lässt `Store` unberührt. An Dateien, die `Store` ablehnt, ändert QuickWins weder Inhalt noch Rechte. SQLite selbst räumt beim Öffnen aber nach einem Absturz auf: Ein unterbrochener Schreibvorgang wird zurückgenommen, bei Dateien im WAL-Modus werden festgeschriebene Änderungen in die Hauptdatei übernommen. Dabei können sich die Bytes der Datei ändern und Nebendateien (`-journal`, `-wal`, `-shm`) entstehen oder verschwinden. Festgeschriebene Daten bleiben erhalten.
- **Schema:** Ein Tagebuch trägt in `PRAGMA application_id` die feste Kennung `0x5157494E` („QWIN“), die Version steht in `PRAGMA user_version`. `Store` öffnet Dateien mit Kennung, aktueller Version und Tabelle `entry`, eine leere Datei wird zum neuen Tagebuch. Alles andere, auch Dateien mit der Kennung, aber fremdem Inhalt, lehnt `Store` als fremd ab; eine Datei mit der Kennung und neuerer Version meldet eine neuere Version. Wer `Source` erweitert, erhöht die Schemaversion, weil ältere Programme die neue Quelle sonst nicht lesen können.

Die Wahl von GRDB und dem Journal begründet [ADR 0003](adr/0003-grdb-fuer-sqlite.md).

## MCP-Server

`quickwins mcp --source <programm>` spricht MCP über Standardein- und -ausgabe. Ein Programm wie Codex startet ihn selbst und beendet ihn, indem es die Eingabe schließt. Noch offene Anfragen werden vorher beantwortet. Kommt 5 Sekunden lang keine Antwort zustande, etwa weil das Programm nicht mehr liest, endet der Server trotzdem und nennt die Zahl der offenen Anfragen auf stderr. Auf stdout steht nur das Protokoll, eine Nachricht nach der anderen. Fehler des Speichers stehen auf stderr, ohne Inhalte. Den Pfad des Tagebuchs erfährt nur stderr, nicht das Modell.

| Tool | Wirkung |
| --- | --- |
| `diary_add` | legt einen neuen Eintrag an: `summary`, dazu wahlweise `open_items` und `project` |
| `diary_list` | zeigt Einträge, neueste zuerst, gefiltert nach `project`, `source`, `from` und `to` |
| `diary_search` | wie `diary_list`, dazu wörtlicher Text in `query` |

- **Nur anlegen:** Ändern und Löschen gibt es nicht. `diary_add` nimmt keine Sitzungs-ID an und erzeugt immer einen neuen Eintrag, auch neben dem automatischen Eintrag derselben Sitzung. So kann ein Agent weder von Hand geänderte noch fremde Einträge überschreiben.
- **Quelle:** Sie kommt aus `--source`, also aus der Einrichtung, nie vom Modell. `manual` ist gesperrt. Ohne `--source` lässt sich nur lesen, das gilt auch für Programme, die in `Source` fehlen.
- **Secret-Filter:** Er läuft über `summary`, `open_items` und `project`, danach erst schreibt `Store`. Beim Lesen filtert der Server dieselben Felder noch einmal, bevor er sie kürzt und an das Modell gibt. Gesucht wird im gespeicherten Text. Steht dort noch ein ungefiltertes Geheimnis, bleibt es in der Antwort verborgen, ein Treffer verrät aber, dass der Suchtext vorkommt. Fehlertexte wiederholen nie die Eingabe.
- **Grenzen:** 4.000 Zeichen für `summary` und `open_items`, 200 für `project` und `query`, höchstens 50 Einträge je Seite, voreingestellt sind 20. Längere Texte aus dem Tagebuch werden in der Antwort gekürzt. Sehr lange Eingabezeilen liest das SDK langsam, die Zeit wächst mit dem Quadrat der Länge: 5 MB brauchten 6 Sekunden, 10 MB 24. Gültige Aufrufe bleiben im Bereich weniger Kilobyte.
- **Weiterblättern:** `next_cursor` als `cursor` übergeben. Fehlt `next_cursor`, ist die Liste zu Ende.

Die Wahl des SDK begründet [ADR 0004](adr/0004-mcp-swift-sdk.md).

## Abgleich

Jede Änderung bekommt eine fortlaufende Nummer, auf dem Gerät und auf dem Server. Übertragen wird alles seit der letzten bekannten Nummer. Bei gleichzeitiger Änderung gilt, was zuerst beim Server ankam, die andere Fassung bleibt als Konfliktkopie. Uhrzeiten entscheiden nie, weil sie falsch gehen können.

## Welche Daten den Mac verlassen

- **Zusammenfassung:** Der gefilterte Sitzungstext geht an den Anbieter des eingestellten Modells.
- **Abgleich:** Einträge gehen an den eigenen Server, aber erst, wenn einer eingerichtet ist.
- **MCP:** Liest ein Agent über `diary_list` oder `diary_search`, gehen die gelieferten Einträge an den Anbieter seines Modells, auch von Hand geschriebene und solche aus anderen Projekten. Dafür genügt es, dass der Server eingerichtet ist: Ohne `--source` kann das Programm nicht schreiben, aber alles lesen. Vor dem Senden läuft der Secret-Filter.
- Sonst nichts.
