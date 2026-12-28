# Secret-Filter

`redact(_:)` in `QuickWinsCore` ersetzt Zugangsdaten durch `[ENTFERNT]`. Der Filter läuft vor der Zusammenfassung und noch einmal vor dem Speichern. Zweimal filtern ändert nichts mehr.

Im Zweifel verschwindet etwas zu viel. Der Filter senkt das Risiko, er garantiert nichts.

Er liest den Text Byte für Byte statt mit regulären Ausdrücken. `NSRegularExpression` bricht bei langen Eingaben ohne Fehlermeldung ab, dann bliebe der Rest ungefiltert.

## Was erkannt wird

| Art | Beispiele |
| --- | --- |
| Anthropic, OpenAI | `sk-…`, genaue Bedingung unten |
| GitHub | `ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_`, `github_pat_` |
| AWS | Zugriffs-IDs (`AKIA`, `ASIA`, …), Bedrock-Schlüssel. Der geheime Teil nur als Zuweisung |
| Google | `AIza`, `AQ.`, `GOCSPX-`, `ya29.`, `1//0` |
| Slack | `xox?-`, `xapp-`, `xwfp-`, Webhook-Adressen |
| Stripe | `sk_live_`, `rk_live_`, `sk_org_live_`, jeweils auch `test` und `prod`, dazu `whsec_`. Veröffentlichbare Schlüssel (`pk_`) bleiben |
| JWT | `eyJ…`, auch abgeschnitten |
| Private Schlüssel | PEM- und PGP-Blöcke, auch ohne BEGIN- oder END-Zeile. Ohne Ende auch mit Zeilennummern, Log-Präfix, Kommentarzeichen, Kopfzeilen oder Farbcodes |
| Header | `Authorization: Bearer`, `Basic`, `Token`, `Bot` und `ApiKey`, dazu `Bearer` mit langem Wert |
| URLs | `nutzer:passwort@`, langer Wert vor `@` |
| Zuweisungen | `password=`, `API_KEY:`, `"clientSecret": "…"`, `Passwort: …`, `pass=`, `credentials:`, `STRIPE_KEY=`, `AWS Secret Access Key [None]:` und ähnliche Namen. Dazu jeder Name auf `_KEY`, mit den Ausnahmen unten |
| Befehle | `--password …`, `--token …`, `--api-key …`, `--client-secret …` und ähnliche, auch als Liste `["--token", "…"]` |

**Ausnahmen bei `_KEY`:** Namen auf `PRIMARY_KEY`, `PUBLIC_KEY`, `FOREIGN_KEY`, `CACHE_KEY`, `SORT_KEY`, `PARTITION_KEY`, `UNIQUE_KEY`, `COMPOSITE_KEY`, `RANGE_KEY`, `ROW_KEY`, `OBJECT_KEY`, `INDEX_KEY`, `GROUP_KEY` und `PUBLISHABLE_KEY` behalten ihren Wert, etwa `PRIMARY_KEY=id`. Beginnt der Wert mit mindestens 16 zusammenhängenden Zeichen und enthält Buchstaben und Ziffern, verschwindet er trotzdem, zum Beispiel bei `COSMOS_PRIMARY_KEY=…` von Azure. `MYGROUP_KEY` ist keine Ausnahme.

**Bedingung bei `sk-`:** Auf `sk-` folgen mindestens 20 Zeichen aus Buchstaben, Ziffern, `-` und `_`, darunter eine Ziffer. Beginnt der Schlüssel mit `sk-ant-` oder steht nach genau 20 dieser Zeichen `T3Blbk`, reicht das. Sonst muss beides gelten:

- Nach `sk-` stehen 16 Zeichen ohne `-` und `_` hintereinander, oder es kommen Groß- und Kleinbuchstaben vor.
- Direkt vor `sk-` steht kein Buchstabe und keine Ziffer, oder der Schlüssel beginnt mit `sk-proj-`, `sk-svcacct-`, `sk-admin-` oder `sk-or-v1-`.

So bleiben Namen wie `sk-toggleable-2-content` stehen.

