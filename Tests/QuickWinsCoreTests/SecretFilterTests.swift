import Foundation
import Testing

@testable import QuickWinsCore

// Alle Werte sind künstlich und entstehen erst zur Laufzeit. So steht im Quelltext nichts,
// was Gitleaks oder die Secret-Prüfung von GitHub für echt halten könnte.

private let removed = "[ENTFERNT]"

private func fake(_ length: Int, _ alphabet: String = "aB3dE6gH9") -> String {
    String(String(repeating: alphabet, count: length / alphabet.count + 1).prefix(length))
}

private func pem(_ marker: String, _ kind: String) -> String {
    "-----" + marker + " " + kind + "-----"
}

private let privateKey = "PRIVATE" + " KEY"

/// Je Zeile ein Schlüssel in Teilen.
private let secrets: [[String]] = [
    // Anthropic
    ["sk-", "ant-api03-", fake(95)],
    ["sk-", "ant-admin01-", fake(95)],
    ["sk-", "ant-oat01-", fake(95)],
    // OpenAI
    ["sk-", "proj-", fake(74), "_", fake(73), "-x"],
    ["sk-", "svcacct-", fake(120)],
    ["sk-", fake(48)],
    // GitHub
    ["ghp", "_", fake(36)],
    ["gho", "_", fake(36)],
    ["ghu", "_", fake(36)],
    ["ghs", "_", fake(36)],
    ["ghr", "_", fake(76)],
    ["github", "_pat_", fake(22), "_", fake(59)],
    // AWS
    ["AKIA", fake(16, "Q2W3E4R5")],
    ["ASIA", fake(16, "Q2W3E4R5")],
    ["ABSK", fake(120), "=="],
    ["bedrock-", "api-key-", fake(200), "="],
    // Google
    ["AIza", fake(35)],
    ["AQ", ".Ab8", fake(47)],
    ["GOCSPX", "-", fake(28)],
    ["ya29", ".", fake(120)],
    ["1//0", fake(60)],
    // Slack
    ["xoxb", "-", fake(12, "123"), "-", fake(24)],
    ["xoxp", "-", fake(12, "123"), "-", fake(32)],
    ["xapp", "-1-A", fake(10), "-", fake(64)],
    ["xoxe", ".xoxp-1-", fake(160)],
    ["xwfp", "-", fake(40)],
    // Stripe
    ["sk", "_live_", fake(99)],
    ["rk", "_test_", fake(24)],
    ["sk", "_org_live_", fake(40)],
    ["whsec", "_", fake(32)],
    // JWT, vollständig und abgeschnitten
    ["eyJ", fake(33), ".eyJ", fake(60), ".", fake(43)],
    ["eyJ", fake(33), ".eyJ", fake(20)],
]

@Test(arguments: secrets.map { $0.joined() })
func bekannteSchluesselVerschwinden(_ secret: String) {
    #expect(redact("Vorher \(secret) nachher.") == "Vorher \(removed) nachher.")
    #expect(redact(secret) == removed)
    // Schlüssel in JSON-Text stehen oft direkt hinter einem ausgeschriebenen \n.
    #expect(redact("Ausgabe:\\n\(secret)\\nfertig") == "Ausgabe:\\n\(removed)\\nfertig")
}

@Test(arguments: [
    "sk-ant ist der Anfang eines Anthropic-Schlüssels",
    "class=\"sk-folding-cube-animation-container\"",
    "task-1234567890-abcdefghijklmnop-qrstuv",
    "ghp_ steht für ein klassisches Token",
    "github_pat_ gilt für feine Rechte",
    "AKIA ist der Anfang einer AWS-ID, AKIAKURZ ist keine",
    "ABSK und bedrock-api-key- sind nur Anfänge",
    "AIza war das alte Format, AQ. ist das neue",
    "FAQ.html#abschnitt",
    "GOCSPX- und ya29. ohne Rest",
    "1//0 ist kein gültiger Bruch",
    "xoxb- und xapp- sind Slack-Anfänge",
    "https://hooks.slack.com/services/ ohne Kennung",
    "sk_live_ und rk_test_ sind Stripe-Anfänge",
    "disk_test_1 lief durch, whsec_ fehlt",
    "eyJ ist der Anfang eines JWT",
])
func aehnlicherTextOhneSchluesselBleibt(_ text: String) {
    #expect(redact(text) == text)
}

