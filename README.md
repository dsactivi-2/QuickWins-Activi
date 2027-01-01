# QuickWins-Activi

Arbeitstagebuch, das sich aus Sitzungen mit Claude Code, Codex, Hermes und Pi selbst füllt. Native Mac-App, dazu ein Dashboard auf dem eigenen Server zum Verwalten und Synchronisieren.

**Stand:** Die Mac-App zeigt, sucht, filtert und ändert die Einträge des Tagebuchs. Dazu stehen Speicher, Secret-Filter, der Leser für Claude Code und die Vorlage des Dashboards. Der Server fehlt noch.

## Mac-App

Gebraucht werden macOS 14 oder neuer und zum Bauen Xcode oder die Command Line Tools mit Swift 6.2 oder neuer.

```sh
python3 scripts/app_bauen.py
open .build/Tagebuch.app
```

- Die App liegt danach in `.build/Tagebuch.app`, läuft auf der Architektur des Macs, auf dem sie gebaut wurde, und lässt sich an jeden Ort kopieren und per Doppelklick starten. Sie ist nicht signiert und nicht zur Weitergabe gedacht.
- Das Tagebuch liegt unter `~/Library/Application Support/quickwins-activi/tagebuch.sqlite`. `QUICKWINS_DB` wählt eine andere Datei. Zum Ausprobieren ohne das echte Tagebuch: `QUICKWINS_DB=/tmp/probe/tagebuch.sqlite swift run QuickWinsApp`.
- Tasten, Ansichten und die Prüfung mit VoiceOver stehen in [Design](docs/design.md).

Die Dashboard-Vorlage liegt unter `Sources/QuickWinsServer/Dashboard/`, `index.html` lässt sich direkt im Browser öffnen.

## Main-Schutz einschalten

Auf dem Mac, im Projektordner. Gebraucht werden `git`, [`gh`](https://cli.github.com) und Claude Code.

```sh
gh auth login
python3 scripts/einrichten.py
```

Code, Labels und Issues sind schon angelegt. Einmal nötig ist das Skript noch für den Main-Schutz, Vorhandenes lässt es unverändert. Es lädt den Code hoch, erstellt Labels, Issues und Verknüpfungen, schaltet den Main-Schutz ein und installiert die Triage-Skill. Es lässt sich wiederholen. `--nur-pruefen` zeigt nur den Backlog.

## Arbeiten

In Claude Code im Projektordner:

| Befehl | Wirkung |
| --- | --- |
| `/backlog 1` | startet je Issue in Backlog 1 einen Agenten, alle parallel |
| `/backlog` | zeigt den Stand aller Backlogs |
| `/mattpocock-skills:triage` | ordnet neue Meldungen ein |

Fertige Issues kommen als Pull Request. Du prüfst und mergst, danach folgt der nächste Backlog.

## Dokumentation

- [Regeln für alle Agenten](CLAUDE.md) und [für den Supervisor](AGENTS.md)
- [Architektur](docs/architektur.md) und [Entscheidungen](docs/adr)
- [Design: Farben, Schriften, Abstände](docs/design.md)
- [Prüfungen und Main-Schutz](docs/ci.md)
- [Glossar](GLOSSARY.md)

## Lizenz

Der Code steht unter der [MIT-Lizenz](LICENSE). Die mitgelieferten Schriften stehen unter der SIL Open Font License 1.1, die Lizenztexte liegen in [App](Sources/QuickWinsApp/Fonts) und [Dashboard](Sources/QuickWinsServer/Dashboard/schriften) neben den Schriftdateien.

Das Activi-Zeichen, das „A“ aus zwei Balken, ist das Logo von Activi und fällt nicht unter die Lizenz dieses Projekts.
