# Schnittstellen der angebundenen Programme

Grundlage für die Plugins und für die Anbindung im Browser. Ergebnis von Issue #11.

**Prüfdatum für alle Aussagen: 25.12.2026.** Kürzel in eckigen Klammern verweisen auf die [Quellen](#quellen). Die geprüfte Version steht in dieser Tabelle und gilt für den ganzen Abschnitt des Programms. Webseiten ohne Versionsnummer gelten in der Fassung vom Prüfdatum.

| Programm | Geprüfte Version |
| --- | --- |
| Claude Code | 2.1.358 |
| Codex CLI | 0.180.0, Quellcode-Tag `rust-v0.180.0` |
| Hermes Agent (NousResearch) | v1.0.8, Commit `a6a7059` |
| Pi (`@earendil-works/pi-coding-agent`) | 1.11.0 |
| ChatGPT und Claude im Browser | Webdienste ohne Version |
| MCP-Spezifikation | 2026-07-28 |

So sind Aussagen gekennzeichnet:

- **Belegt** ist alles mit Quellenkürzel. **[T1]** bis **[T11]** sind eigene [Tests](#eigene-tests).
- **Geschlossen** heißt: aus Belegen gefolgert, nicht direkt nachgewiesen.
- **Offen** steht gesammelt am [Ende](#offen).

## Kurzfassung

| | Ereignis am Sitzungsende | Zeitlimit | Transkriptpfad im Ereignis | MCP im Plugin |
| --- | --- | --- | --- | --- |
| Claude Code | `SessionEnd` | 1,5 s bei Plugins | ja | ja |
| Codex | `SessionEnd` | 1 s, höchstens 3 s | ja, kann `null` sein | ja |
| Hermes | `on_session_finalize` | keins für den Hook, im Gateway wartet Hermes 10 s | nein, nur `session_id` | nur in portablen Paketen |
| Pi | `session_shutdown` | keins, Pi wartet auf den Handler | nein, über `ctx.sessionManager` | ja, über die Erweiterung |
| ChatGPT, Claude im Browser | keins | entfällt | entfällt | eigener MCP-Server über HTTPS |

Das gilt für alle vier Plugins:

- Das Ereignis kann für dieselbe Sitzung **mehrfach** kommen, weil sie danach weitergehen kann. Der Schlüssel für den Eintrag ist die Sitzungs-ID, nicht das Ereignis.
- Das Ereignis kann **ausbleiben** oder verspätet kommen, vor allem bei Hermes als Bot oder Cron-Job und bei Codex ohne Freigabe.
- Der Verarbeiter soll in einer **eigenen Prozesssitzung** starten, also über den Systemaufruf `setsid()`. Für Codex ist das belegt: `&` und `nohup` reichen nicht, sobald das Zeitlimit greift [T4]. Für Claude Code, Hermes und Pi ist es daraus geschlossen und nicht getestet.
- Einen Befehl `setsid` gibt es auf dem geprüften Mac nicht. Das Plugin muss den Systemaufruf selbst auslösen [T4].

## Claude Code

### Plugin, Skills, MCP

- Aufbau: Manifest `.claude-plugin/plugin.json`, Hooks in `hooks/hooks.json`, MCP in `.mcp.json`, Skills in `skills/<name>/SKILL.md` [CC-Plugins].
- `${CLAUDE_PLUGIN_ROOT}` zeigt auf den Installationsordner und wechselt mit jeder Version. Dauerhafte Daten gehören nach `${CLAUDE_PLUGIN_DATA}` [CC-Plugins].
- Prüfen mit `claude plugin validate .`, für eine Sitzung laden mit `--plugin-dir`, installieren mit `claude plugin install <plugin>@<marktplatz>` [CC-Plugins] [CC-Install].

### Sitzungsende

- `SessionEnd` löst beim Beenden, bei `/clear` und beim Wechsel mit interaktivem `/resume` aus [CC-Hooks].
- Felder: `session_id`, `transcript_path`, `cwd`, `hook_event_name`, `reason` (`clear`, `resume`, `logout`, `prompt_input_exit`, `other`) [CC-Hooks].
- Zeitlimit: 1,5 s. Ein `timeout` in einem **Plugin** erhöht das Gesamtbudget nicht. Nur Nutzer können es anheben: mit `timeout` an einem Hook in ihren Einstellungsdateien (bis 60 s) oder über `CLAUDE_CODE_SESSIONEND_HOOKS_TIMEOUT_MS` [CC-Hooks].
- Startet der Hook einen Hintergrundprozess, müssen dessen stdout und stderr umgeleitet sein. Sonst dauert der Hook bis zu 10 s länger [CC-Hooks].

### Sitzungsdaten

- `~/.claude/projects/<projekt>/<session-id>.jsonl`, eine JSON-Zeile je Ereignis. `<projekt>` ist der Arbeitsordner, Sonderzeichen werden zu `-` [CC-Sessions].
- Die Datei wird asynchron geschrieben und kann beim Hook noch unvollständig sein [CC-Hooks].
- Dateien werden nach 30 Tagen gelöscht, einstellbar über `cleanupPeriodDays` [CC-Sessions].

## Codex

### Plugin, Skills, MCP

- Zwei Formate: portabel mit `plugin.json` im Wurzelordner oder kompatibel mit `.codex-plugin/plugin.json`, `.mcp.json`, `skills/` und `hooks/hooks.json` [CX-Build]. Das kompatible Format ist getestet [T1].
- Hooks bekommen `PLUGIN_ROOT` und `PLUGIN_DATA`, dazu `CLAUDE_PLUGIN_ROOT` und `CLAUDE_PLUGIN_DATA` [CX-Hooks].
- Installation: `codex plugin marketplace add <pfad oder owner/repo>`, dann `codex plugin add <plugin>@<marktplatz>`. Entfernen: `codex plugin remove` [CX-Plugins] [T1].
- Ohne Plugin: Skills in `~/.agents/skills` oder `.agents/skills` im Repo [CX-Skills], MCP über `codex mcp add` oder `[mcp_servers.<name>]` in `config.toml` [CX-MCP].
- Grenzen: Die IDE-Erweiterung unterstützt keine Plugins [CX-Plugins]. Plugins mit Hooks sind nicht für das öffentliche Verzeichnis zugelassen [CX-Build].

### Laufen Plugin-Hooks ohne die Desktop-App?

**Ja.** In der reinen CLI liefen `Stop` und `SessionEnd` aus einem Plugin, ohne Desktop-App und ohne Anmeldung [T2] [T3].

Die Quellen widersprechen sich hier: Die Build-Seite nennt Hooks nur für „manually installed Codex desktop plugins“ [CX-Build], die Hooks-Seite beschreibt die Freigabe auch in der CLI [CX-Hooks]. Der Test bestätigt die Hooks-Seite.

### Freigabe durch den Nutzer

- Installieren und Aktivieren gibt Hooks **nicht** frei [CX-Hooks].
- CLI: Beim Start erscheint „Hooks need review“, später geht es über `/hooks`. Desktop: „Review hooks“ oder Settings > Hooks [CX-Hooks]. Der CLI-Dialog ist getestet [T3].
- Die Freigabe steht als `trusted_hash` unter `[hooks.state."…"]` in `config.toml` [T3]. Ändert ein Update den Hook oder ein mitgeliefertes Skript, ist eine neue Freigabe nötig, auch bei gleicher Hook-Definition [CX-Hooks].
- Ohne Freigabe überspringt `codex exec` den Hook **ohne Warnung** [T2].

### Sitzungsende

- `SessionEnd` löst nur für den Hauptthread aus: beim normalen Schließen, beim Archivieren oder Löschen eines offenen Gesprächs und nach Leerlauf ohne verbundenen Client [CX-Hooks].
- **Leerlauf, Quellen widersprechen sich:** Die Doku nennt 30 Minuten [CX-Hooks]. Der Quellcode von 0.180.0 setzt `thread_unload_delay_secs` auf 60 Sekunden [CX-Config]. Im Test lagen genau 60 s dazwischen [T5]. Für 0.180.0 gilt der Code.
- Die Oberfläche im Terminal nutzt standardmäßig einen Hintergrunddienst. `/quit` löst deshalb nicht sofort aus, sondern erst nach dem Leerlauf. Mit `--no-daemon` kommt das Ereignis sofort [T5].
- `/new` löst nicht sofort aus. Mit `--no-daemon` kamen beim Beenden zwei Ereignisse, eines je Sitzung [T6].
- `codex exec resume <id>` behält die Sitzungs-ID und löst erneut aus [T6].
- Felder: `session_id`, `transcript_path` (kann `null` sein), `cwd`, `hook_event_name`, `reason` (immer `other`) [CX-Hooks] [T2]. Die Doku führt `model` als gemeinsames Feld, bei `SessionEnd` fehlt es in Quellcode und Test [CX-Schema] [T2].
- Zeitlimit: 1 s, höchstens 3 s. Höhere Werte kürzt Codex auf 3 s [CX-SessionEnd] [T4].
- `Stop` kommt nach jeder Antwort und ist kein Sitzungsende [CX-Hooks].

### Sitzungsdaten

- `$CODEX_HOME/sessions/JJJJ/MM/TT/rollout-<zeit>-<id>.jsonl`, archiviert unter `archived_sessions/`. `CODEX_HOME` ist standardmäßig `~/.codex` [T10].
- **Ältere Dateien können als `.jsonl.zst` komprimiert sein**, frühestens nach 7 Tagen [CX-Compression] [T10]. Der Reader muss beides lesen.
- Zeilen haben `timestamp`, `type` und `payload`. Wichtige Typen: `session_meta`, `turn_context`, `response_item`, `event_msg` [T10].
- Das Format ist laut Doku keine stabile Schnittstelle [CX-Hooks].

Erfundenes Beispiel:

```json
{"timestamp":"2026-01-01T10:00:00Z","type":"session_meta","payload":{"id":"beispiel-id","cwd":"/pfad/zum/projekt","cli_version":"0.180.0"}}
{"timestamp":"2026-01-01T10:00:05Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"Beispiel"}]}}
```

## Hermes

Gemeint ist der Hermes Agent von NousResearch. `plugin.yaml`, `register(ctx)` und `on_session_finalize` aus Issue #22 gibt es genau dort.

### Plugin, Skills, MCP

- Natives Plugin: `~/.hermes/plugins/<name>/` mit `plugin.yaml` und `__init__.py`, darin `register(ctx)` [HE-Plugins]. `ctx.register_hook(...)` ist getestet [T7], `ctx.register_skill(...)` bringt Skills mit [HE-Dev].
- Installation: `hermes plugins install owner/repo[/pfad]`. Danach ist das Plugin aus, bis `hermes plugins enable <name>` läuft. Entfernen: `hermes plugins remove` [HE-Plugins].
- **MCP:** Ein natives Plugin liefert MCP nicht über sein Manifest. Der Server kommt mit `hermes mcp add` oder unter `mcp_servers` in `config.yaml` dazu [HE-MCP].
- Portable Pakete mit `plugin.json`, `skills/` und `mcp.json` können MCP mitbringen, ersetzen aber native Plugins mit `register(ctx)` nicht [HE-Dev].
- Hooks laufen im Prozess von Hermes selbst. Auch im Terminal ist das ein Hintergrund-Gateway [T7]. `os.getcwd()` ist dort nicht der Projektordner (geschlossen).

### `on_session_end` und `on_session_finalize`

| | `on_session_end` | `on_session_finalize` |
| --- | --- | --- |
| Löst aus | **nach jeder Antwort**, trotz des Namens [HE-Hooks] [T7] | beim Abbau der Sitzung: Beenden, `/new`, `/reset`, Herunterfahren des Gateways [HE-Hooks] [T7], dazu nach Verbindungsabbruch bei CLI [T11], TUI und Desktop [HE-Sessions]. Nicht bei Cron-Jobs [HE-Cron] |
| Felder | `session_id`, `task_id`, `turn_id`, `completed`, `failed`, `interrupted`, `model`, `platform` u. a. [T7] | `session_id` (kann `None` sein), `platform`, je nach Weg `reason`, `old_session_id`, `new_session_id` [HE-Hooks] |
| Zeitlimit | 30 s, einstellbar über `plugins.hook_callback_timeout` [HE-Plugins] | keins für den Hook [HE-Dispatch]. Das Gateway wartet 10 s, beim Zurücksetzen und beim Herunterfahren [HE-Run] [HE-Shutdown] |

Für „ein Eintrag je Sitzung“ passt nur `on_session_finalize`. Es hat aber Lücken:

- **Bots, Leerlauf:** Gespräche im Messenger-Gateway enden weder nach Leerlauf noch am Tageswechsel, nur mit `/new` oder `/reset` [HE-Sessions]. Nach 3600 s Leerlauf (`agent.agent_cache.idle_ttl_secs`), über 128 Agenten (`max_size`) oder bei Speicherdruck (`memory_high_mb`) gibt das Gateway nur den Agenten aus dem Speicher frei [HE-Defaults] [HE-Cache]. Die Sitzung läuft mit gleicher ID weiter [HE-Sessions] [T11].
- **Bots, Wechsel der ID:** Ist der Kontext auch nach dem Komprimieren zu groß, wechselt das Gateway selbst auf eine neue Sitzungs-ID (`compression_exhausted`). `on_session_finalize` ruft es dabei laut Quellcode nicht auf [HE-Persistence] [HE-Automation].
- **Bots, Quellen widersprechen sich:** Laut einem Satz der Doku läuft der Hook auch bei „idle-expiry and cache eviction in the gateway“, laut einem anderen beendet die Verdrängung das Gespräch nicht [HE-Hooks]. Im Quellcode ruft die Verdrängung `on_session_finalize` nicht auf [HE-Cache], im Test mit einer lokalen Sitzung kam nichts [T11]. Für v1.0.8 gilt der Code: Tippt niemand `/new`, kommt das Ereignis im laufenden Betrieb nicht (geschlossen).
- **Zeitgesteuertes Zurücksetzen:** Nur mit dem Zusatz-Plugin `hermes-session-reset-policy`. Die alten Einstellungen `session_reset` ignoriert Hermes selbst [HE-Sessions]. Es setzt erst bei der **nächsten Nachricht** nach Ablauf der Frist zurück und löst dabei `on_session_finalize` für die alte Sitzung aus [HE-ResetPolicy]. Schreibt niemand mehr, kommt also nichts (geschlossen).
- **Cron-Jobs:** Hier kommt `on_session_finalize` nicht. Der Scheduler beendet nur die Zeile in der Datenbank [HE-Cron]. Die Doku sagt dasselbe („don't finalize sessions“), der folgende Satz „the hook still runs“ passt nicht dazu [HE-Hooks].
- **Verbindungsabbruch:** Verschwindet CLI, TUI oder Desktop, ohne die Sitzung zu schließen, kommt das Ereignis erst 300 s später (`sessions.orphan_end_grace_s`, `0` schaltet es ab) mit `reason: ws_orphan_reap` [HE-Sessions] [T11]. Nach einem Neustart des Gateways kommt es frühestens 6 Stunden nach der letzten Aktivität, dann mit `reason: startup_orphan_reap` [HE-Sessions] [HE-Viewer].
- **TUI und Desktop:** Im Standard laufen sie über das Gateway, es gelten die 300 s [HE-Sessions] [HE-Relay]. Nur wenn die Sitzung im eigenen Prozess läuft, zum Beispiel mit `dashboard.sessions: legacy` [HE-Relay], kommt das Ereignis auch nach 6 Stunden Leerlauf ohne Verbindung (`HERMES_TUI_SESSION_TTL_S`) [HE-Reaper] [HE-TUI].
- **Danach geht es weiter:** Die nächste Nachricht öffnet eine so beendete Sitzung mit **gleicher ID** wieder [HE-Sessions] [T11]. Dann kommt das Ereignis erneut.
- **Herunterfahren:** Das Gateway finalisiert nur gerade aktive Agenten [HE-Shutdown]. Im Test löste SIGTERM bei ruhendem Gateway nichts aus [T8].
- **`hermes -z`:** Das Ereignis kommt nicht beim Ende des Befehls, sondern 300 s später als `ws_orphan_reap` [T11]. Endet das Gateway vorher, bleibt es zunächst aus [T8].
- Es gibt weder Transkriptpfad noch Nutzer- oder Chat-ID [HE-Hooks]. Beides muss über `session_id` aus der Datenbank kommen.

### Sitzungsdaten

- SQLite unter `~/.hermes/state.db`, je Profil eine eigene Datei `profiles/<name>/state.db` [HE-Storage].
- `sessions`: `id`, `source`, `user_id`, `chat_id`, `chat_type`, `cwd`, `started_at`, `ended_at`, `end_reason`, `last_activity_at` u. a. `messages`: `session_id`, `role`, `content`, `active` u. a. [HE-Storage]
- Lesen ohne eigenen Datenbankzugriff: `hermes sessions export <datei> --session-id <id> --redact` [HE-Sessions].
- **Mehrere Nutzer:** Die Zuordnung geht über `user_id`, `chat_id` und `source`. Mit `group_sessions_per_user: false` teilen sich mehrere Personen eine Sitzung, dann ist keine eindeutige Zuordnung möglich [HE-Sessions].

## Pi

Gemeint ist der Coding-Agent aus `earendil-works/pi`. `session_shutdown` aus Issue #11 gibt es genau dort.

### Paket, Skills, MCP

- Ein Paket ist ein npm-Paket mit `extensions/` und `skills/`. Das Feld `pi` in `package.json` kennt `extensions`, `skills`, `prompts` und `themes` [PI-Packages].
- Installation: `pi install npm:<paket>`, `git:<repo>@<ref>` oder `./pfad`, dazu `pi list` und `pi remove` [PI-Packages]. Installation aus einem Ordner ist getestet [T9].
- **MCP ist eingebaut.** Server kommen mit `pi mcp add` dazu [PI-MCP]. Das Paketmanifest kennt kein MCP, eine Erweiterung meldet Server mit `pi.registerMcpServer(name, config)` an [PI-MCP].

### `session_shutdown`

| Aktion | `reason` | Folge |
| --- | --- | --- |
| Beenden, auch im Druckmodus `-p` | `quit` | Sitzung zu Ende [T9] |
| `/reload` | `reload` | **gleiche Sitzungs-ID läuft weiter** [T9] |
| `/new` | `new` | neue Sitzung mit neuer ID [T9] |
| `/resume` | `resume` | Wechsel in eine andere Sitzung [PI-Ext] |
| `/fork`, `/clone` | `fork` | neue Datei und neue ID, Kopfzeile nennt `parentSession` [T9] |
| `/tree` | kein Ereignis | Verzweigung in derselben Datei, nur `session_tree` [PI-Ext] |

- Das Ereignis gilt immer der **alten** Sitzung. `targetSessionFile` nennt bei `new`, `resume` und `fork` die nächste Datei [PI-Ext] [T9].
- Für „kein doppelter Eintrag“: bei `reload` nichts ablegen (geschlossen).
- Nach `/fork` und `/clone` enthält die neue Datei die bisherigen Zeilen **mit denselben IDs** [T9]. Der Reader kann übernommene Zeilen daran erkennen und weglassen (geschlossen).
- Daten: Das Ereignis enthält keinen Pfad. Er kommt aus `ctx.sessionManager.getSessionFile()` und ist bei `--no-session` leer, die ID aus `getSessionId()` [PI-Ext] [T9].
- Zeitlimit: keins, Pi wartet auf den Handler. Nur wenn das Terminal verloren geht, bricht Pi nach 5 s ab [PI-Interactive]. Ein langsamer Handler blockiert also das Beenden (geschlossen).

### Sitzungsdaten

- `~/.pi/agent/sessions/--<pfad>--/<zeit>_<id>.jsonl`, Ort änderbar über `--session-dir` oder `PI_CODING_AGENT_SESSION_DIR` [PI-Sessions].
- Die Einträge bilden über `id` und `parentId` einen Baum. Der Reader muss dem aktiven Zweig folgen, sonst landen verworfene Zweige im Eintrag [PI-Format].

Erfundenes Beispiel:

```json
{"type":"session","version":3,"id":"beispiel-id","timestamp":"2026-01-01T10:00:00Z","cwd":"/pfad/zum/projekt"}
{"type":"message","id":"a1","parentId":null,"message":{"role":"user","content":"Beispiel"}}
```

## Zusammenfassung mit `claude -p`

### Aufruf ohne Hooks und ohne Tools

Ein einfaches `claude -p` lädt Hooks, Plugins, MCP-Server und `CLAUDE.md`, auch aus einem Ordner, dem nie vertraut wurde [CC-Headless]. Es gibt zwei Wege, das abzuschalten:

| Schalter | Wirkung | Anmeldung |
| --- | --- | --- |
| `--safe-mode` | schaltet Hooks, Plugins, MCP, Skills und `CLAUDE.md` ab. Teile der Vorgaben einer Organisation bleiben aktiv [CC-CLI] [CC-Debug] | normal, auch mit Abo [CC-CLI] |
| `--bare` | überspringt dasselbe, lässt aber Bash, Lesen und Bearbeiten an [CC-Headless] | **nur API-Schlüssel**, kein Abo-Login [CC-Headless] |

Weitere Schalter [CC-CLI]:

- `--tools ""` schaltet alle eingebauten Tools ab, aber keine MCP-Tools. `--strict-mcp-config` sperrt konfigurierte MCP-Server, lässt aber den eingebauten Server `claude-artifacts` zu. Erst `--disallowedTools "mcp__*"` entfernt alle MCP-Tools.
- `--no-session-persistence` speichert keine Sitzung. So entsteht kein Transkript der Zusammenfassung.
- `--settings '{"disableAllHooks":true}'` schaltet Hooks zusätzlich ab [CC-Hooks].

Vorschlag, aus der Dokumentation geschlossen und **nicht ausgeführt**:

```sh
claude -p --safe-mode --tools "" --strict-mcp-config --disallowedTools "mcp__*" \
  --settings '{"disableAllHooks":true}' --no-session-persistence \
  --output-format json --system-prompt "$ANWEISUNG" < sitzung-gefiltert.txt
```

- Aufruf aus einem leeren Arbeitsordner.
- Trotzdem eine eigene Umgebungsvariable gegen Endlosschleifen setzen. `CLAUDECODE` reicht nicht, weil auch normale Unterprozesse sie bekommen [CC-Env].
- **Anmeldung im Hook:** Ein `claude -p`, das aus einem Hook startet, erbt `CLAUDE_CODE_OAUTH_TOKEN` nicht [CC-Env]. Wer sich nur mit `claude setup-token` angemeldet hat, bekommt dort „Not logged in“ (geschlossen).
- **Risiko:** `--bare` soll künftig Standard für `-p` werden [CC-Headless]. Ein Aufruf mit Abo-Login könnte dann scheitern (geschlossen).

### Abrechnung

- **Mit Abo-Login:** Der Verbrauch zählt gegen die Limits des Abos [CC-Billing]. Eine angekündigte Änderung daran ist seit dem 15.06.2026 ausgesetzt [CC-Billing].
- **Mit API-Schlüssel:** Abrechnung nach Tokens. Ist `ANTHROPIC_API_KEY` gesetzt, benutzt `claude -p` ihn **immer**, auch bei vorhandenem Abo [CC-Auth]. Vor dem Abo-Login kommen außerdem `CLAUDE_CODE_USE_BEDROCK`, `CLAUDE_CODE_USE_VERTEX`, `CLAUDE_CODE_USE_FOUNDRY`, `ANTHROPIC_AUTH_TOKEN` und `apiKeyHelper` [CC-Auth]. Für den Aufruf sollten diese Angaben daher bewusst gesetzt oder entfernt werden (geschlossen).
- **Monatliches API-Guthaben, Quellen widersprechen sich:** Laut Hilfeartikel deckt es bei Max, Ultra und Team auch `claude -p`, wenn der API-Schlüssel der verknüpften Organisation benutzt wird [CC-Billing]. Die Plattform-Doku führt „Claude Code: No“ und „Agent SDK: Yes“ [CC-Credits]. Nicht darauf bauen.
- **Recht:** Andere Entwickler dürfen in ihren Produkten kein claude.ai-Login anbieten und keine Anfragen über Abo-Zugangsdaten ihrer Nutzer leiten. Die Anmeldung im unveränderten Claude Code mit dem eigenen Abo ist erlaubt [CC-Legal]. QuickWins startet das lokal installierte Claude Code des Nutzers. Dass das zulässig ist, ist geschlossen und nicht bestätigt.

## ChatGPT und Claude im Browser

### Welche ChatGPT-Tarife erlauben eigene MCP-Server mit Schreibzugriff?

| Tarif | Developer Mode laut Preisseite [GPT-Pricing] | Laut Hilfeartikel [GPT-Help] |
| --- | --- | --- |
| Free, Go | nein | nicht genannt |
| Plus, Pro | ja (Beta) | nicht genannt |
| Business | ja (Beta) | ja, Schreibzugriff ausdrücklich. Anlegen nur durch Admins und Owner |
| Enterprise, Edu | ja (Beta), Edu nicht einzeln geführt | ja, Schreibzugriff ausdrücklich. Anlegen durch Admins oder freigegebene Mitglieder |

**Bewertung:** Für Business, Enterprise und Edu ist Schreibzugriff belegt. Für Plus und Pro ist der Developer Mode belegt, und die Entwicklerdoku nennt Lese- und Schreib-Tools ohne Einschränkung auf Tarife [GPT-Dev]. Dass Schreiben dort geht, ist geschlossen und muss für #26 einmal echt getestet werden.

- Eigene Server lassen sich nur im Web verbinden, nicht mobil [GPT-Help].
- Einrichtung: ChatGPT > Plugins > Plus > „Add custom MCP server“. Den Developer Mode muss man dafür laut Hilfeartikel nicht mehr einschalten [GPT-Help].
- Schreibende Aufrufe verlangen standardmäßig eine Bestätigung. Tools ohne `readOnlyHint` gelten als schreibend [GPT-Dev].

### Anmeldung

ChatGPT unterstützt OAuth, keine Anmeldung oder beides gemischt [GPT-Dev]. Für persönliche Daten und Schreibzugriff verlangt die Doku eine Anmeldung der Nutzer [GPT-Auth]. Der Server braucht:

- öffentlich erreichbares HTTPS, für ChatGPT alternativ einen Secure MCP Tunnel [GPT-Help]
- `/.well-known/oauth-protected-resource` am MCP-Server und Metadaten am Anmeldeserver [GPT-Auth]
- Authorization Code mit PKCE. `code_challenge_methods_supported` muss `S256` enthalten, sonst lehnt ChatGPT ab [GPT-Auth]
- Client-Registrierung über CIMD (bevorzugt), DCR oder einen festen Client [GPT-Auth]
- den Parameter `resource` in Anfrage und Token. Tokens für andere Dienste muss der Server ablehnen [GPT-Auth] [MCP-Auth]
- Refresh-Tokens, sonst müssen sich Nutzer neu anmelden [GPT-Help]

Anmeldung nur zwischen Maschinen (`client_credentials`) unterstützt ChatGPT nicht [GPT-Auth].

Die aktuelle MCP-Spezifikation ist 2026-07-28 [MCP-Version]. OpenAI verweist für die Anmeldung überwiegend noch auf 2025-11-25 [GPT-Auth].

### Claude im Browser

- Eigene Connectors gibt es in allen Tarifen von Free bis Enterprise, bei Free nur einen. In Team legt sie ein Owner an, in Enterprise auch Personen mit einer eigenen Rolle, die „Manage access to Libraries“ enthält [CL-Connectors].
- Claude verbindet sich aus der Cloud von Anthropic, auch in der Desktop-App. Der Server muss öffentlich auf Port 443 erreichbar sein [CL-Connectors].
- Anmeldung: OAuth mit CIMD, DCR oder eigenem Client und PKCE `S256`. Rücksprungadresse ist `https://claude.ai/api/mcp/auth_callback` [CL-Auth].
- Ein fester API-Schlüssel geht auch, ordnet in Team und Enterprise aber keine einzelnen Personen zu [CL-Auth]. Für #26 passt deshalb nur OAuth (geschlossen).

## Folgen für die Issues

Hier stehen nur Funde, keine Entscheidungen.

| Issue | Fund |
| --- | --- |
| #14 | Der Standard `claude -p` braucht Schalter. `--bare` passt nicht zu Nutzern mit Abo. „Keine Tools“ braucht zusätzlich `--disallowedTools "mcp__*"`. Aus einem Hook gestartet fehlt `CLAUDE_CODE_OAUTH_TOKEN`. |
| #18 | Das Limit von 1,5 s ist bestätigt. Der Verarbeiter braucht umgeleitete Ausgaben und sollte in einer eigenen Prozesssitzung laufen (geschlossen, nur für Codex getestet). Nutzer mit `claude setup-token` sind im Hook nicht angemeldet (geschlossen). |
| #21 | Das Limit ist mit 1 s enger als bei Claude Code, das Plugin darf selbst bis 3 s setzen. `/quit` löst verzögert aus. Ohne Freigabe passiert bei `codex exec` still nichts, im Terminal erscheint ein Dialog. Jedes Update mit geändertem Skript braucht eine neue Freigabe, bis dahin läuft der Hook nicht (geschlossen). Dateien können komprimiert sein. |
| #22 | Bei Dauerbetrieb als Bot kommt `on_session_finalize` nur nach `/new` oder `/reset`, auch nicht nach Leerlauf, und bei Cron-Jobs gar nicht. „Ein Eintrag je Sitzung, auch als Bot“ braucht einen zusätzlichen Auslöser oder eine andere Zusage. Ein solcher Auslöser muss auch den Wechsel der Sitzungs-ID bei zu großem Kontext abdecken, der ohne Ereignis abläuft. Lokale Sitzungen können nach dem Ereignis mit gleicher ID weitergehen, der Eintrag muss dann aktualisiert werden. MCP lässt sich im nativen Plugin nicht mitliefern. |
| #23 | `reload` überspringen, übernommene Zeilen nach `fork` erkennen. |
| #26 | Plus und Pro sind für Schreibzugriff nicht ausdrücklich belegt. Das Issue verlangt die aktuelle MCP-Spezifikation, also 2026-07-28. OpenAI verweist bei der Anmeldung überwiegend auf 2025-11-25. |

## Eigene Tests

Alle Tests liefen am 25.12.2026 unter macOS in einem getrennten Benutzerordner, mit lokalem Ersatz für den Modellserver, ohne Anmeldung und ohne Kosten. Das Testplugin schrieb jedes Ereignis in eine Logdatei.

| Nr. | Befehl | Ergebnis |
| --- | --- | --- |
| T1 | `codex plugin marketplace add <pfad>`, `codex plugin add probe@probe-market` | Installation klappt ohne Desktop-App und Anmeldung |
| T2 | `codex exec "hallo"`, danach mit `--dangerously-bypass-hook-trust` | ohne Freigabe kein Hook und keine Warnung, mit Schalter laufen `Stop` und `SessionEnd` |
| T3 | `codex` im Terminal, „Trust all and continue“ | Dialog erscheint, `trusted_hash` steht in `config.toml`, Hooks laufen |
| T4 | `codex exec` mit Hook, der drei Hintergrundprozesse startet (`&`, `nohup`, eigene Prozesssitzung). Diese entstand mit `/usr/bin/perl -MPOSIX -e 'exit if fork; POSIX::setsid(); exec @ARGV' <befehl>` | Hook rechtzeitig fertig: alle drei laufen weiter. Zeitlimit überschritten: **nur der Prozess mit `setsid()` überlebt**. `timeout: 10` wird mit Warnung auf 3 s gekürzt |
| T5 | `codex`, eine Antwort, `/quit`, mit und ohne `--no-daemon` | mit `--no-daemon` sofort `SessionEnd`, sonst 60 s nach dem Abmelden |
| T6 | `codex exec resume <id>`; `codex --no-daemon`, `/new`, `/quit` | gleiche ID löst erneut aus; zwei Ereignisse erst beim Beenden |
| T7 | `hermes chat`, eine Antwort, `/new`, `/quit` | `on_session_end` nach der Antwort, obwohl die Sitzung weiterlief, `on_session_finalize` nach `/new` (`new_session`) und `/quit` (`cli_close`). Alle Hooks im selben Gateway-Prozess |
| T8 | `hermes -z "hallo"`, nach rund 3 Minuten SIGTERM an das ruhende Gateway | nur `on_session_end`, kein `on_session_finalize`. In `state.db` bleibt `ended_at` leer. Die 300 s aus T11 waren noch nicht um |
| T9 | `pi install <pfad>`, `pi -p "hallo"`, im Terminal `/reload`, `/fork`, `/clone`, `/new`, `/quit` | Gründe wie in der Tabelle. Kopierte Einträge behalten ihre IDs |
| T10 | vorhandene Codex-Sitzungsdateien nach Ort, Endung und Feldnamen gelesen, ohne Inhalte | Aufbau wie beschrieben, ältere Dateien überwiegend `.jsonl.zst` |
| T11 | Hermes mit `agent.agent_cache.idle_ttl_secs: 5`: `hermes -z "hallo"`; `hermes chat`, eine Antwort, rund 5 Minuten Pause, zweite Antwort, Terminal hart beendet; danach `hermes chat --resume <id> -q "drei"` | Das Log meldet die Verdrängung beider Agenten, ohne `on_session_finalize`. Die zweite Antwort lief unter gleicher ID. 300 s nach `-z` und nach dem Abbruch kam `on_session_finalize` mit `ws_orphan_reap`. Die fortgesetzte Sitzung behielt ihre ID und löste sofort erneut aus (`cli_close`) |

## Offen

- **`claude -p`:** Der vorgeschlagene Aufruf ist nicht echt gelaufen, weil das Kosten verursacht. Zu prüfen: kein Hook läuft, keine Tools vorhanden, `--json-schema` zusammen mit `--tools ""`.
- **`--bare` als Standard:** Es ist kein Termin genannt.
- **Recht:** ob QuickWins Claude Code mit dem Abo des Nutzers starten darf, ist nicht ausdrücklich bestätigt.
- **Codex, Desktop-App:** Verhalten von Plugin-Hooks dort nicht selbst getestet.
- **Codex, Komprimierung:** Das zuständige Feature heißt `local_thread_store_compression` und steht in der CLI als „under development“ und aus. Trotzdem gibt es komprimierte Dateien. Was sie auslöst, ist ungeklärt.
- **Codex, Leerlauf:** ob 30 Minuten aus der Doku für Desktop-App oder spätere Versionen gelten, ist ungeklärt.
- **Hermes als Bot:** Verhalten mit echtem Messenger, mehreren Nutzern und Herunterfahren während einer Antwort nur aus Doku und Quellcode. Die Verdrängung nach Leerlauf ist nur mit lokalen Sitzungen getestet.
- **Hermes, weitere Auslöser:** Cron-Jobs, TUI und Desktop, der Wechsel der ID bei zu großem Kontext und das Plugin `hermes-session-reset-policy` sind nur aus dem Quellcode belegt, nicht getestet.
- **Prozesssitzung:** ob der Verarbeiter bei Claude Code, Hermes und Pi eine eigene Prozesssitzung braucht, ist nicht getestet.
- **Hermes, Paket:** ob ein Ordner zugleich natives Plugin und portables Paket sein kann, ist ungeprüft.
- **Pi:** `/resume` und `/tree` nur aus der Doku, nicht getestet.
- **ChatGPT Plus und Pro:** Schreibzugriff nicht ausdrücklich belegt und nicht getestet.
- **Linux:** Alle Tests liefen nur unter macOS. Laut Changelog beendet ein **Self-hosted runner** von Claude Code auf manchen Linux-Rechnern bei überschrittenem Zeitlimit auch die Hintergrundprogramme des Hooks [CC-Changelog]. Ob die normale CLI unter Linux das auch tut, ist offen.

## Quellen

Alle abgerufen am 25.12.2026.

**Claude Code und Claude**

- [CC-Hooks] <https://code.claude.com/docs/en/hooks>
- [CC-Plugins] <https://code.claude.com/docs/en/plugins/components>
- [CC-Install] <https://code.claude.com/docs/en/plugins/install>
- [CC-Sessions] <https://code.claude.com/docs/en/sessions>
- [CC-Headless] <https://code.claude.com/docs/en/headless>
- [CC-CLI] <https://code.claude.com/docs/en/cli-reference>, dazu `claude --help`
- [CC-Debug] <https://code.claude.com/docs/en/debug-your-config>
- [CC-Env] <https://code.claude.com/docs/en/env-vars>
- [CC-Auth] <https://code.claude.com/docs/en/authentication>
- [CC-Legal] <https://code.claude.com/docs/en/legal-and-compliance>
- [CC-Changelog] <https://code.claude.com/docs/en/changelog>
- [CC-Billing] <https://support.claude.com/en/articles/15036540>
- [CC-Credits] <https://platform.claude.com/docs/en/about-claude/api-credits-for-subscribers>
- [CL-Connectors] <https://support.claude.com/en/articles/11175166>
- [CL-Auth] <https://claude.com/docs/connectors/building/authentication>

**Codex und ChatGPT**

- [CX-Hooks] <https://learn.chatgpt.com/docs/hooks>
- [CX-Plugins] <https://learn.chatgpt.com/docs/plugins>
- [CX-Skills] <https://learn.chatgpt.com/docs/build-skills>
- [CX-MCP] <https://learn.chatgpt.com/docs/extend/mcp>
- [CX-Build] <https://developers.openai.com/plugins/build/plugins>
- [CX-SessionEnd] [`hooks/src/events/session_end.rs`](https://github.com/openai/codex/blob/rust-v0.180.0/codex-rs/hooks/src/events/session_end.rs)
- [CX-Schema] [`hooks/src/schema.rs`](https://github.com/openai/codex/blob/rust-v0.180.0/codex-rs/hooks/src/schema.rs)
- [CX-Config] [`core/src/config/mod.rs`](https://github.com/openai/codex/blob/rust-v0.180.0/codex-rs/core/src/config/mod.rs)
- [CX-Compression] [`rollout/src/compression.rs`](https://github.com/openai/codex/blob/rust-v0.180.0/codex-rs/rollout/src/compression.rs)
- [GPT-Help] <https://help.openai.com/en/articles/12584461>
- [GPT-Pricing] <https://chatgpt.com/pricing/>
- [GPT-Dev] <https://developers.openai.com/api/docs/guides/custom-mcp-server>
- [GPT-Auth] <https://developers.openai.com/plugins/build/auth>

**Hermes** (Commit `a6a7059`, v1.0.8)

- [HE-Hooks] [`user-guide/features/hooks.md`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/apps/docs/content/en/user-guide/features/hooks.md)
- [HE-Plugins] [`user-guide/features/plugins.md`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/apps/docs/content/en/user-guide/features/plugins.md)
- [HE-MCP] [`user-guide/features/mcp.md`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/apps/docs/content/en/user-guide/features/mcp.md)
- [HE-Dev] [`developer-guide/plugins/index.md`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/apps/docs/content/en/developer-guide/plugins/index.md)
- [HE-Storage] [`developer-guide/session-storage.md`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/apps/docs/content/en/developer-guide/session-storage.md)
- [HE-Sessions] [`user-guide/sessions.mdx`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/apps/docs/content/en/user-guide/sessions.mdx)
- [HE-Run] [`gateway/run.py`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/gateway/run.py)
- [HE-Shutdown] [`gateway/run_shutdown.py`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/gateway/run_shutdown.py)
- [HE-Cache] [`gateway/run_agent_cache.py`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/gateway/run_agent_cache.py)
- [HE-Defaults] [`hermes_cli/config_defaults.py`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/hermes_cli/config_defaults.py)
- [HE-Dispatch] [`hermes_cli/plugins_dispatch.py`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/hermes_cli/plugins_dispatch.py)
- [HE-Cron] [`cron/scheduler_bookkeeping.py`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/cron/scheduler_bookkeeping.py)
- [HE-Reaper] [`tui_gateway/session_reaper.py`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/tui_gateway/session_reaper.py)
- [HE-TUI] [`tui_gateway/server.py`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/tui_gateway/server.py)
- [HE-Relay] [`hermes_cli/web_server_session_relay.py`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/hermes_cli/web_server_session_relay.py)
- [HE-Viewer] [`gateway/session_viewer_close.py`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/gateway/session_viewer_close.py)
- [HE-Persistence] [`gateway/run_turn_persistence.py`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/gateway/run_turn_persistence.py)
- [HE-Automation] [`gateway/session_automation.py`](https://github.com/NousResearch/hermes-agent/blob/a6a705983d77be85fa50121eb5f7768f4f6c321d/gateway/session_automation.py)
- [HE-ResetPolicy] [`hermes-session-reset-policy` 0.5.0, `__init__.py`](https://github.com/fastfinge/hermes-session-reset-policy/blob/45b94a09f553c4b647036ff844edb10217fc4f99/__init__.py), im Plugin-Katalog von Hermes gelistet

**Pi** (Tag `v1.11.0`)

- [PI-Ext] [`docs/extensions.md`](https://github.com/earendil-works/pi/blob/v1.11.0/packages/coding-agent/docs/extensions.md)
- [PI-MCP] [`docs/mcp.md`](https://github.com/earendil-works/pi/blob/v1.11.0/packages/coding-agent/docs/mcp.md)
- [PI-Packages] [`docs/packages.md`](https://github.com/earendil-works/pi/blob/v1.11.0/packages/coding-agent/docs/packages.md)
- [PI-Sessions] [`docs/sessions.md`](https://github.com/earendil-works/pi/blob/v1.11.0/packages/coding-agent/docs/sessions.md)
- [PI-Format] [`docs/session-format.md`](https://github.com/earendil-works/pi/blob/v1.11.0/packages/coding-agent/docs/session-format.md)
- [PI-Interactive] `dist/modes/interactive/interactive-mode.js` im npm-Paket 1.11.0

**MCP**

- [MCP-Auth] <https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization>
- [MCP-Version] <https://modelcontextprotocol.io/docs/2026-07-28/learn/versioning>
