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
| Zuweisungen | `password=`, `API_KEY:`, `"clientSecret": "…"`, `Passwort: …`, `pass=`, `credentials:`, `STRIPE_KEY=`, `AWS Secret Access Key [None]:` und ähnliche Namen. Dazu jeder Name auf `_KEY`, außer üblichen harmlosen wie `PRIMARY_KEY`, `PUBLIC_KEY`, `FOREIGN_KEY`, `CACHE_KEY`, `SORT_KEY` oder `PARTITION_KEY` |
| Befehle | `--password …`, `--token …`, `--api-key …`, `--client-secret …` und ähnliche, auch als Liste `["--token", "…"]` |

Farbcodes, JSON-Escapes (`\u003d`) und URL-Kodierung (`%3D`) direkt vor einem Schlüssel stören nicht.

Die Formate stammen aus den Regeln von Gitleaks v8.30.1 und den Seiten der Anbieter, geprüft am 25.12.2026. Google beschreibt das Format `AQ.` nicht selbst, es ist nur durch Berichte von Nutzern belegt.

## Was nicht erkannt wird

- Passwörter ohne Zuweisung: `Das Passwort lautet …`, `curl -u nutzer:passwort`, `-p …`, `-password …` mit einem Strich, `IDENTIFIED BY …`, Tabellen, `<password>…</password>`
- Zuweisungen mit Text zwischen Name und Doppelpunkt: `Passwort (neu): …`, `Passwort für die DB: …`
- Werte nach einem Schalter ohne Anführungszeichen, die mit `-` beginnen, sie gelten als nächster Schalter
- Name und Wert als zwei Argumente: `getenv("API_KEY", "…")`, `define('DB_PASSWORD', '…')`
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
- ein Passwort nach `PWD=`, das mit `/` oder `~/` beginnt, wenn davor oder dahinter nichts auf eine Verbindungszeichenfolge (`UID=…;PWD=…`) hinweist. `PWD=/…` ist in der Shell der Arbeitsordner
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

Dasselbe gilt für das Wort nach `Authorization: Bearer` und nach Schaltern: Aus `Nutze --token statt …` wird `Nutze --token [ENTFERNT] …`. Ohne Doppelpunkt oder Gleichheitszeichen bleibt der Satz stehen (`Das Passwort ist geändert`), ebenso leere Werte und Angaben wie `true`, `null` oder `string`.

Legt ein Treffer immer wieder den nächsten frei, hört der Filter nach drei Durchläufen auf, einzelne Werte zu ersetzen: Dann verschwindet die ganze Zeile, ab dem fünften Durchlauf der ganze Text. Sonst ließe sich die Laufzeit mit einem konstruierten Text beliebig strecken. In 3 Millionen Zufallstexten waren höchstens drei Durchläufe nötig, der letzte davon nur zur Kontrolle.

## Neue Muster

Jedes Muster braucht einen Test mit künstlichem Wert und einen mit ähnlichem harmlosem Text. Testwerte entstehen erst im Test, sonst schlägt Gitleaks an. Neue ungünstige Eingaben gehören in den Zeittest (1 MB unter 2 Sekunden).