**Anführungszeichen:** Um Name und Wert zählen neben `"`, `'` und `` ` `` auch „ “ ” ‟ « » und einfach ‚ ‘ ’ ‛ ‹ ›. In typografischen Zeichen verschwindet der Wert samt Zeichen: Aus `Passwort: „zwei Wörter“` wird `Passwort: [ENTFERNT]`. Als schließend gilt jedes Zeichen der gleichen Art (doppelt oder einfach), auf das weder Buchstabe noch Ziffer folgt. Text direkt dahinter ohne Leerzeichen gehört zum Wert.

**Erwähnte Schlüsselblöcke:** Steht zwischen `-----BEGIN PRIVATE KEY-----` und `-----END PRIVATE KEY-----` nur normaler Text, verschwindet nur die Anfangszeile. Der Text bis zum Ende bleibt stehen und wird wie jeder andere gefiltert. Sonst verschwindet der ganze Block samt Text. Normal ist der Text nur, wenn alles davon zutrifft:

- Er besteht aus kleinen, großen und mit einem Großbuchstaben beginnenden Wörtern unter 40 Zeichen und aus reinen Zahlen. `SecretFilter`, `PKCS8` und Commit-Hashes gehören nicht dazu.
- `+`, `/`, `=`, `...` und `…` kommen nicht vor.
- Jede Zeile mit Wörtern enthält ein durchgehend kleingeschriebenes Wort mit mindestens drei Buchstaben. Ab der zweiten Zeile sind es mindestens zwei Wörter.

**Verschachtelte Zuweisungen:** Ein Wert ohne Anführungszeichen kann den nächsten Namen enthalten, etwa in `password: abc,api_key: …`, `secret = {apiKey: "…"}` oder mit ausgeschriebenem `\n` dazwischen, wie in JSON. Der Filter sucht deshalb auch innerhalb eines gelöschten Werts weiter und entfernt den Wert des enthaltenen Namens mit. Das gilt auch, wenn der zweite Name oder Wert ungewöhnlich geschrieben ist: `Token: abc\n„Passwort“: „…“`, `DB_PASSWORD=abc\npassword.value=…`, `credentials: {token: „zwei …“}`. Ähnlich verschwindet ein Geheimnis in einem Wert mit denselben Anführungszeichen, etwa `DB_PASSWORD="$(PGPASSWORD="…" psql)"`, und hinter einem maskierten Anführungszeichen nach `:-` wie `${DB_PASSWORD:-\"…\"}`.

Farbcodes, JSON-Escapes (`\u003d`) und URL-Kodierung (`%3D`) direkt vor einem Schlüssel stören nicht.

Die Formate stammen aus den Regeln von Gitleaks v8.30.1 und den Seiten der Anbieter, geprüft am 25.12.2026. Google beschreibt das Format `AQ.` nicht selbst, es ist nur durch Berichte von Nutzern belegt.

## Was nicht erkannt wird

- Passwörter ohne Zuweisung: `Das Passwort lautet …`, `curl -u nutzer:passwort`, `-p …`, `-password …` mit einem Strich, `IDENTIFIED BY …`, Tabellen, `<password>…</password>`
- Zuweisungen mit Text zwischen Name und Doppelpunkt: `Passwort (neu): …`, `Passwort für die DB: …`
- Werte nach einem Schalter ohne Anführungszeichen, die mit `-` beginnen, sie gelten als nächster Schalter
- Name und Wert als zwei Argumente: `getenv("API_KEY", "…")`, `define('DB_PASSWORD', '…')`, `gh secret set NAME --body …`, `aws configure set aws_secret_access_key …`
- Aufrufe, Listen und zusammengesetzte Werte: `Token("…")`, `let token: [String] = ["…"]`, `secret = {a: 1, value: "…"}`, `{"password":{"value":"…"}}`, der zweite Teil von `password = "a" + "…"`
- der Rest eines gekürzten Schlüssels zwischen Anfangs- und Endzeile, wenn er wie normaler Text aussieht: ein einzelnes kleingeschriebenes Stück ohne Zeilenumbruch (`-----BEGIN PRIVATE KEY----- abcd -----END PRIVATE KEY-----`) oder ein Stück, das wie ein Wort geschrieben ist (`abcd`, `Abcd`, `ABCD`), neben normalem Text in derselben Zeile. Ebenso eine Zeile nur aus Ziffern (`9090`), wenn im Block sonst nur normaler Text steht
- sehr schmale Schlüsselzeilen in einem Block ohne END- oder ohne BEGIN-Zeile: Eine Zeile zählt ab 16 Zeichen mit mindestens einem Zeichen außer Buchstaben oder ab 40 Zeichen mit Groß- und Kleinbuchstaben; eine kurze letzte Zeile nur, wenn die Zeile davor gleich aufgebaut ist. Bei Blöcken ohne BEGIN zählen zusätzlich Zeilen ab 12 Zeichen mit Ziffer und `+`, `/` oder `=`
- typografische Anführungszeichen als Escape (`\u201e`, `&bdquo;`) und ein Doppelpunkt innerhalb der Anführungszeichen des Namens: `„Passwort:“ …`
- verschachtelte gleiche typografische Zeichen: In `password: “mein “altes” geheim7x”` endet der Wert beim inneren `”`, ` geheim7x”` bleibt stehen
- ein Schalter in Anführungszeichen mit einem Wert ohne: `"--password" …`
- Namen in runden, geschweiften oder spitzen Klammern: `(password)=…`, `{password}: …`, `<password>=…`. `$(PWD):/app` und `(token) => …` sind in Code zu häufig
- Nullbreitenzeichen im Namen oder direkt vor den Anführungszeichen des Werts. Zwischen Name und Trennzeichen stören sie nicht. Ebenso ein geschütztes Leerzeichen im Namen: `API Key` mit U+00A0
- andere Zusätze nach einem Punkt: `password.prod=…`. Erkannt werden `password.value=…` und `password-1=…`
- der Rest eines Werts nach einem maskierten Leerzeichen: `password=zwei\ …`
- der Rest eines Werts ohne Anführungszeichen, wenn darin ein Anführungszeichen vor einem Satzzeichen außer `&` steht: `password=ab",…`. So endet in JSON der umgebende Text. Dasselbe gilt für ein maskiertes Zeichen hinter dem schließenden: `password='a'\''…'`
- `"primaryKey": "…"` und `"secondaryKey": "…"`, auch mit langem Wert
- Schalter und Wert in getrennten Zeilen, auch in mehrzeiligen Listen (`["--token",` und `"…"]` darunter) und YAML-Listen (`- --password` und `- …`), dazu Listen ohne Anführungszeichen: `[--password, …]`
- Namen mit einem Doppelpunkt oder Gleichheitszeichen in der Klammer: `password[a:b]=…`
- kurze Werte und Werte ohne Ziffern oder ohne Buchstaben nach den Ausnahmen bei `_KEY`
- Name und Wert in getrennten Feldern oder Zeilen: `{"name":"DB_PASSWORD","value":"…"}`, YAML mit `name:` und `value:`, YAML-Blöcke mit `|`, Wert erst in der nächsten Zeile
- mehrere Wörter oder Zeilen: Bei `password: correct horse` verschwindet nur das erste Wort, bei einem Text in Anführungszeichen nur die erste Zeile. Eine Zeile endet mit LF, CRLF oder CR allein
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

Ebenso verschwindet das Wort nach `Authorization: Bearer`. In `secret = {label: "…"}` verschwindet der Text in den Anführungszeichen auch dann, wenn der innere Name harmlos ist, und in `password: abc,user: name` der Name `user:` mit. Ohne Doppelpunkt oder Gleichheitszeichen bleibt der Satz stehen (`Das Passwort ist geändert`), ebenso leere Werte und Angaben wie `true`, `null` oder `string`. In `curl --pass secret --key file` verliert `--key` auch `file`.

Fehlt das schließende Anführungszeichen, verschwindet der Rest der Zeile: Aus `Token: "offen und mehr` wird `Token: "[ENTFERNT]`. Bei einem typografischen Zeichen wie `„` verschwindet auch das öffnende Zeichen mit; ein `"` statt `“` schließt nicht, aus `Token: „offen und mehr"` wird `Token: [ENTFERNT]`. Auch Leerraum oder Satzzeichen direkt nach `„` ändern daran nichts: `Token: „ geheim7x` wird zu `Token: [ENTFERNT]`. Folgt auf das schließende Zeichen direkt weiterer Text wie in `password='a'"b"` oder `password="a"b`, verschwindet ebenfalls der Rest der Zeile.

Zwischen Anfang und Ende eines erwähnten Schlüsselblocks verschwindet auch normaler Text, sobald dort ein Commit-Hash, ein Pfad, ein Name wie `SecretFilter` oder eine Überschrift aus einem Wort steht (Bedingung oben).

Zwei Suchen lesen jeweils denselben unveränderten Text: eine nur nach den üblichen Schreibweisen, eine zusätzlich nach den ungewöhnlichen (Liste im Code bei `isRare`). Gelöscht wird alles, was mindestens eine der beiden findet. So kann keine der anderen einen Namen wegnehmen. Bleibt danach ein neuer Treffer übrig, beginnt der Filter von vorn.

Auch innerhalb einer Suche kann ein Treffer den nächsten freilegen. Geschieht das immer wieder, ersetzt sie nur in zwei Durchläufen einzelne Werte: Im dritten verschwindet die ganze Zeile, ab dem vierten der ganze Text. Dieselben Stufen gelten für das Von-vorn-Beginnen. Sonst ließe sich die Laufzeit mit einem konstruierten Text beliebig strecken. Die Stufe „ganzer Text“ ist nur eine Absicherung: Nach der Stufe „ganze Zeile“ blieb in über 30 Millionen Zufallstexten aus ungünstigen Bausteinen nie ein Treffer übrig. Ihr Test `abDemViertenDurchlaufVerschwindetDerGanzeText` prüft sie deshalb direkt statt über einen Text.

## Neue Muster

Jedes Muster braucht einen Test mit künstlichem Wert und einen mit ähnlichem harmlosem Text. Testwerte entstehen erst im Test, sonst schlägt Gitleaks an. Neue ungünstige Eingaben gehören in den Zeittest `einMegabyteBrauchtNurLineareZeit`.

Ziel auf dem Mac ist 1 MB in unter 2 Sekunden, gemessen am 26.12.2026 im Debug-Build: höchstens 1,1 Sekunden, während andere Builds liefen. Der Test sichert das lineare Wachstum: 1 MB darf weniger als das 32-Fache der Rechenzeit von 62,5 KB brauchen (linear etwa 16, quadratisch bis 256). Die 5 Sekunden darin sind nur eine Obergrenze.
