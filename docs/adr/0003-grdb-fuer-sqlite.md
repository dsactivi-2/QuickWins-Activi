# 0003: GRDB für SQLite

Datum: 25.12.2026. Status: vorgeschlagen, Denis gibt die neue Abhängigkeit mit dem Merge frei.

**Entscheidung:** `Store` nutzt [GRDB](https://github.com/groue/GRDB.swift) ab 7.12.1 (MIT, keine weiteren Pakete) mit dem SQLite des Systems.

**Warum:** GRDB speichert `Entry` über `Codable`, öffnet Schreibtransaktionen von sich aus mit `BEGIN IMMEDIATE` und wartet bei belegter Datei. Genau das brauchen mehrere schreibende Prozesse.

**Verglichen am 25.12.2026** anhand von `Package.swift` und README der jeweiligen Version:

| Möglichkeit | Ergebnis |
| --- | --- |
| GRDB 7.12.1 | gewählt. Nachteil: Linux pflegen dort Beitragende, es wird nicht automatisch getestet |
| SQLite.swift 0.18.0 (MIT) | bringt SQLite für Linux mit, dazu die Pakete CSQLite und SQLCipher.swift. Die Voreinstellung hängt vom Betriebssystem ab, auf dem gebaut wird |
| sqlite-nio 1.13.3 (MIT) | bringt SQLite mit, zieht aber swift-nio und swift-log in App und Kommandozeile |
| C-Schnittstelle von SQLite direkt | kein fremdes Paket, aber eigener Code für Binden, Lesen, Fehler und Transaktionen. Braucht unter Linux dasselbe Systempaket |

**Journal:** Es bleibt beim Rollback-Journal, der Voreinstellung von SQLite. GRDB empfiehlt für mehrere Prozesse WAL, sichert das Öffnen dann aber mit `NSFileCoordinator` ab, den es unter Linux nicht gibt. Ohne WAL ist das Tagebuch im Ruhezustand wirklich eine einzige Datei. Der Preis: Lesen und Schreiben warten kurz aufeinander, höchstens 30 Sekunden, danach meldet `Store` einen Fehler.

**Gelöschter Inhalt:** `secure_delete` überschreibt ihn in der Datei, aber nicht lückenlos. Gemessen blieben bei gemischtem Löschen und Aktualisieren in 6 von 6.090 Fällen Bruchstücke gelöschter Einträge in den rohen Bytes, nach `VACUUM` keine. `Store` führt kein `VACUUM` aus. Ob es dazukommt, entscheidet Denis.

**Folgen:**

- Linux braucht `libsqlite3-dev` zum Bauen und `libsqlite3-0` zum Ausführen. Die CI installiert es, das Server-Abbild muss es später ebenfalls tun.
- Ob GRDB unter Linux läuft, prüft unsere eigene CI bei jedem Pull Request.
- `Store` gibt keine Typen von GRDB nach außen, ein Wechsel bliebe auf eine Datei beschränkt.