@Test func slackWebhookVerliertNurDieKennung() {
    let id = "T" + fake(10) + "/B" + fake(10) + "/" + fake(24)
    #expect(
        redact("https://hooks.slack.com/services/\(id) aufgerufen")
            == "https://hooks.slack.com/services/\(removed) aufgerufen")
}

@Test(arguments: ["", "RSA ", "EC ", "OPENSSH ", "ENCRYPTED "])
func privateSchluesselbloeckeVerschwinden(_ kind: String) {
    let begin = pem("BEGIN", kind + privateKey)
    let end = pem("END", kind + privateKey)
    let lines = Array(repeating: fake(64), count: 25)
    for separator in ["\n", "\r\n", "\\n", "\n-", "\n    12\t"] {
        let block = ([begin] + lines + [end]).joined(separator: separator)
        #expect(redact("a\n\(block)\nb") == "a\n\(removed)\nb")
        #expect(redact("KEY=\"\(block)\"") == "KEY=\"\(removed)\"")
    }
    // Ohne Ende, etwa weil die Ausgabe abgeschnitten wurde.
    let cut = ([begin] + lines).joined(separator: "\n")
    #expect(redact("a\n\(cut)\n\nDanach.") == "a\n\(removed)\n\nDanach.")
    #expect(redact("\(cut)\n\(cut)") == "\(removed)\n\(removed)")
}

@Test func pgpBlockUndKopfzeilenVerschwinden() {
    let pgp =
        pem("BEGIN", "PGP " + privateKey + " BLOCK") + "\n\n" + fake(64) + "\n=" + fake(4) + "\n"
        + pem("END", "PGP " + privateKey + " BLOCK")
    #expect(redact(pgp) == removed)
    let old =
        pem("BEGIN", "RSA " + privateKey) + "\nProc-Type: 4,ENCRYPTED\nDEK-Info: AES-128-CBC,00\n\n"
        + fake(64) + "\n" + pem("END", "RSA " + privateKey)
    #expect(redact(old) == removed)
}

@Test func oeffentlicheSchluesselBloeckeBleiben() {
    for kind in ["PUBLIC KEY", "CERTIFICATE"] {
        let block = [pem("BEGIN", kind), fake(64), pem("END", kind)].joined(separator: "\n")
        #expect(redact(block) == block)
    }
    #expect(
        redact("Der private Schlüssel beginnt mit BEGIN.")
            == "Der private Schlüssel beginnt mit BEGIN.")
}

@Test func bearerHeaderVerlierenNurDenWert() {
    let value = fake(40)
    let letters = fake(12, "abcdef")
    #expect(redact("Authorization: Bearer \(value)") == "Authorization: Bearer \(removed)")
    #expect(redact("authorization: bearer \(letters)") == "authorization: bearer \(removed)")
    #expect(
        redact("curl -H 'Authorization: Basic \(value)==' x")
            == "curl -H 'Authorization: Basic \(removed)' x")
    #expect(
        redact("{\"Authorization\": \"Bearer \(value)\"}")
            == "{\"Authorization\": \"Bearer \(removed)\"}")
    #expect(redact("mit Bearer \(value) gesendet") == "mit Bearer \(removed) gesendet")
}

@Test(arguments: [
    "Der Bearer-Header fehlt noch.",
    "Bearer authentication is required for this endpoint",
    "Bearer Authentifizierungsverfahren dokumentiert",
    "Authorization: Bearer fehlt in der Anfrage",
])
func textUeberBearerBleibt(_ text: String) {
    #expect(redact(text) == text)
}

@Test func zugangsdatenInURLsVerschwinden() {
    let value = fake(12)
    for scheme in ["https", "postgres", "redis", "mongodb+srv", "amqp"] {
        #expect(
            redact("\(scheme)://nutzer:\(value)@host.example:5432/db?x=1")
                == "\(scheme)://\(removed)@host.example:5432/db?x=1")
    }
    #expect(redact("redis://:\(value)@host") == "redis://\(removed)@host")
    #expect(redact("db://u:a@\(value)@host/x") == "db://\(removed)@host/x")
    #expect(redact("db://u:a/\(value)@host/x") == "db://\(removed)@host/x")
    #expect(redact("db://u:12345@host/x") == "db://\(removed)@host/x")
    #expect(redact("https://\(fake(32))@host/x.git") == "https://\(removed)@host/x.git")
}

