# 0001: Swift für App, Kern und Server

Datum: 24.12.2026. Status: angenommen, die Nutzung von Swift auch auf dem Server ist ein Vorschlag.

**Entscheidung:** Die Mac-App entsteht nativ in SwiftUI. Dazu kommt ein Dashboard im Browser zum Verwalten und Synchronisieren (Denis, 24.12.2026). Speicher, Filter, Zusammenfassung und Abgleich liegen in `QuickWinsCore` und laufen unter macOS und Linux. Kommandozeile, App und Server nutzen denselben Kern.

**Warum:** SwiftUI läuft nicht auf einem Linux-Server, Swift selbst schon. Ein gemeinsamer Kern vermeidet, Regeln wie Secret-Filter und Abgleich doppelt in zwei Sprachen zu bauen.

**Verworfen:** Python-Kern mit Weboberfläche im Mac-Fenster. Eine Oberfläche weniger, aber keine native App.

**Folgen:** Zwei Oberflächen müssen gepflegt werden. Alles in `QuickWinsCore` muss unter Linux gebaut und getestet werden. Pip-Audit entfällt mangels Python-Paketen, OSV-Scanner prüft die Swift-Pakete.
