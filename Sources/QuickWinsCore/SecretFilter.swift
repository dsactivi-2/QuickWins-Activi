import Foundation

/// Ersetzt Zugangsdaten durch `[ENTFERNT]` und lässt den übrigen Text unverändert.
///
/// Im Zweifel verschwindet etwas zu viel: Ein fehlendes Wort im Tagebuch ist harmlos, ein Schlüssel nicht.
/// Was erkannt wird und was nicht, steht in `docs/secret-filter.md`.
public func redact(_ text: String) -> String {
    rules.reduce(text) { text, rule in
        rule.regex.stringByReplacingMatches(
            in: text, range: NSRange(location: 0, length: text.utf16.count),
            withTemplate: rule.template)
    }
}

// Regeln für diese Muster: ICU bricht bei zu tiefem Stapel ohne Fehlermeldung ab, dann bliebe der Rest
// ungefiltert. Unbegrenzt wiederholt werden deshalb nur einzelne Zeichenklassen (`[..]*`), Gruppen haben
// eine Obergrenze. Ein Fehlversuch darf nicht bis zum Textende lesen, sonst wächst die Zeit quadratisch.
private let rules: [(regex: NSRegularExpression, template: String)] = [
    // Zuerst ganze Schlüsselblöcke, solange ihre Kopfzeile noch vollständig ist.
    (privateKeyBlock, "[ENTFERNT]"),
    (urlCredentials, "$1[ENTFERNT]@"),
    (slackWebhook, "$1[ENTFERNT]"),
    (knownKeys, "[ENTFERNT]"),
    (authorization, "$1[ENTFERNT]"),
    (assignment, "$1[ENTFERNT]"),
].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

/// Mit Ende bis zum Ende, ohne Ende (abgeschnittene Ausgabe) alle folgenden Zeilen aus Base64.
private let privateKeyBlock =
    #"-----BEGIN [A-Z0-9 ]{0,40}PRIVATE KEY(?: BLOCK)?-----"#
    + #"(?:[^-]*(?:-(?!----(?:BEGIN|END))[^-]*){0,5000}-----END [A-Z0-9 ]{0,40}PRIVATE KEY(?: BLOCK)?-----"#
    + #"|(?:(?:\\+[nr]|[\s>|+-]){0,20}[A-Za-z0-9+/=]{16}[A-Za-z0-9+/=]*){0,5000})"#

/// `nutzer:passwort@`, auch mit `@` oder `/` im Passwort. Ein Port ist kein Passwort.
/// Ohne Doppelpunkt zählt nur ein langer Wert, `git@` bleibt.
private let urlCredentials =
    #"(://)(?:[^\s/:@"<>]{0,200}:(?!\d{1,5}[/?#])"#
    + #"(?:[^\s/"<>]*|[^\s/"<>]*(?:/(?!/)[^\s/"<>]*){1,5})|[^\s/:@"<>\[\]]{20,300})@"#

private let slackWebhook =
    #"(hooks\.slack\.com/(?:services|workflows|triggers)/)[A-Za-z0-9+/_-]{20}[A-Za-z0-9+/_-]*"#

/// Formate nach den Gitleaks-Regeln v8.30.1 und den Seiten der Anbieter, geprüft am 25.12.2026.
private let knownKeys =
    // Schneller Ausschluss über die ersten zwei Zeichen. Ein neues Format muss auch hier passen.
    #"(?=[sgAbGy1xrwe][ki3KSBCeIQOa/ohwy])(?:"#
    + [
        // Anthropic, OpenAI. Die Ziffer unterscheidet Schlüssel von CSS-Klassen, `\n` davor kommt aus JSON-Text.
        #"sk-(?:(?<![A-Za-z0-9]sk-)|(?<=\\[nrt]sk-)|(?<=%[0-9A-Fa-f]{2}sk-))(?=[A-Za-z_-]{0,60}+[0-9])[A-Za-z0-9_-]{20}[A-Za-z0-9_-]*"#,
        // GitHub
        #"gh[pousr]_[A-Za-z0-9]{20}[A-Za-z0-9]*"#,
        #"github_pat_[A-Za-z0-9_]{20}[A-Za-z0-9_]*"#,
        // AWS
        #"(?:A3T[A-Z0-9]|AKIA|ASIA|ABIA|ACCA)[A-Z2-7]{16}"#,
        #"ABSK[A-Za-z0-9+/]{40}[A-Za-z0-9+/=]*"#,
        #"bedrock-api-key-[A-Za-z0-9+/]{20}[A-Za-z0-9+/=]*"#,
        // Google
        #"AIza[A-Za-z0-9_-]{35}"#,
        #"AQ\.[A-Za-z0-9_-]{30}[A-Za-z0-9_-]*"#,
        #"GOCSPX-[A-Za-z0-9_-]{20}[A-Za-z0-9_-]*"#,
        #"ya29\.[A-Za-z0-9_-]{20}[A-Za-z0-9._-]*"#,
        #"1//0[A-Za-z0-9_-]{30}[A-Za-z0-9_-]*"#,
        // Slack
        #"(?:xoxe\.)?(?:xox[a-z]|xapp|xwfp)-[A-Za-z0-9-]{10}[A-Za-z0-9-]*"#,
        // Stripe
        #"[sr]k_(?:org_)?(?:live|test)_[A-Za-z0-9]{10}[A-Za-z0-9]*"#,
        #"whsec_[A-Za-z0-9+/]{20}[A-Za-z0-9+/=]*"#,
        // JWT, auch abgeschnitten
        #"eyJ[A-Za-z0-9_-]{17}[A-Za-z0-9_-]*(?:\.[A-Za-z0-9_-]*){0,4}"#,
    ].joined(separator: "|") + ")"

