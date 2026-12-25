# Prüfungen und Main-Schutz

| Job | Prüft |
| --- | --- |
| `swift` | Format und Stil, Bauen ohne Warnungen, Tests unter Linux |
| `macos` | Bauen und Tests unter macOS, auch der SwiftUI-Ansichten (`QuickWinsApp`), dazu ob `Package.resolved` vollständig eingecheckt ist |
| `projekt` | Backlog-Datei, Einrichtungsskript, Farben, Kontraste und Dashboard-Vorlage |
| `secrets` | Gitleaks über die ganze Git-Historie |
| `abhaengigkeiten` | OSV-Scanner: bekannte Schwachstellen in Paketen, auch wöchentlich. Schlägt fehl, wenn `Package.resolved` fehlt |
| `workflows` | actionlint und zizmor: Fehler und Sicherheitslücken in Workflows |
| `ci-ok` | besteht nur, wenn alle anderen bestehen |

Die Tests laufen in der CI nacheinander (`swift test --no-parallel`), weil der Speichertest in `ClaudeCodeReaderTests` den Höchststand des ganzen Prozesses misst und parallel laufende Tests, etwa die SwiftUI-Ansichten, ihn verfälschen.

Dependabot schlägt Aktualisierungen wöchentlich vor.

## Main-Schutz

Das Regelwerk `main-schutz` erlaubt Änderungen nur über einen Pull Request mit grünem `ci-ok`, aktuellem Stand von `main` und erledigten Kommentaren. Löschen und Force-Push sind gesperrt.

- Bei privaten Repos verlangt GitHub dafür Pro oder Team, bei öffentlichen nicht.
- Eine Genehmigung ist nicht Pflicht, weil niemand den eigenen Pull Request genehmigen kann. Die Freigabe ist der Merge durch Denis.
- Agenten arbeiten mit dem GitHub-Zugang von Denis. `.claude/settings.json` lässt Claude Code vor jedem `gh pr merge` fragen. Das ist eine Bremse, keine harte Sperre.

## Bewusst nicht enthalten

- **Pip-Audit:** Es gibt keine Python-Pakete. OSV-Scanner erfüllt die Aufgabe für Swift.
- **CodeQL:** kommt mit dem Issue der Mac-App, weil die Analyse von Swift den Bau unter macOS braucht.
- **KI-Review in GitHub:** kostet je Lauf. Das Review macht der Subagent `reviewer` vor dem Pull Request.

## Lokal ausführen

```sh
swift format lint --strict --recursive Package.swift Sources Tests
swift test
python3 -m unittest discover -s scripts
```

Unter Linux braucht der Bau das Paket `libsqlite3-dev`, siehe [ADR 0003](adr/0003-grdb-fuer-sqlite.md).
