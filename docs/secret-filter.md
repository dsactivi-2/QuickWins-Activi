# Secret-Filter

`redact(_:)` in `QuickWinsCore` ersetzt Zugangsdaten durch `[ENTFERNT]`. Der Filter läuft vor der Zusammenfassung und noch einmal vor dem Speichern. Zweimal filtern ändert nichts mehr.

Im Zweifel verschwindet etwas zu viel. Der Filter senkt das Risiko, er garantiert nichts.

Er liest den Text Byte für Byte statt mit regulären Ausdrücken. `NSRegularExpression` bricht bei langen Eingaben ohne Fehlermeldung ab, dann bliebe der Rest ungefiltert.

## Was erkannt wird

| Art | Beispiele |
| --- | --- |
| Anthropic, OpenAI | `sk-…` mit mindestens 20 weiteren Zeichen und einer Ziffer |
| GitHub | `ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_`, `github_pat_` |
| AWS | Zugriffs-IDs (`AKIA`, `ASIA`, …), Bedrock-Schlüssel. Der geheime Teil nur als Zuweisung |
| Google | `AIza`, `AQ.`, `GOCSPX-`, `ya29.`, `1//0` |
| Slack | `xox?-`, `xapp-`, `xwfp-`, Webhook-Adressen |
| Stripe | `sk_live_`, `rk_live_`, `sk_org_live_`, jeweils auch `test` und `prod`, dazu `whsec_`. Veröffentlichbare Schlüssel (`pk_`) bleiben |
| JWT | `eyJ…`, auch abgeschnitten |
| Private Schlüssel | PEM- und PGP-Blöcke. Ohne Ende auch mit Zeilennummern, Log-Präfix, Kommentarzeichen, Kopfzeilen oder Farbcodes |
| Header | `Authorization: Bearer`, `Basic`, `Token`, `Bot` und `ApiKey`, dazu `Bearer` mit langem Wert |
| URLs | `nutzer:passwort@`, langer Wert vor `@` |
| Zuweisungen | `password=`, `API_KEY:`, `"clientSecret": "…"`, `Passwort: …`, `pass=`, `credentials:`, `STRIPE_KEY=`, `AWS Secret Access Key [None]:` und ähnliche Namen. Dazu jeder Name auf `_KEY`, mit den Ausnahmen unten |
| Befehle | `--password …`, `--token …`, `--api-key …`, `--client-secret …` und ähnliche, auch als Liste `["--token", "…"]` |

**Ausnahmen bei `_KEY`:** Namen auf `PRIMARY_KEY`, `PUBLIC_KEY`, `FOREIGN_KEY`, `CACHE_KEY`, `SORT_KEY`, `PARTITION_KEY`, `UNIQUE_KEY`, `COMPOSITE_KEY`, `RANGE_KEY`, `ROW_KEY`, `OBJECT_KEY`, `INDEX_KEY`, `GROUP_KEY` und `PUBLISHABLE_KEY` behalten ihren Wert, etwa `PRIMARY_KEY=id`. Beginnt der Wert mit mindestens 16 zusammenhängenden Zeichen und enthält Buchstaben und Ziffern, verschwindet er trotzdem, zum Beispiel bei `COSMOS_PRIMARY_KEY=…` von Azure. `MYGROUP_KEY` ist keine Ausnahme.

**Verschachtelte Zuweisungen:** Ein Wert ohne Anführungszeichen kann den nächsten Namen enthalten, etwa in `password: abc,api_key: …`, `secret = {apiKey: "…"}` oder mit ausgeschriebenem `\n` dazwischen. Der Filter sucht deshalb auch innerhalb eines gelöschten Werts weiter und entfernt den Wert des enthaltenen Namens mit.

Farbcodes, JSON-Escapes (`\u003d`) und URL-Kodierung (`%3D`) direkt vor einem Schlüssel stören nicht.

Die Formate stammen aus den Regeln von Gitleaks v8.30.1 und den Seiten der Anbieter, geprüft am 25.12.2026. Google beschreibt das Format `AQ.` nicht selbst, es ist nur durch Berichte von Nutzern belegt.

## Was nicht erkannt wird

