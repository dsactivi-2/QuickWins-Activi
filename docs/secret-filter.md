# Secret-Filter

`redact(_:)` in `QuickWinsCore` ersetzt Zugangsdaten durch `[ENTFERNT]`. Der Filter läuft vor der Zusammenfassung und noch einmal vor dem Speichern. Zweimal filtern ändert nichts mehr.

Im Zweifel verschwindet etwas zu viel. Der Filter senkt das Risiko, er garantiert nichts.

## Was erkannt wird

| Art | Beispiele |
| --- | --- |
| Anthropic, OpenAI | `sk-…` mit mindestens 20 weiteren Zeichen und einer Ziffer |
| GitHub | `ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_`, `github_pat_` |
| AWS | Zugriffs-IDs (`AKIA`, `ASIA`, …), Bedrock-Schlüssel. Der geheime Teil nur als Zuweisung |
| Google | `AIza`, `AQ.`, `GOCSPX-`, `ya29.`, `1//0` |
| Slack | `xox?-`, `xapp-`, `xwfp-`, Webhook-Adressen |
| Stripe | `sk_live_`, `rk_live_`, `sk_org_live_`, jeweils auch `test`, dazu `whsec_`. Veröffentlichbare Schlüssel (`pk_`) bleiben |
| JWT | `eyJ…`, auch abgeschnitten |
| Private Schlüssel | PEM- und PGP-Blöcke, auch ohne Ende |
| Header | `Authorization: Bearer`, `Basic` und `Token`, dazu `Bearer` mit langem Wert |
| URLs | `nutzer:passwort@`, langer Wert vor `@` |
| Zuweisungen | `password=`, `API_KEY:`, `"clientSecret": "…"`, `Passwort: …` und ähnliche Namen |

Die Formate stammen aus den Regeln von Gitleaks v8.30.1 und den Seiten der Anbieter, geprüft am 25.12.2026. Google beschreibt das Format `AQ.` nicht selbst, es ist nur durch Berichte von Nutzern belegt.

## Was nicht erkannt wird

- Passwörter ohne Zuweisung: `Das Passwort lautet …`, `--password …`, `curl -u nutzer:…`, `<password>…</password>`, YAML-Blöcke mit `|`
- mehrere Wörter ohne Anführungszeichen: `password: correct horse battery` gilt als Satz und bleibt stehen, bei `password=correct horse` verschwindet nur das erste Wort
- der Rest eines Passworts ohne Anführungszeichen, wenn er wie ein weiterer Parameter aussieht: `password=ab&cd=ef`
- Schlüssel anderer Anbieter ohne Zuweisung, z. B. GitLab, npm oder Hugging Face
- `Authorization` ohne `Bearer`, `Basic` oder `Token`, Cookies
- private Schlüssel ohne Kopfzeile, PuTTY- und age-Schlüssel
- verschlüsselte oder umkodierte Zugangsdaten, z. B. Base64

## Was zu viel verschwindet

Nach Namen wie `Token:` lässt sich ein einzelnes Wort oder eine Zahl nicht von einem Passwort unterscheiden. Aus `Token: 48211` wird deshalb `Token: [ENTFERNT]`.

## Neue Muster

Jedes Muster braucht einen Test mit künstlichem Wert und einen mit ähnlichem harmlosem Text. Testwerte entstehen erst im Test, sonst schlägt Gitleaks an. Neue ungünstige Eingaben gehören in den Zeittest (1 MB unter 2 Sekunden).
