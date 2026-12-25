# Architektur

Zielbild. Fertig ist bisher nur das gemeinsame Modell, der Rest entsteht über die Issues.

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

Der Umweg über einen Auftrag ist nötig, weil Claude Code einem Hook aus einem Plugin am Sitzungsende nur 1,5 Sekunden gibt ([Dokumentation](https://code.claude.com/docs/en/hooks), geprüft am 24.12.2026). Ereignisse, Zeitlimits und Sitzungsdaten aller Programme stehen in [`schnittstellen.md`](schnittstellen.md).

## Abgleich

Jede Änderung bekommt eine fortlaufende Nummer, auf dem Gerät und auf dem Server. Übertragen wird alles seit der letzten bekannten Nummer. Bei gleichzeitiger Änderung gilt, was zuerst beim Server ankam, die andere Fassung bleibt als Konfliktkopie. Uhrzeiten entscheiden nie, weil sie falsch gehen können.

## Welche Daten den Mac verlassen

- **Zusammenfassung:** Der gefilterte Sitzungstext geht an den Anbieter des eingestellten Modells.
- **Abgleich:** Einträge gehen an den eigenen Server, aber erst, wenn einer eingerichtet ist.
- Sonst nichts.
