# QuickWins-Activi

Arbeitstagebuch, das sich aus Sitzungen mit Claude Code, Codex, Hermes und Pi selbst füllt. Native Mac-App, dazu ein Dashboard auf dem eigenen Server zum Verwalten und Synchronisieren.

**Stand:** Projektgerüst, Regeln, Prüfungen und Backlog. Die App ist noch nicht gebaut.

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
- [Prüfungen und Main-Schutz](docs/ci.md)
- [Glossar](GLOSSARY.md)