@Test(arguments: [
    "https://example.org/pfad?seite=2#teil",
    "http://localhost:8080/@vite/client",
    "https://example.org:443/@nutzer/beitrag",
    "ssh://git@github.com/dsactivi-2/QuickWins-Activi.git",
    "git@github.com:dsactivi-2/QuickWins-Activi.git",
    "https://nutzer@dev.azure.com/projekt",
    "Mail an name@example.org, Termin 12:30@Büro",
])
func urlsOhneZugangsdatenBleiben(_ text: String) {
    #expect(redact(text) == text)
}

@Test(arguments: [
    "password", "PASSWORD", "passwd", "Passwort", "Kennwort", "passphrase", "db_password",
    "DB_PASS",
    "Pwd", "secret", "client_secret", "clientSecret", "SECRET_KEY_BASE", "aws_secret_access_key",
    "SecretAccessKey", "token", "access_token", "refreshToken", "NPM_TOKEN", "API_KEY", "api-key",
    "apiKey", "X-Api-Key", "OPENAI_API_KEY", "private_key", "encryption_key", "API-Schlüssel",
])
func zuweisungenVerlierenNurDenWert(_ name: String) {
    let value = fake(11)
    #expect(redact("\(name)=\(value)") == "\(name)=\(removed)")
    #expect(redact("\(name) = \(value) # Rest") == "\(name) = \(removed) # Rest")
    #expect(redact("\(name): \(value)\nmehr: 1") == "\(name): \(removed)\nmehr: 1")
    #expect(redact("{\"\(name)\":\"\(value)\",\"n\":1}") == "{\"\(name)\":\"\(removed)\",\"n\":1}")
    #expect(redact("{\\\"\(name)\\\":\\\"\(value)\\\"}") == "{\\\"\(name)\\\":\\\"\(removed)\\\"}")
    #expect(redact("\(name) = 'mit \(value) Leerzeichen'") == "\(name) = '\(removed)'")
    #expect(redact("**\(name):** `\(value)`") == "**\(name):** `\(removed)`")
}

@Test func zuweisungenMitSonderzeichen() {
    let a = fake(5)
    let key = "password"
    #expect(redact("\(key)=\(a),\(a)&\(a);\(a)$!#%") == "\(key)=\(removed)")
    #expect(redact("\(key)=\"\(a)\\\"\(a)\" x") == "\(key)=\"\(removed)\" x")
    #expect(redact("\(key)=\(a),.\(a)&)\(a)[];\(a) x") == "\(key)=\(removed) x")
    #expect(redact("[\"\(key)=\(a)\",\"-v\"]") == "[\"\(key)=\(removed)\",\"-v\"]")
    #expect(redact("{\"token\":123456,\"n\":1}") == "{\"token\":\(removed),\"n\":1}")
    #expect(redact("https://h/p?token=\(a)&seite=2") == "https://h/p?token=\(removed)&seite=2")
    #expect(redact("Server=h;Pwd=\(a);Uid=n") == "Server=h;Pwd=\(removed);Uid=n")
    #expect(redact("login(\(key)=\(a), n=1)") == "login(\(key)=\(removed), n=1)")
    #expect(redact("Es war \(key)=\(a).") == "Es war \(key)=\(removed).")
    #expect(redact("let \(key): String = \"\(a)\"") == "let \(key): String = \"\(removed)\"")
    #expect(redact("\(key) := \"\(a)\"") == "\(key) := \"\(removed)\"")
    #expect(redact("'\(key)' => '\(a)'") == "'\(key)' => '\(removed)'")
    // Ein Wort als Wert, danach kein weiterer Satz.
    #expect(redact("\(key): sommer") == "\(key): \(removed)")
    #expect(redact("\(key): sommer host: db") == "\(key): \(removed) host: db")
    #expect(redact("Größe 👩‍💻 \(key)=\(a) größer 👩‍💻") == "Größe 👩‍💻 \(key)=\(removed) größer 👩‍💻")
}

@Test(arguments: [
    "Das Passwort: bitte im Tresor nachsehen.",
    "Passwort zurückgesetzt und Token erneuert",
    "Secret-Filter: fertig, Token-Verbrauch: 5000",
    "max_tokens=4096, input_tokens: 5312, token_count: 7",
    "func login(password: String, token: String?) {}",
    "password: string; token: null, secret=true",
    "if password == other || token != nil",
    "Tokenizer: schnell, secretary: Frau Muster",
    "PWD=/Users/name/projekt",
    "password_file=/run/secrets/db",
    "password=",
    "password=\"\"",
    "password: \nnächste Zeile",
])
func textUeberPasswoerterBleibt(_ text: String) {
    #expect(redact(text) == text)
}

