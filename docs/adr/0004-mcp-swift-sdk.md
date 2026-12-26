# 0004: Offizielles Swift-SDK für MCP

Datum: 26.12.2026. Status: vorgeschlagen, Denis gibt die neue Abhängigkeit mit dem Merge frei.

**Entscheidung:** `quickwins mcp` nutzt das offizielle [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) in der Reihe 0.12, ab 0.12.1.

**Warum:** Issue #17 verlangt das offizielle SDK. Es übernimmt Aushandeln der Version, JSON-RPC und die Übertragung über Standardein- und -ausgabe.

**Warum nicht 1.0.0:** Die aktuelle Version vom 16.12.2026 verlangt macOS 15. Unser Paket läuft ab macOS 14, die kleinste unterstützte Version legt erst #15 fest. Das SDK nennt 0.12 selbst als letzte Reihe für macOS 13 und 14.

**Verglichen am 26.12.2026** anhand von `Package.swift`, README und `VERSIONING.md` der jeweiligen Version:

| | 0.12.1 (gewählt) | 1.0.0 |
| --- | --- | --- |
| Kleinstes macOS | 13 | 15 |
| Swift | 6.1 | 6.2.3 |
| MCP-Spezifikation | bis 2025-11-25 | bis 2026-07-28, dazu die älteren |
| Stabile Schnittstelle | nein, deshalb nur Patch-Versionen erlaubt | ja |
| Mit einkompiliert | swift-system, swift-log, eventsource (nur macOS) | swift-system, swift-log, swift-crypto, Yams |

**Neue Pakete:**

| Paket | Version | Lizenz | Im Programm |
| --- | --- | --- | --- |
| swift-sdk | 0.12.1 | Apache 2.0, ältere Beiträge MIT | ja |
| swift-system | 1.9.1 | Apache 2.0 | ja |
| swift-log | 1.18.0 | Apache 2.0 | ja |
| eventsource | 1.6.1 | MIT | nur macOS |
| swift-nio | 2.106.1 | Apache 2.0 | nein, wird nur geladen |
| swift-atomics | 1.3.1 | Apache 2.0 | nein, wird nur geladen |
| swift-collections | 1.7.8 | Apache 2.0 | nein, wird nur geladen |

**Folgen:**

- Die App bekommt kein neues Paket einkompiliert, nur `quickwins`.
- Programme mit der neuen Spezifikation 2026-07-28 müssen auf den älteren Verbindungsaufbau zurückfallen. Streicht ein Programm ihn, ist der Wechsel auf 1.x nötig.
- Neue Funktionen kommen nur noch in 1.x. Sobald #15 macOS 15 oder neuer festlegt, sollte der Wechsel folgen. Betroffen ist nur `MCPCommand.swift`.
- 0.12.1 beendet sich am Ende der Eingabe, ohne laufende Anfragen abzuwarten, und vermischt gleichzeitig gesendete große Antworten. `OrderedTransport` gleicht beides aus.
- 0.12.1 liest sehr lange Zeilen langsam und beantwortet unlesbare Nachrichten mit einer zufälligen `id` statt `null`.
- Ob das SDK unter Linux läuft, prüft unsere eigene CI bei jedem Pull Request.