- Passwörter ohne Zuweisung: `Das Passwort lautet …`, `curl -u nutzer:passwort`, `-p …`, `-password …` mit einem Strich, `IDENTIFIED BY …`, Tabellen, `<password>…</password>`
- Zuweisungen mit Text zwischen Name und Doppelpunkt: `Passwort (neu): …`, `Passwort für die DB: …`
- Werte nach einem Schalter ohne Anführungszeichen, die mit `-` beginnen, sie gelten als nächster Schalter
- Name und Wert als zwei Argumente: `getenv("API_KEY", "…")`, `define('DB_PASSWORD', '…')`, `gh secret set NAME --body …`, `aws configure set aws_secret_access_key …`
- Aufrufe, Listen und zusammengesetzte Werte: `Token("…")`, `let token: [String] = ["…"]`, `secret = {a: 1, value: "…"}`, `{"password":{"value":"…"}}`, der zweite Teil von `password = "a" + "…"`
- ein geheimer Name in einem Wert, der selbst in den gleichen Anführungszeichen steht: `export TOKEN="$(PGPASSWORD="…" psql)"`, `DB_PASSWORD="${DB_PASSWORD:-"…"}"`. Ebenso, wenn ein schließendes Anführungszeichen fehlt: `password="abc, token="…"`
- `"primaryKey": "…"` und `"secondaryKey": "…"`, auch mit langem Wert
- Schalter und Wert in getrennten Zeilen, auch in mehrzeiligen Listen (`["--token",` und `"…"]` darunter) und YAML-Listen (`- --password` und `- …`), dazu Listen ohne Anführungszeichen: `[--password, …]`
- Namen mit einem Doppelpunkt oder Gleichheitszeichen in der Klammer: `password[a:b]=…`
- kurze Werte und Werte ohne Ziffern oder ohne Buchstaben nach den Ausnahmen bei `_KEY`
- Name und Wert in getrennten Feldern oder Zeilen: `{"name":"DB_PASSWORD","value":"…"}`, YAML mit `name:` und `value:`, YAML-Blöcke mit `|`, Wert erst in der nächsten Zeile
- mehrere Wörter oder Zeilen: Bei `password: correct horse` verschwindet nur das erste Wort, bei einem Text in Anführungszeichen nur die erste Zeile
- der Rest eines Passworts ohne Anführungszeichen, wenn er wie ein weiterer Parameter aussieht: `password=ab&cd=ef`
- Namen mit angehängtem Zusatz oder in der Mehrzahl: `passwordConfirm`, `apiKeyProd`, `tokens`, `AccountKey`, `sessionKey`, `session-key`. Zusätze nach `_` werden erkannt, außer Angaben wie `token_count`, `token_name` oder `password_url`
- kodierte Trennzeichen außer `\u003d` und `\u003a`: `password%3D…`, `password&#61;…`
- `nutzer:passwort@host` ohne `://` davor, Passwörter mit `"`, `<` oder Leerzeichen in einer URL
- in URLs außerdem: ein Token unter 20 Zeichen allein vor `@`, ein Passwort, das mit 1 bis 5 Ziffern und `/`, `?` oder `#` beginnt (sieht aus wie ein Port), und ein `@` im Nutzernamen
- Schlüssel anderer Anbieter ohne Zuweisung, z. B. GitLab (`glpat-`), npm (`npm_`) oder Hugging Face (`hf_`)
- `Authorization` mit anderem Schema und kurzem Wert, `Digest`, AWS-Signaturen, Cookies
- `Bearer` in der Zeile vor dem Wert, `Bearer%20…`
- ein Passwort nach `PWD=`, das mit `/` oder `~/` beginnt, wenn unmittelbar davor oder dahinter nichts auf eine Verbindungszeichenfolge (`UID=…;PWD=…`) hinweist, also auch in `UID=n;HOME=/a;PWD=/…` und `UID=n&&PWD=/…`, nach `$PWD:` mit `/` oder `~` am Anfang, und nach `pwd:` oder `PWD:`, wenn es wie ein üblicher Ordner beginnt (`/Users/`, `/home/`, `/tmp`, …). Dort steht in der Shell der Arbeitsordner. `Pwd=/…`, `pwd=/…` und `MYSQL_PWD=/…` verschwinden
- private Schlüssel ohne Kopfzeile, PuTTY-, SSH2- und age-Schlüssel
- verschlüsselte oder umkodierte Zugangsdaten, z. B. Base64

## Was zu viel verschwindet

**Bewusste Entscheidung vom 25.12.2026:** Nach einem erkannten Namen mit Doppelpunkt oder Gleichheitszeichen verschwindet das nächste Wort immer, auch in einem normalen Satz. Ein Wort lässt sich dort nicht sicher von einem Passwort unterscheiden. Die Regel „normale deutsche Sätze bleiben unverändert“ gilt für dieses eine Wort nicht.

| Vorher | Nachher |
| --- | --- |
| `Passwort: bitte im Tresor nachsehen` | `Passwort: [ENTFERNT] im Tresor nachsehen` |
| `Regel für das Passwort: 12 Zeichen` | `Regel für das Passwort: [ENTFERNT] Zeichen` |
| `Token: 48211` | `Token: [ENTFERNT]` |
| `let token = lexer.next()` | `let token = [ENTFERNT]()` |

**Bewusste Entscheidung vom 25.12.2026:** Dasselbe gilt nach Schaltern wie `--password` oder `--token`: Aus `Nutze --password statt …` wird `Nutze --password [ENTFERNT] …`, auch in einem normalen Satz.

Ebenso verschwindet das Wort nach `Authorization: Bearer`. In `secret = {label: "…"}` verschwindet der Text in den Anführungszeichen auch dann, wenn der innere Name harmlos ist, und in `password: abc,user: name` der Name `user:` mit. Ohne Doppelpunkt oder Gleichheitszeichen bleibt der Satz stehen (`Das Passwort ist geändert`), ebenso leere Werte und Angaben wie `true`, `null` oder `string`.

Legt ein Treffer immer wieder den nächsten frei, hört der Filter nach zwei Durchläufen auf, einzelne Werte zu ersetzen: Dann verschwindet die ganze Zeile, ab dem vierten Durchlauf der ganze Text. Sonst ließe sich die Laufzeit mit einem konstruierten Text beliebig strecken. In 3 Millionen Zufallstexten aus ungünstigen Bausteinen waren höchstens vier Durchläufe nötig, der letzte davon nur zur Kontrolle. Die Stufe „ganzer Text“ wurde dabei nie erreicht, sie ist nur eine Absicherung und hat keinen eigenen Test.

## Neue Muster

Jedes Muster braucht einen Test mit künstlichem Wert und einen mit ähnlichem harmlosem Text. Testwerte entstehen erst im Test, sonst schlägt Gitleaks an. Neue ungünstige Eingaben gehören in den Zeittest `einMegabyteBrauchtNurLineareZeit`.

Ziel auf dem Mac ist 1 MB in unter 2 Sekunden, gemessen am 26.12.2026 im Debug-Build: höchstens 0,5 Sekunden. Der Test sichert das lineare Wachstum: 1 MB darf weniger als das 32-Fache der Rechenzeit von 62,5 KB brauchen (linear etwa 16, quadratisch bis 256). Die 5 Sekunden darin sind nur eine Obergrenze.