/// Buchstabenwort, dem ein weiteres folgt: ein Satz und kein Wert (`Passwort: bitte im Tresor nachsehen`).
private let sentence =
    #"\p{L}{1,40}+,?[ \t]{1,20}\p{L}{1,40}+(?=-\p{L}|[.,;!?)]|\s|$)(?![ \t]{1,20}[:=])"#

/// Mit `Authorization` davor zählt jeder Wert, sonst nur ein langer mit Ziffer.
private let authorization =
    #"(?i)(authorization\\{0,8}["']?[ \t]{0,20}[:=][ \t]{0,20}\\{0,8}["']?(?:(?:bearer|basic|token|bot)[ \t]{1,20}){1,3}"#
    + #"(?!"# + sentence + #")|bearer[ \t]{1,20}(?=[A-Z._~+/-]{0,60}+[0-9])(?=[A-Z0-9._~+/-]{16}))"#
    + #"(?:\[ENTFERNT\])?[^\s"'\\,\[\]]*(?<![ \t])"#

private let assignment =
    #"(?i)("#
    // Name
    + #"(?:p(?:ass(?:wor[dt]|(?<!etc/pass)wd|phrase)|(?<![A-Z]p)(?:wd(?!=/)|w)|rivate[ _-]?key)|_pass|kennwort"#
    + #"|s(?:ecret(?:[ _-]?key)?|igning[ _-]?key)|token|encryption[ _-]?key"#
    + #"|a(?:pi[ _-]?(?:key|schl(?:ü|ue)ssel)|(?:ccess|uth)[ _-]?key))"#
    + #"(?:_(?!(?:count|type|limit|usage|budget|ttl|ur[li]|name|file|path|length|policy)\b)[A-Z0-9_]{1,40}+)?[0-9]{0,4}+"#
    + #"(?:\\{0,8}["'`])?\]?(?:\*\*)?[ \t]{0,20}"#
    // Trennzeichen, davor auch ein Typ wie in `let token: String = "…"`
    + #"(?::[ \t]{0,20}(?!\[ENTFERNT\])[\w.<>?\[\]]{1,40}[ \t]{0,20}=(?!=)|:=|=>|=(?!=)"#
    + #"|:(?![:=])(?!(?:\*\*)?[ \t]{1,20}"# + sentence + #"))"#
    + #"(?:\*\*)?[ \t]{0,20}"#
    // Kein Wert, sondern ein Typ oder leer
    + #"(?!(?:true|false|null|nil|none|undefined|string|str|int|bool|boolean|number|any)(?:[\s,;)\]}?|]|$))"#
    // In Anführungszeichen zählt alles bis zum gleichen Zeichen, sonst alles bis zum Leerraum
    + #"(?:(\\{0,8}["'`])(?!\2))?)"#
    + #"(?:(?<=["'`])[^"'`\\\n]*(?:(?!\2)(?:\\.|["'`])[^"'`\\\n]*){0,1000}(?=\2)"#
    + #"|(?:\[ENTFERNT\]|[^\s"'`&;,.()\[\]{}>\\]|"# + delimiter + #")"#
    + #"[^\s"'`&;,.()\[\]{}>\\]*(?:(?:\[ENTFERNT\]|"# + delimiter
    + #")[^\s"'`&;,.()\[\]{}>\\]*){0,1000})"#

/// Satzzeichen gehören zum Wert, solange danach weder ein Ende noch der nächste Parameter folgt.
private let delimiter =
    #"(?:\[(?!ENTFERNT\])|\\(?!\\{0,8}["'`])|["'`](?!["'`&;,.()\]{}>\\]|\s|$|[\w.-]{1,40}=)"#
    + #"|[&;,.()\]{}>](?![&;,.()\[\]{}>\\]{0,8}(?:["'`]|\s|$|[\w.-]{1,40}=)))"#
