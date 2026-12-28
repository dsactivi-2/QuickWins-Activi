# QuickWins-Activi

Arbeitstagebuch, das sich aus Sitzungen mit Claude Code, Codex, Hermes und Pi selbst füllt. Native Mac-App, dazu ein Dashboard auf dem eigenen Server zum Verwalten und Synchronisieren.

**Stand:** Projektgerüst, Regeln, Prüfungen und Backlog. Dazu das schlichte Activi-Design für App und Dashboard mit Beispieldaten. Die App ist noch nicht an den Speicher angebunden, der Server fehlt noch.

`swift run QuickWinsApp` öffnet das Beispiel-Tagebuch auf dem Mac. Die Dashboard-Vorlage liegt unter `Sources/QuickWinsServer/Dashboard/`, `index.html` lässt sich direkt im Browser öffnen.

## Sichern und Wiederherstellen

```sh
swift run quickwins backup ~/Documents/tagebuch-sicherung.sqlite
swift run quickwins restore ~/Documents/tagebuch-sicherung.sqlite
swift run quickwins export ~/Documents/tagebuch.md
```

`restore` sichert das vorhandene Tagebuch, bevor es ersetzt wird. Einzelheiten stehen in der [Architektur](docs/architektur.md#sichern-wiederherstellen-export).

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