@Test func hashesUUIDsPfadeUndDeutscherTextBleiben() {
    let texts = [
        "",
        "commit b2b20274d99b5dadb5c0ecbe36812fd7e9d1ff4b (b2b2027)",
        "sha256:" + fake(64, "0123456789abcdef"),
        UUID().uuidString, UUID().uuidString.lowercased(),
        "/Users/name/QuickWins-Activi/Sources/QuickWinsCore/SecretFilter.swift:12:3",
        "~/.ssh/id_ed25519.pub, C:\\Benutzer\\name\\token.txt, ./scripts/api_key.py",
        "Heute habe ich den Abgleich gebaut: Größe geprüft, Fehler behoben – fertig!",
        "Offen: Schlüsselverwaltung erklären, „Passwort vergessen“ testen.",
        "Zeile 1\r\nZeile 2\n\n- Punkt\tTab 👩‍💻",
    ]
    for text in texts { #expect(redact(text) == text) }
}

@Test func zweimalFilternAendertNichts() {
    let parts = [
        "password=", "token: ", "\"api_key\": \"", "'", "\"", "`", "\\\"", "\\", "\n", " ", ",",
        ";", "&", ")",
        "]", "[", ".", "@", ":", "/", "=", "://", "https://u:", removed, "[ENTFERNT", "Bearer ",
        "Authorization: Bearer ", "sk-", "ghp_", "eyJ", "Wort", fake(8), fake(40),
        pem("BEGIN", privateKey),
        pem("END", privateKey), "Authorization: Bearer Bearer ", "\\token: =", "password=[];", "-",
        "secret_", "**", "ä",
    ]
    // Feste Folge, damit ein Fehler wiederholbar bleibt.
    var state: UInt64 = 42
    func next(_ limit: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(limit))
    }
    for _ in 0..<20_000 {
        let text = (0..<(1 + next(12))).map { _ in parts[next(parts.count)] }.joined()
        let once = redact(text)
        #expect(redact(once) == once, "\(text.debugDescription)")
    }
}

/// Lange Werte dürfen den Filter nicht zum Aufgeben bringen: Danach stünde alles im Klartext.
@Test func sehrLangeWerteVerschwinden() {
    let long = String(repeating: "aB3", count: 350_000)
    let tail = " password=" + fake(9)
    for (text, expected) in [
        ("sk-" + long, removed),
        ("eyJ" + long, removed),
        ("Bearer " + long, "Bearer " + removed),
        ("password=" + long, "password=" + removed),
        ("password=\"" + long + "\"", "password=\"" + removed + "\""),
        ("db://u:" + long + "@h", "db://" + removed + "@h"),
        (pem("BEGIN", privateKey) + long + pem("END", privateKey), removed),
    ] {
        #expect(redact(text + tail) == expected + " password=" + removed)
    }
}

@Test(
    .serialized,
    arguments: [
        "Ganz normaler Satz über Größe und Token. ", "a", " ", "\n", "-", "\\", "\"", "ä", "👩‍💻",
        "aB3/",
        "sk-", "eyJ", "eyJ.", "ghp_", "AKIA", "xoxb-", "ya29.", "AQ.", "1//0", "://", "://a:",
        "://a:/",
        "://a:b/c",
        "password", "password=", "password=\"", "password=\"a", "password='a \"",
        "password=\\\"a\\",
        "password=a,",
        "password: a ", "secret_", "token_a", "token: String", "Bearer ", "Authorization: Bearer ",
        "api_key=x\n",
        pem("BEGIN", privateKey), pem("BEGIN", privateKey) + "\n" + fake(64) + "\n",
        pem("BEGIN", privateKey) + "-",
        "-----BEGIN ", "[ENTFERNT]", "password=\\\\\\\\'a",
    ])
func einMegabyteUnterZweiSekunden(_ part: String) {
    // Der Text muss auch dann ganz gefiltert werden, wenn der ungünstige Teil davor steht.
    let openings =
        part.utf8.count < 3 ? ["", "password=\"", "db://u:", pem("BEGIN", privateKey)] : [""]
    for prefix in openings {
        let text = prefix + String(repeating: part, count: 1_000_000 / part.utf8.count)
        let secret = "ghp" + "_" + fake(36)
        var result = ""
        let time = ContinuousClock().measure { result = redact(text + "\n" + secret) }
        #expect(time < .seconds(2), "\(prefix) \(part): \(time)")
        #expect(!result.contains(secret), "\(prefix) \(part)")
        print("ZEIT", time, prefix.debugDescription, part.debugDescription)
    }
}
