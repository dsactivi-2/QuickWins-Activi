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

/// Rechenzeit des eigenen Threads. Anders als die Wanduhr zählt sie nicht mit, wenn andere Tests den Prozessor belegen.
private func cpuTime(_ work: () -> Void) -> Duration {
    func now() -> Duration {
        var time = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
        return .seconds(time.tv_sec) + .nanoseconds(time.tv_nsec)
    }
    let start = now()
    work()
    return now() - start
}

/// Prüft, dass die Rechenzeit mit der Länge wächst, nicht mit ihrem Quadrat. `text` bekommt 62.500 und 1.000.000 als
/// Längenvorgabe. Entscheidend ist das 16-Fache, der Text selbst darf kürzer sein. Liefert das Ergebnis des langen.
private func redactInLinearTime(_ name: String, _ text: (_ bytes: Int) -> String) -> String {
    var result = ""
    func time(_ bytes: Int) -> Double {
        let input = text(bytes)
        return cpuTime { result = redact(input) } / .seconds(1)
    }
    let small = (0..<5).map { _ in time(62_500) }.sorted()[2]
    var times = [time(1_000_000)]
    // Störungen verlängern eine Messung nur, deshalb zählt die kürzeste. Wächst die Zeit wirklich quadratisch,
    // ist jede zu lang. Auch eine einzelne Messung über der festen Grenze wird ein zweites Mal gemessen.
    while times.count < 3,
        (times.count == 1 && times.min()! >= 5)
            || (times.min()! / small >= 32 && times.min()! < 5)
    {
        times.append(time(1_000_000))
    }
    let large = times.min()!
    print("ZEIT", large, "VERHÄLTNIS", large / small, "MESSUNGEN", times.count, name)
    // Linear ergibt etwa 16, quadratisch bis 256. Der Abstand zu 32 fängt Schwankungen der CI ab.
    #expect(large / small < 32, "\(name): \(small) s und \(times) s")
    #expect(large < 5, "\(name)")
    return result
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
    ["sk-", "or-v1-", fake(64, "0123456789abcdef")],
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
    ["ABIA", fake(16, "Q2W3E4R5")],
    ["ACCA", fake(16, "Q2W3E4R7")],
    ["A3TX", fake(16, "Q2W3E4R5")],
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
    ["sk", "_prod_", fake(24)],
    ["rk", "_prod_", fake(24)],
    ["sk", "_live_", fake(24, "abcdef")],
    // GitHub mit App-ID und JWT
    ["ghs", "_1234567_", "eyJ", fake(33), ".eyJ", fake(60), ".", fake(43)],
    // JWT, vollständig, abgeschnitten und kurz
    ["eyJ", fake(17)],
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
    "sk" + "_live_" + fake(23, "abcdef"),
    "eyJ ist der Anfang eines JWT",
])
func aehnlicherTextOhneSchluesselBleibt(_ text: String) {
    #expect(redact(text) == text)
}

/// Farbcodes und Escapes enden auf einen Buchstaben oder eine Ziffer, gehören aber nicht zum Schlüssel.
@Test(arguments: secrets.map { $0.joined() })
func schluesselVerschwindenInJederUmgebung(_ secret: String) {
    for (before, after) in [
        ("\u{1b}[32m", "\u{1b}[0m"), ("\u{1b}[1;33m", "\u{1b}[K"), ("\\u001b[32m", "\\u001b[0m"),
        ("\\x1b[32m", "\\x1b[0m"), ("\\033[32m", "\\033[0m"), ("\\e[32m", "\\e[0m"),
        ("X\\u003d", ""), ("\\u003c", "\\u003e"), ("\\u0022", "\\u0022"), ("\\u00a0", ""),
        ("\\f", ""), ("\\\\n", "\\\\n"), ("\\t", ""), ("\\x3d", ""), ("a%3D", "&b=1"), ("a%3d", ""),
        ("_", ""), ("ä", "ü"), ("🔑", "🔑"), ("+", ""), ("(", ")"), ("\"", "\""),
    ] {
        #expect(redact(before + secret + after) == before + removed + after)
    }
}

@Test func eindeutigeFormateBrauchenKeineGrenzeDavor() {
    let marked = "sk-" + fake(20, "aB3dE6gH9jK2mN5pQ8sT") + "T3Blbk" + "FJ" + fake(20)
    for secret in secrets.map({ $0.joined() }) + [marked]
    where secret != "sk-" + fake(48) && secret.count > 25 {
        #expect(redact("KEY" + secret) == "KEY" + removed)
    }
}

@Test func alleSlackKuerzelVerschwinden() {
    for letter in "abcdefghijklmnopqrstuvwxyz" {
        #expect(redact("xox\(letter)" + "-" + fake(12, "123") + "-" + fake(24)) == removed)
    }
}

/// Namen und Pfade, die einen Schlüsselanfang enthalten.
@Test(arguments: [
    "tests/disk_test_integration.py", "tests/integration/risk_test_calculation.go",
    "/Users/name/projekt/tests/task_test_scheduling.py", "src/mask_live_segmentation.ts",
    "disk_test_1234567890", "Sources/KeyJournalEntryListView.swift",
    "app/SurveyJsonResponseDecoder.swift",
    "Sources/App/MonkeyJumpAnimationController.swift", "keyJoinTableConstraintName1",
    "lib/sk-toggleable-2-content-arrow-label.css",
    "docs/FAQ.md#haeufige-fragen-und-antworten-zur-einrichtung",
    "docs/FAQ.haeufige-fragen-und-antworten-zur-einrichtung", "xoxo-kuss-und-gruss",
    "AKIA" + "Q2W3E4R5Q2W3E4R1", "AKIA" + "Q2W3E4R5Q2W3E4R",
])
func namenUndPfadeBleiben(_ text: String) {
    #expect(redact(text) == text)
}

@Test func slackWebhookVerliertNurDieKennung() {
    let id = "T" + fake(10) + "/B" + fake(10) + "/" + fake(24)
    #expect(
        redact("https://hooks.slack.com/services/\(id) aufgerufen")
            == "https://hooks.slack.com/services/\(removed) aufgerufen")
    for path in ["workflows/", "triggers/"] {
        #expect(redact("hooks.slack.com/\(path)\(id)") == "hooks.slack.com/\(path)\(removed)")
    }
    let escaped = "hooks.slack.com\\/services\\/"
    #expect(redact(escaped + id.replacingOccurrences(of: "/", with: "\\/")) == escaped + removed)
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

/// Abgeschnittene Blöcke, wie Werkzeuge sie ausgeben.
@Test(arguments: [
    "\n     7\t", "\n    12→", "\n# ", "\n// ", "\n2026-12-25 INFO ", "\nkey.pem:12:", "\n> ",
    "\n-",
    "\n" + String(repeating: " ", count: 40), "\\n", "\\\\n", "\\u000a", "%0A", "<br>",
    "\u{1b}[0m\n\u{1b}[32m",
])
func abgeschnittenerSchluesselblockVerschwindet(_ separator: String) {
    let lines =
        [pem("BEGIN", privateKey)] + Array(repeating: fake(64), count: 6) + ["Q7xAbC+/9Zkw=="]
    #expect(
        redact("a\n" + lines.joined(separator: separator) + "\n\nDanach.")
            == "a\n\(removed)\n\nDanach.")
    #expect(
        redact("{\"k\":\"" + lines.joined(separator: separator) + "\",\"n\":\"Danach\"}")
            == "{\"k\":\"\(removed)\",\"n\":\"Danach\"}")
}

@Test(arguments: [
    "Proc-Type: 4,ENCRYPTED\nDEK-Info: AES-128-CBC,00\n\n", "Version: GnuPG v2\nComment: x\n\n",
    "\n",
])
func abgeschnittenerSchluesselblockMitKopfzeilenVerschwindet(_ head: String) {
    let text =
        pem("BEGIN", privateKey) + "\n" + head + fake(64) + "\n" + fake(64) + "\n...\n" + fake(64)
    #expect(redact(text + "\nund weiter im Text") == removed + "\nund weiter im Text")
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

/// Der Wert verschwindet samt Anführungszeichen. Welches schließt, ist je Sprache verschieden.
@Test(arguments: [
    ("„", "“"), ("„", "”"), ("“", "”"), ("”", "”"), ("«", "»"), ("»", "«"), ("‚", "‘"), ("‘", "’"),
    ("‹", "›"), ("›", "‹"),
])
func typografischeAnfuehrungszeichenVerschwindenMitDemWert(_ open: String, _ close: String) {
    let a = fake(9)
    for name in ["Passwort", "\(open)password\(close)", "**\(open)API-Schlüssel\(close)**"] {
        for value in [a, "zwei \(a) Wörter", "\(a),\(a)", "a\(close)b \(a)"] {
            let quoted = open + value + close
            #expect(redact("\(name): \(quoted) danach") == "\(name): \(removed) danach")
            #expect(redact("\(name)=\(quoted), danach") == "\(name)=\(removed), danach")
            #expect(redact("(\(name): \(quoted)).") == "(\(name): \(removed)).")
        }
        // Nicht geschlossen: alles bis zum Zeilenende.
        #expect(redact("\(name): \(open)zwei \(a)\nmehr") == "\(name): \(removed)\nmehr")
    }
    let option = "\(open)--password\(close)"
    let quoted = "\(open)zwei \(a)\(close)"
    #expect(redact("x --password \(quoted) y") == "x --password \(removed) y")
    #expect(redact("[\(option), \(quoted)]") == "[\(option), \(removed)]")
    #expect(redact("\(option) \(quoted) y") == "\(option) \(removed) y")
    let header = "\(open)Authorization\(close)"
    #expect(redact("\(header): \(open)Bearer \(a)").hasSuffix("\(open)Bearer \(removed)"))
    #expect(redact("Bearer \(open)\(fake(20))") == "Bearer \(open)\(removed)")
    #expect(
        redact(
            "{\(open)password\(close):\(open)a\(close),\(open)token\(close):\(open)\(a)\(close)}"
        )
        .contains(a) == false)
}

@Test(arguments: [
    "Das „Passwort“ ist geändert, der «Token» abgelaufen.",
    "„--password“ und „--token“ sind Schalter",
    "„--password“, „--token“", "Er sagte: „Das Passwort stimmt.“", "‚Token‘ – ein Wort",
])
func typografischeAnfuehrungszeichenOhneWertBleiben(_ text: String) {
    #expect(redact(text) == text)
}

@Test func erwaehnterSchluesselblockLaesstDenTextStehen() {
    for kind in ["", "RSA ", "OPENSSH "] {
        let begin = pem("BEGIN", kind + privateKey)
        let end = pem("END", kind + privateKey)
        for text in [
            " und ", "` steht am Anfang, `",
            "\nDer Block beginnt so. Danach folgen Zeilen mit Größe, Prüfung und Schlüssel.\n\n- Punkt eins am 26.12.2026\n",
            "\\nIn der DATEI steht nichts, geht's?\\n",
        ] {
            #expect(redact("a \(begin)\(text)\(end) b") == "a \(removed)\(text)\(end) b")
        }
    }
}

/// Die Bedingung für erwähnte Blöcke gilt auch für die letzte Zeile direkt vor END.
@Test func einzelnesWortDirektVorEndeVerschwindet() {
    for kind in ["", "RSA ", "OPENSSH "] {
        let begin = pem("BEGIN", kind + privateKey)
        let end = pem("END", kind + privateKey)
        for remnant in ["abc", "abcd", "Abcd", "ABCD", "abc.", "abc-"] {
            for text in [
                "\(begin)\n\(remnant)\(end) danach",
                "\(begin)\nDas ist ein Satz.\n\(remnant)\(end) danach",
            ] {
                #expect(redact(text) == "\(removed) danach", "\(kind) \(remnant)")
                #expect(redact(redact(text)) == "\(removed) danach", "\(kind) \(remnant)")
            }
        }
        // Dokumentierte Lücke: ein einzelnes Wort auf derselben Zeile wie Anfang und Ende.
        #expect(
            redact("a \(begin) abcd \(end) b")
                == "a \(removed) abcd \(end) b")
    }
}

/// Alles, was ein Schlüssel sein könnte, verschwindet samt dem Text daneben.
@Test func schluesselImBlockVerschwindetNebenText() {
    let begin = pem("BEGIN", privateKey)
    let end = pem("END", privateKey)
    let prose = "\nDas ist ein ganz normaler Satz, der vor oder nach dem Schlüssel steht.\n"
    let key = fake(64)
    func pieces(_ length: Int) -> String {
        stride(from: 0, to: 64, by: length).map { String(key.dropFirst($0).prefix(length)) }
            .joined(separator: " ")
    }
    for body in [
        key, "    12\t" + key, "2026-12-26 INFO server: " + key, "\u{1b}[32m" + key + "\u{1b}[0m",
        "> " + key,
        pieces(1), pieces(2), pieces(4), pieces(7), fake(12), String(repeating: "A", count: 64),
        "Q7xAbC+/9Zkw==", "", "MIIE...", "1\tIsyirnf+kd", "/YPC Ebco ... gekürzt ... 3XxX =",
        "> iMkpc/6g=",
        "Tgtr", "Fwwn==", "abcd", "Xstw\nabc def", "wort AbCd … wort", "wort aBcd wort",
        "Wort ABcd wort", "wort a1 b",
    ] {
        #expect(redact("a \(begin)\n\(body)\n\(end) b") == "a \(removed) b", "\(body)")
    }
    for body in [key, pieces(3), pieces(4), pieces(7), fake(12), String(repeating: "A", count: 64)]
    {
        for text in [prose + body + "\n", "\n" + body + prose, prose + body + prose] {
            #expect(redact("a \(begin)\(text)\(end) b") == "a \(removed) b", "\(body)")
        }
    }
}

@Test(arguments: ["\n", "\r\n", "\r"])
func offenesAnfuehrungszeichenEndetAmZeilenende(_ newline: String) {
    let a = fake(9)
    for (quote, kept) in [("\"", "\""), ("'", "'"), ("„", "")] {
        #expect(
            redact("password=\(quote)\(a) \(a)\(newline)name=\"x\"\(newline)mehr")
                == "password=\(kept)\(removed)\(newline)name=\"x\"\(newline)mehr")
    }
}

@Test func ungeschlosseneAnfuehrungszeichenWieDokumentiert() {
    let a = fake(9)
    for (text, expected) in [
        ("Token: \"offen und mehr", "Token: \"\(removed)"),
        ("Token: „\(a) und mehr", "Token: \(removed)"),
        ("Token: „\(a) und mehr\"", "Token: \(removed)"),
        ("Token: „\(a)\" und mehr", "Token: \(removed)"),
        ("Token: „ \(a)", "Token: \(removed)"),
        ("Token: „, \(a)", "Token: \(removed)"),
        ("Token: „. \(a)", "Token: \(removed)"),
        ("Token: „\" \(a)", "Token: \(removed)"),
        ("Token: “ \(a)", "Token: \(removed)"),
        ("Token: „\(a)“ä weiter", "Token: \(removed)"),
        ("Token: „\(a)“١ weiter", "Token: \(removed)"),
        ("„password=“ steht dort", "„password=\(removed) steht dort"),
    ] {
        #expect(redact(text) == expected, "\(text.debugDescription)")
        #expect(redact(expected) == expected, "\(expected.debugDescription)")
    }
}

/// Der Wert des äußeren Namens endet am ersten Anführungszeichen, direkt vor dem inneren Geheimnis.
@Test(arguments: [
    "auth.password.value=", "password-1=", "„Passwort“: ", "API  Key: ", "password\u{200b}=",
    "\"--password\" ",
    "\"password.value\": ",
])
func neueNamenVerdeckenKeinInneresGeheimnis(_ name: String) {
    let a = fake(9)
    for quote in ["\"", "'", "`", "\\\""] {
        for value in [a, "#" + a, "%" + a, "!" + a, "zwei " + a] {
            let secret = quote + value + quote
            for inner in [
                "${DB_PASSWORD:-\(secret)}", "$(PGPASSWORD=\(secret) psql -c x)",
                "$(vault read --token=\(secret) kv/x)", "$(vault read --token \(secret) x)",
                "{token: \(secret)}",
                "user='a' password=\(secret)",
            ] {
                let text = "{\"command\":\"x \(name)\(quote)\(inner)\(quote) --wait\"}"
                let once = redact(text)
                #expect(!once.contains(a), "\(text) \(once)")
                #expect(redact(once) == once)
            }
        }
    }
    #expect(!redact("\(name)\"?token=\"}\(a)").contains(a))
}

@Test func verschachtelteGleicheAnfuehrungszeichenVerschwinden() {
    let a = fake(9)
    for text in [
        "{\"command\":\"export DB_PASSWORD=\\\"$(PGPASSWORD=\\\"\(a)\\\" psql)\\\"\"}",
        "DB_PASSWORD=\"$(PGPASSWORD=\"%\(a)\" psql)\"",
        "\"password=\\\"${DB_PASSWORD:-\\\"\(a)\\\"}\\\"\"",
        "export TOKEN=\"$(PGPASSWORD=\"\(a)\" psql)\"",
        "DB_PASSWORD=\"${DB_PASSWORD:-\"\(a)\"}\"",
        "${DB_PASSWORD:-\\\"\(a)\\\"}",
    ] {
        let once = redact(text)
        #expect(!once.contains(a), "\(text) \(once)")
        #expect(redact(once) == once, "\(text)")
    }
}

@Test func schluesselblockOhneBeginVerschwindet() {
    let key = fake(64)
    let end = pem("END", privateKey)
    for separator in ["\n", "\r\n", "\r", "\\n", "\\r\\n", "\\\\r\\\\n", "%0A", "<br>"] {
        for prefix in ["", "    12\t", "2026-12-26 INFO server: ", "> ", "\u{1b}[32m"] {
            let text = "Text davor\(separator)\(prefix)\(key)\(separator)\(end) danach"
            let once = redact(text)
            #expect(!once.contains(key), "\(separator.debugDescription) \(prefix.debugDescription)")
            #expect(once.contains("Text davor"), "\(separator.debugDescription)")
            #expect(redact(once) == once, "\(separator.debugDescription)")
        }
    }
    let body = [fake(64), fake(64), "Q7xAbC+/9Zkw=="].joined(separator: "\n")
    let block = "Vorher\n\(body)\n\(end)\nNachher"
    #expect(redact(block) == "Vorher\n\(removed)\nNachher")
    for text in [
        "Normaler Text nennt END PRIVATE KEY.",
        "Text davor\n\(end)",
        "Nur ein Hinweis: \(end) und weiter",
    ] {
        #expect(redact(text) == text)
    }
}

@Test func schluesselblockOhneEndeMitKopfzeilenInJederZeilenart() {
    let key = fake(64)
    for newline in ["\n", "\r\n", "\r", "\\n", "\\r\\n", "\\\\r\\\\n", "%0D%0A"] {
        let headers =
            "Proc-Type: 4,ENCRYPTED\(newline)DEK-Info: AES-128-CBC,00\(newline)\(newline)"
        for head in ["", headers] {
            let text =
                pem("BEGIN", privateKey) + newline + head + key + newline + "danach"
            let once = redact(text)
            #expect(!once.contains(key), "\(newline.debugDescription) \(head.debugDescription)")
            #expect(redact(once) == once, "\(newline.debugDescription)")
        }
    }
}

@Test func wiederholungInRedactIstNoetig() {
    let text = "--password 'a'\":'a'\",:db://u:"
    let once = redact(text)
    #expect(once == "--password '\(removed)'\",:db://u:")
    #expect(redact(once) == once)
}

@Test func dokumentierteGrenzenBleiben() {
    let a = fake(9)
    #expect(
        redact("curl --pass sec" + "ret --key file")
            == "curl --pass \(removed) --key \(removed)")
    #expect(
        redact("password: “mein “altes” \(a)”")
            == "password: \(removed) \(a)”")
}

/// Reicht der Wert des ersten Namens über den zweiten hinweg, darf dessen Wert trotzdem nicht stehen bleiben.
@Test(arguments: [
    "Token: abc123", "DB_PASSWORD=abc123", "password=\"x y\"", "--password abc",
    "credentials: {a: 1",
    "Passwort: „x y“", "password.value=abc", "„Passwort“: abc", "secret: ",
])
func ersterNameVerdecktDenZweitenNicht(_ first: String) {
    let a = fake(9)
    for separator in ["\\n", "\\\\n", "\n", "\r\n", " ", ", ", ",", ";", "&", "{"] {
        for second in [
            "„Passwort“: „\(a)“", "Passwort: „zwei \(a)“", "token: „zwei \(a)“",
            "password.value=\(a)",
            "password-1=\(a)", "API  Key: \(a)", "Authorization:\\ Bearer\\ \(a)",
            "\"--password\" \"\(a)\"", "password=ab\"&\(a)", "password='x'\"\(a)\"",
        ] {
            for text in [
                "{\"text\":\"\(first)\(separator)\(second)\"}", first + separator + second,
            ] {
                let once = redact(text)
                #expect(!once.contains(a), "\(text) \(once)")
                #expect(redact(once) == once, "\(text)")
            }
        }
    }
}

@Test func beideSuchenLoeschenImSelbenText() {
    let a = fake(9)
    for (text, expected) in [
        ("credentials: {token: „zwei \(a)“}", "credentials: \(removed) \(removed)}"),
        (
            "{\"text\":\"Token: abc123\\n„Passwort“: „\(a)“\"}",
            "{\"text\":\"Token: \(removed) \(removed)\"}"
        ),
        // `[ENTFERNT]` in der Eingabe bleibt an seiner Stelle.
        (
            "\(removed) Token: abc123\\n„Passwort“: „\(removed) \(a)“ \(removed)\nPasswort: \(removed)",
            "\(removed) Token: \(removed) \(removed) \(removed)\nPasswort: \(removed)"
        ),
        ("\(removed)password=\(a)", "\(removed)password=\(removed)"),
        (
            "token=\(pem("BEGIN", privateKey))--password «string = \(a)",
            "token=\(removed) \(removed)"
        ),
    ] {
        #expect(redact(text) == expected)
        #expect(redact(expected) == expected)
    }
}

@Test func ungewoehnlicheSchreibweisenVerschwinden() {
    let a = fake(9)
    for (text, expected) in [
        ("password=ab\"&\(a) x", "password=\(removed) x"),
        ("password='a'\"\(a)\" x\ny", "password='\(removed)\ny"),
        ("password='a'\(a) x\ny", "password='\(removed)\ny"),
        ("password='a'\"zwei \(a)\" x", "password='\(removed)"),
        ("[\"password='\(a)'\",\"-v\"]", "[\"password='\(removed)'\",\"-v\"]"),
        ("\"--password\" \"\(a)\" x", "\"--password\" \"\(removed)\" x"),
        ("'--password' 'zwei \(a)' x", "'--password' '\(removed)' x"),
        ("Authorization:\\ Bearer\\ \(a) x", "Authorization:\\ Bearer\\ \(removed) x"),
        ("Authorization:\\\\ Bearer\\\\ \(a) x", "Authorization:\\\\ Bearer\\\\ \(removed) x"),
        ("password.value=\(a) x", "password.value=\(removed) x"),
        ("password-1=\(a) x", "password-1=\(removed) x"),
        ("api-key-2: \(a) x", "api-key-2: \(removed) x"),
        ("API  Key: \(a) x", "API  Key: \(removed) x"),
        ("Secret  Access  Key: \(a) x", "Secret  Access  Key: \(removed) x"),
        ("password\u{200b}=\(a) x", "password\u{200b}=\(removed) x"),
        ("password\u{feff}: \(a) x", "password\u{feff}: \(removed) x"),
    ] {
        #expect(redact(text) == expected)
        #expect(redact(expected) == expected)
    }
}

@Test(arguments: [
    "Die Option \"--password\" ist neu", "\"--password\" \"--verbose\"", "event.value=12, name-1=x",
    "`--password` `--token`",
])
func aehnlicheSchreibweisenBleiben(_ text: String) {
    #expect(redact(text) == text)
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
    for scheme in ["Token", "Bot", "ApiKey", "Bearer Bearer"] {
        #expect(
            redact("Authorization: \(scheme) \(letters)") == "Authorization: \(scheme) \(removed)")
    }
    #expect(redact("Authorization: \(value)") == "Authorization: \(removed)")
    #expect(redact("Authorization: \(fake(16))") == "Authorization: \(removed)")
    #expect(redact("Authorization: \(fake(15))") == "Authorization: \(fake(15))")
    #expect(redact("Authorization: Bearer fehlt noch") == "Authorization: Bearer \(removed) noch")
    #expect(redact("Bearer \"\(value)\"") == "Bearer \"\(removed)\"")
    #expect(
        redact("Authorization: \u{1b}[31mBearer \(value)")
            == "Authorization: \u{1b}[31mBearer \(removed)")
    // Die Ziffer darf überall stehen, ohne Ziffer zählt die Länge.
    #expect(redact("Bearer " + fake(70, "aBcDeF") + "1") == "Bearer " + removed)
    #expect(redact("Bearer " + fake(40, "aBcDeF")) == "Bearer " + removed)
    #expect(redact("Bearer " + fake(15)) == "Bearer " + fake(15))
}

@Test(arguments: [
    "Der Bearer-Header fehlt noch.",
    "Bearer authentication is required for this endpoint",
    "Bearer Authentifizierungsverfahren dokumentiert",
    "Authorization: Bearer",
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
    #expect(
        redact("https://x-access-token:\(value)@github.com/a b")
            == "https://\(removed)@github.com/a b")
    #expect(redact("redis://:\(value)@host") == "redis://\(removed)@host")
    #expect(redact("db://u:a@\(value)@host/x") == "db://\(removed)@host/x")
    #expect(redact("db://u:a/\(value)@host/x") == "db://\(removed)@host/x")
    #expect(redact("db://u:12345@host/x") == "db://\(removed)@host/x")
    #expect(redact("db://\(fake(400)):\(value)@host") == "db://\(removed)@host")
    #expect(redact("db://u:a/b/c/d/e/f/g/\(value)@host/x") == "db://\(removed)@host/x")
    #expect(redact("db:\\/\\/u:\(value)@host\\/x") == "db:\\/\\/\(removed)@host\\/x")
    #expect(redact("https://\(removed)\(value)@host") == "https://\(removed)@host")
    #expect(redact("https://\(removed):\(value)@host") == "https://\(removed)@host")
    #expect(redact("https://\(fake(400))@host/x.git") == "https://\(removed)@host/x.git")
    #expect(redact("https://\(fake(32))@host/x.git") == "https://\(removed)@host/x.git")
}

@Test(arguments: [
    "https://example.org/pfad?seite=2#teil",
    "http://localhost:8080/@vite/client",
    "https://example.org:443/@nutzer/beitrag",
    "ssh://git@github.com/dsactivi-2/QuickWins-Activi.git",
    "git@github.com:dsactivi-2/QuickWins-Activi.git",
    "https://nutzer@dev.azure.com/projekt",
    "https://example.org:65535/@nutzer/beitrag",
    "http:\\/\\/localhost:8080\\/@vite\\/client",
    "https:\\/\\/e.org:8443\\/x?mail=a@b.de",
    "{\"url\":\"https://example.org:8443\",\"mail\":\"name@example.org\"}",
    "http://[2001:db8::1]:8080/@vite/client",
    "https://\(removed)@example.org/x",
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
    "signing_key", "signing key", "auth key", "authKey", "DB_PW", "dbPw", "pw", "smtpPass",
    "credentials",
    "credential", "STRIPE_KEY", "MASTER_KEY", "APP_KEY", "appKey", "password2", "password_2",
    "tls_secret_prod", "MYSQL_PWD", "OPENAI_KEY", "DB_KEY", "SESSION_KEY", "session_key",
    "SUPABASE_ANON_KEY", "NEXT_PUBLIC_SUPABASE_ANON_KEY", "SERVICE_ROLE_KEY", "OPENAI_KEY_PROD",
    "MY_KEY2",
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
    #expect(redact("pass=\(a)") == "pass=\(removed)")
    #expect(redact("\(key)\\u003d\(a)") == "\(key)\\u003d\(removed)")
    #expect(redact("\(key)\\u003a\(a)") == "\(key)\\u003a\(removed)")
    #expect(redact("\(key)\u{a0}: \(a)") == "\(key)\u{a0}: \(removed)")
    for space in ["\u{a0}", "\u{2028}"] {
        #expect(
            redact("\(key):\(space)\(a)\(space)Rest") == "\(key):\(space)\(removed)\(space)Rest")
    }
    // Ein Farbcode in JSON, das selbst wieder in JSON steht.
    #expect(
        redact("\(key)=\\\\\\\\u001b[31m\(a)\\\\\\\\u001b[0m x")
            == "\(key)=\\\\\\\\u001b[31m\(removed)\\\\\\\\u001b[0m x")
    // Passwörter dürfen wie ein Pfad anfangen. Ausgenommen sind nur die Shell-Variablen.
    for name in ["Pwd", "pwd", "MYSQL_PWD", "UID=n;PWD", "UID=n; PWD"] {
        #expect(redact("\(name)=/\(a)") == "\(name)=\(removed)")
        #expect(redact("\(name)=~\(a)") == "\(name)=\(removed)")
    }
    #expect(redact("PWD=/\(a);UID=n") == "PWD=\(removed);UID=n")
    #expect(redact("PWD=~\(a)") == "PWD=\(removed)")
    #expect(redact("PWD: /\(a)") == "PWD: \(removed)")
    #expect(redact("PWD:/\(a)") == "PWD:\(removed)")
    #expect(redact("\(key) ?= \(a)") == "\(key) ?= \(removed)")
    #expect(redact("env[\"\(key)\"] = \"\(a)\"") == "env[\"\(key)\"] = \"\(removed)\"")
    #expect(redact("\(key) = \"\"\"\(a)\"\"\"") == "\(key) = \"\"\"\(removed)\"\"\"")
    #expect(redact("\(key): string | null = '\(a)'") == "\(key): string | null = '\(removed)'")
    #expect(redact("\(key): Geheim = '\(a)'") == "\(key): \(removed) = '\(removed)'")
    // Abgeschnitten: ohne schließendes Zeichen bis zum Zeilenende.
    #expect(redact("\(key)=\"\(a) \(a)\nmehr") == "\(key)=\"\(removed)\nmehr")
    // Farbcodes um Name und Wert.
    #expect(
        redact("\u{1b}[32m\(key)\u{1b}[0m=\u{1b}[31m\(a)\u{1b}[0m x")
            == "\u{1b}[32m\(key)\u{1b}[0m=\u{1b}[31m\(removed)\u{1b}[0m x")
    let secret = fake(40)
    #expect(
        redact("AWS Secret Access Key [None]: \(secret)")
            == "AWS Secret Access Key [None]: \(removed)")
    #expect(
        redact("AWS Secret Access Key [****Ab12]: \(secret)")
            == "AWS Secret Access Key [****Ab12]: \(removed)")
    #expect(redact("Größe 👩‍💻 \(key)=\(a) größer 👩‍💻") == "Größe 👩‍💻 \(key)=\(removed) größer 👩‍💻")
}

@Test(arguments: [
    "Das Passwort ist geändert, der Token abgelaufen.", "/etc/passwd: Datei fehlt",
    "Passwort zurückgesetzt und Token erneuert",
    "Secret-Filter: fertig, Token-Verbrauch: 5000",
    "max_tokens=4096, input_tokens: 5312, token_count: 7",
    "func login(password: String, token: String?) {}",
    "password: string; token: null, secret=true",
    "if password == other || token != nil",
    "Tokenizer: schnell, secretary: Frau Muster",
    "PWD=/Users/name/projekt", "OLDPWD=/Users/name\nPWD=/tmp", "export PWD=~/projekt; ls",
    "PRIMARY_KEY=id, PUBLIC_KEY: ssh, FOREIGN_KEY=nutzer_id, CACHE_KEY=start",
    "SORT_KEY: datum, PARTITION_KEY=tag, DB_PRIMARY_KEY=id",
    "primary_key: id, public_key=ssh, foreign_key: nutzer_id, cache_key=start",
    "sort_key=datum, partition_key: tag, unique_key: name, _key: 3, key=4",
    // Bekannte Lücke: Ein Trennzeichen in der Klammer beendet die Suche nach dem Namen.
    "password[a:b]=wert",
    "password_policy=strict", "token: undefined", "pass: 12, fail: 0",
    "password_file=/run/secrets/db",
    "password=",
    "password=\"\"",
    "password: \nnächste Zeile",
])
func textUeberPasswoerterBleibt(_ text: String) {
    #expect(redact(text) == text)
}

/// Bewusste Entscheidung: Direkt nach dem Namen verschwindet das nächste Wort auch in einem Satz.
@Test(arguments: [
    ("password: hunter ist gesetzt", "password: [ENTFERNT] ist gesetzt"),
    ("Passwort: bitte im Tresor nachsehen", "Passwort: [ENTFERNT] im Tresor nachsehen"),
    ("Regel für das Passwort: 12 Zeichen", "Regel für das Passwort: [ENTFERNT] Zeichen"),
    ("Token: abgelaufen.", "Token: [ENTFERNT]."),
    ("API_KEY: abcdefghijklmnopqrst wird benutzt", "API_KEY: [ENTFERNT] wird benutzt"),
    ("client_secret: abcdefgh wird benutzt", "client_secret: [ENTFERNT] wird benutzt"),
    ("accessKey: abcdefgh wird benutzt", "accessKey: [ENTFERNT] wird benutzt"),
])
func naechstesWortVerschwindetAuchImSatz(_ text: String, _ expected: String) {
    #expect(redact(text) == expected)
    #expect(redact(expected) == expected)
}

@Test(arguments: [
    "--password", "--passwd", "--token", "--secret", "--api-key", "--client-secret",
    "--access-token", "--db-password", "--auth_token", "--PASSWORD",
])
func passwoerterInBefehlenVerschwinden(_ option: String) {
    let a = fake(9)
    #expect(redact("x \(option) \(a) -v") == "x \(option) \(removed) -v")
    #expect(redact("x \(option)   \(a)") == "x \(option)   \(removed)")
    #expect(redact("x \(option)=\(a) y") == "x \(option)=\(removed) y")
    #expect(redact("x \(option) \"\(a) \(a)\" y") == "x \(option) \"\(removed)\" y")
    #expect(redact("x \(option) '-\(a)' y") == "x \(option) '\(removed)' y")
    #expect(redact("{\"c\":\"x \(option) \(a)\"}") == "{\"c\":\"x \(option) \(removed)\"}")
    #expect(
        redact("{\"c\":\"x \(option) \\\"\(a)\\\" y\"}")
            == "{\"c\":\"x \(option) \\\"\(removed)\\\" y\"}")
    #expect(redact("[\"\(option)\", \"\(a)\"]") == "[\"\(option)\", \"\(removed)\"]")
    #expect(redact("['\(option)', '\(a)']") == "['\(option)', '\(removed)']")
    #expect(redact("x \(option) \\\r\n  \(a)\r\ny") == "x \(option) \\\r\n  \(removed)\r\ny")
    #expect(redact("x \(option) \\\n  \(a)\ny") == "x \(option) \\\n  \(removed)\ny")
    #expect(redact("x \(option) \\\\\\n  \(a) y") == "x \(option) \\\\\\n  \(removed) y")
    #expect(redact("x \(option) : \(a)") == "x \(option) : \(removed)")
}

@Test(arguments: [
    "x --password --verbose", "x --password -v", "x --password", "x --password\nnächste Zeile",
    "x --password \nnächste Zeile", "{\"c\":\"x --password \\nweiter\"}",
    "docker login --password-stdin registry", "x --password-file pfad --token-type jwt",
    "psql --no-password datenbank", "gh auth login --with-token < datei",
    "gh auth status --show-token danach", "ansible-playbook --ask-become-pass seite.yml",
    "x --password && y", "x --token | y", "x --password ; y", "x --password ;y",
    "$(x --password )y", "$(x --password ) y",
    "x -token wert", "ein-passwort steht",
    "x --password \"\" y", "[\"--password\", \"--verbose\"]", "[\"--password\", help=\"Text\"]",
    "`--password`, `--token` und `--api-key`", "--tokenizer schnell --max-tokens 5",
    "--token string   Beschreibung", "Titel\n--------\npassword",
])
func schalterOhneWertBleiben(_ text: String) {
    #expect(redact(text) == text)
}

/// Der Treffer am Ende darf nicht je Wiederholung nur ein weiteres Glied der Kette freilegen.
@Test(arguments: ["://", ":\\/\\/"])
func ketteVonAdressenBrauchtKeineWiederholungen(_ part: String) {
    func text(_ bytes: Int) -> String {
        String(repeating: part, count: bytes / part.utf8.count)
    }
    let result = redactInLinearTime(part) { text($0) + "u:" + fake(9) + "@h" }
    #expect(result == text(1_000_000) + removed + "@h")
}

/// Konstruierte Ketten, in denen jeder Treffer den nächsten freilegt, kosten höchstens die ganze Zeile.
@Test func ketteVonTreffernKostetHoechstensDieZeile() {
    func chain(_ count: Int) -> String {
        String(repeating: "pw=authorization:\u{1b}[0", count: count)
            + String(repeating: "u:a:\\/\\/", count: count) + "\u{1b}["
    }
    let text = "Vorher\nAnfang " + chain(200) + " Ende\nNachher"
    #expect(redact(text) == "Vorher\n\(removed)\nNachher")
    let once = redactInLinearTime("Kette") { chain($0 / 100) }
    #expect(redact(once) == once)
}

/// Direkt geprüft: Kein bekannter Text erreicht die letzte Stufe, sie begrenzt nur die Laufzeit.
@Test func abDemViertenDurchlaufVerschwindetDerGanzeText() {
    let bytes = Array("eins zwei\ndrei vier\nfünf".utf8)
    let hits = [5..<7, 6..<8, 8..<9]
    #expect(disjoint(hits, in: bytes, scope: RedactionScope(0)) == [5..<8, 8..<9])
    #expect(disjoint(hits, in: bytes, scope: RedactionScope(1)) == [5..<8, 8..<9])
    #expect(disjoint(hits, in: bytes, scope: RedactionScope(2)) == [0..<9])
    #expect(disjoint(hits, in: bytes, scope: RedactionScope(3)) == [0..<bytes.count])
    #expect(disjoint(hits, in: bytes, scope: RedactionScope(9)) == [0..<bytes.count])
}

/// Viele Namen in einem Wert, danach eine lange Folge: Kein Name darf die Folge neu lesen.
/// Klein und nacheinander, weil ein anderer Test den Speicher des ganzen Prozesses misst.
@Test func vieleNamenVorLangerFolgeBleibenSchnell() {
    for name in [
        "pw=", "pw: ", "a_KEY=", "PWD=/", "--token a", "bearer=", "authorization:", "primary_key=",
        "pw=„", "pw='a'",
    ] {
        for tail in ["?", " ", "a", "\"", "\\", "/", "=", "[", ";", "1", "„", "“ "] {
            let text =
                String(repeating: name, count: 20_000 / name.utf8.count)
                + String(repeating: tail, count: 20_000)
            let time = cpuTime { _ = redact(text) }
            #expect(time < .seconds(1), "\(name) \(tail)")
        }
    }
    // Erst bei dieser Länge fällt auf, wenn jedes `bearer` den Rest neu liest.
    let time = cpuTime {
        _ = redact(String(repeating: "bearer=", count: 20_000))
    }
    #expect(time < .seconds(1), "bearer")
}

/// Eine Rekursion je Glied bräuchte hier mehr Stapel, als ein Nebenthread hat.
@Test func langeKetteBrauchtKeinenStapel() async {
    let isUnchanged = await withCheckedContinuation { continuation in
        let thread = Thread {
            let text = "token: " + String(repeating: "null | ", count: 150_000) + "null"
            continuation.resume(returning: redact(text) == text)
        }
        thread.stackSize = 512 * 1024
        thread.start()
    }
    #expect(isUnchanged)
}

/// Ein Wert ohne Anführungszeichen kann den nächsten Namen verschlucken. Dessen Wert muss trotzdem verschwinden.
@Test(
    .serialized,
    arguments: [
        "password: abc", "password=abc", "Token: abc", "--password abc",
        "Authorization: Bearer abc",
        "Authorization: Basic abc", "Bearer " + fake(20), "const secret = ", "let token = login",
        "credentials: ", "password: abc,api_key: def", "password: abc\\nhost: x\\ntoken=def",
    ])
func verschluckteNamenSchuetzenIhrenWert(_ first: String) {
    let secret = "GEHEIM" + "7x"
    for joint in [
        ",", ";", "&", "|", ".", "(", "{", "({", "[", ", ", "\\n", "\\r\\n", "\\t", "\\\\n",
        "\\\\r\\\\n",
        "\r\n", "\t", ",\\\"", ":", "=", "/", "\\u001b[0m",
    ] {
        for second in [
            "api_key: ", "api_key:", "api_key=", "api_key= ", "\"apiKey\": \"", "apiKey: \"",
            "password:\"zwei ", "password: 'zwei ", "\\\"token\\\": \\\"", "token\\u003a ",
            "--token ",
            "--token \"", "Authorization: Bearer ", "Authorization: Token ",
            "password: abc,api_key: def\\ntoken: ",
        ] {
            for rest in ["", "\"}", "')", "\\nhost: x\"}", ",user: name"] {
                let text = first + joint + second + secret + rest
                let once = redact(text)
                #expect(!once.contains(secret), "\(text.debugDescription) \(once.debugDescription)")
                #expect(redact(once) == once, "\(text.debugDescription)")
            }
        }
    }
}

@Test func verschluckteNamenLassenDenRestStehen() {
    let a = fake(9)
    for (text, expected) in [
        ("password: abc,api_key: \(a) x", "password: \(removed) \(removed) x"),
        (
            "{\"stdout\":\"password: abc\\napi_key: \(a)\\nhost: x\"}",
            "{\"stdout\":\"password: \(removed) \(removed) x\"}"
        ),
        ("const secret = {apiKey: \"\(a)\"}", "const secret = \(removed) \"\(removed)\"}"),
        ("let token = login(password: \"\(a)\")", "let token = \(removed) \"\(removed)\")"),
        ("credentials: {password: '\(a)'}", "credentials: \(removed) '\(removed)'}"),
        // Im Wert eines geheimen Namens zählt auch ein harmloser Name.
        ("secret = {value: \"\(a) \(a)\"} x", "secret = \(removed) \"\(removed)\"} x"),
        ("password: abc,user: name x", "password: \(removed) name x"),
        ("SECRET=\(a)= make test", "SECRET=\(removed) make test"),
        ("token: String?? = \"\(a)\"", "token: String?? = \"\(removed)\""),
        // Treffer verschiedener Suchen in umgekehrter Reihenfolge der Suchen.
        (
            "password=\(a) --token \(a) Authorization: Bearer \(a) ghp_\(fake(36)) x",
            "password=\(removed) --token \(removed) Authorization: Bearer \(removed) \(removed) x"
        ),
    ] {
        #expect(redact(text) == expected)
    }
}

/// `PRIMARY_KEY` ist in einer Datenbank harmlos, bei Azure steht dort ein Schlüssel.
@Test(arguments: [
    "primary", "public", "foreign", "cache", "sort", "partition", "unique", "composite", "range",
    "row", "object", "index", "group", "publishable",
])
func harmloseNamenAufKeyBleibenNurMitHarmlosemWert(_ word: String) {
    for name in ["\(word)_key", "\(word.uppercased())_KEY", "DB_\(word.uppercased())_KEY"] {
        for value in ["id", "nutzer_2", "eine-ganz-normale-spalte", "'name'", "1234567890123456"] {
            #expect(redact("\(name)=\(value) x") == "\(name)=\(value) x")
        }
        #expect(redact("\(name)=\(fake(86))== x") == "\(name)=\(removed) x")
        #expect(redact("\(name): \"\(fake(16))\"") == "\(name): \"\(removed)\"")
        #expect(redact("\(name): \(fake(15))") == "\(name): \(fake(15))")
    }
    #expect(redact("MY\(word.uppercased())_KEY=id") == "MY\(word.uppercased())_KEY=\(removed)")
}

@Test(arguments: [
    "docker run -v $PWD:/app image", "docker run -v \"$PWD\":/app image", "-v ${PWD}:/app",
    "cd /a && PWD=/a make", "pwd: /Users/a", "PWD: /home/name/projekt",
    "HOME=/a;PWD=/b;SHELL=/bin/zsh", "PWD=/b;HOME=/a", "HOME=/a;PWD=/b",
])
func arbeitsordnerBleibt(_ text: String) {
    #expect(redact(text) == text)
}

@Test(arguments: [
    "UID=n;PWD=/", "Server=/tmp/s;PWD=/", "HOME=/a;UID=n;PWD=/", "a=1&PWD=/", "Pwd=/", "pwd=/",
    "MYSQL_PWD=/", "MYSQL_PWD: /", "MYSQL_PWD: /tmp/", "db_pwd: /tmp/", "pwd: /", "Pwd: /Users/",
    "db$MYSQL_PWD:/",
])
func passwortMitSchraegstrichVerschwindet(_ start: String) {
    #expect(!redact(start + fake(9) + ";x").contains(fake(9)))
}

/// Früher gab es hier Obergrenzen, ab denen der ganze Wert stehen blieb.
@Test(arguments: [1, 9, 21, 41, 1001, 5001, 20_000])
func langeFolgenLassenNichtsStehen(_ count: Int) {
    let end = "SCHLUSS" + "7x"
    let gap = String(repeating: " ", count: count)
    let slashes = String(repeating: "\\", count: count)
    func many(_ part: String) -> String { String(repeating: part, count: count) }
    let texts = [
        "password=" + gap + end, "password" + gap + "=" + end, "Authorization: Bearer" + gap + end,
        "Bearer" + gap + end + fake(20),
        "{" + slashes + "\"password" + slashes + "\":" + slashes + "\"" + end + slashes + "\"}",
        "password=\"" + many("a\\\"") + end + "\"", "password=\"" + many("a'") + end + "\"",
        "password=\"" + many("a\\n") + end + "\"", "password=" + many("a,") + end,
        "password=" + many("a") + end,
        "password" + many("_x") + "=" + end, "let password: " + many("X") + " = \"" + end + "\"",
        "db://" + many("u") + ":" + end + "@h", "db://u:" + many("a/") + end + "@h",
        pem("BEGIN", privateKey) + "\n" + many("a-") + end + "\n" + pem("END", privateKey),
        pem("BEGIN", privateKey) + many("\n-" + fake(16)) + "\n-" + end,
        pem("BEGIN", privateKey) + "\n" + gap + end + end,
    ]
    for text in texts {
        let once = redact(text)
        #expect(!once.contains(end), "\(text.prefix(40))")
        #expect(redact(once) == once, "\(text.prefix(40))")
    }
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
    let accessID = "AKIA" + fake(16, "Q2W3E4R5")
    #expect(redact(accessID + "sk-" + fake(28)) == removed + removed)
    let parts = [
        "password=", "token: ", "\"api_key\": \"", "'", "\"", "`", "\\\"", "\\", "\n", " ", ",",
        ";", "&", ")",
        "]", "[", ".", "@", ":", "/", "=", "://", "https://u:", removed, "[ENTFERNT", "Bearer ",
        "--password ", "--token", "_KEY=", "PWD=", "~/", "null", " | ", ":\\/\\/",
        "Authorization: Bearer ", "sk-", "ghp_", "eyJ", "Wort", fake(8), fake(40),
        pem("BEGIN", privateKey),
        pem("END", privateKey), "Authorization: Bearer Bearer ", "\\token: =", "password=[];", "-",
        "secret_", "**", "ä", "„", "“", "’", "\r", "\\ ", "-1", ".value", "\u{200b}",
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

private let ungewoehnlicheFolgen: [String] = [
    "„", "“", "’", "password=„", "password=„a", "password=„a“ ", "password=„a’“b",
    "„password“: “", "password='a'\"", "\"pw='a'\"", "\"--password\" \"", "key  ", "\\ ",
    "password=\\ ",
    "token: a\\n„Passwort“: „a ", "{token: „a", "\r", "password=\"a\r", "-1", "password-1.value",
    "password\u{200b}",
    pem("BEGIN", privateKey) + " und ",
    pem("BEGIN", privateKey) + " und " + pem("END", privateKey),
]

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
        "-----BEGIN ", "[ENTFERNT]", "_pass", "_pw", "pw=", "pass=", "eyey", "eyJ1", "eyJ1-",
        "sk-1", "xoxe.",
        "ghs_1", "bearer a1", "authorization:", "authorization: bearer ", "token: null | ",
        "token\\u003d",
        "\u{1b}[", "\\u001b[0m", "] ", "://u:", "hooks.slack.com/services/", "password=a. ",
        "password=\\\\\\\\'a", "PWD=/", "PWD=~/a\\n", "[]=]", "[]:]", ":\\/\\/", ":\\/\\/a:",
        "https:\\/\\/host:8080\\/a,",
        "https://host:8080/a,", "null | ", "--", "--password ", "--password \"", "--token null | ",
        "a_KEY=",
    ] + ungewoehnlicheFolgen)
func einMegabyteBrauchtNurLineareZeit(_ part: String) {
    // Der Text muss auch dann ganz gefiltert werden, wenn der ungünstige Teil davor steht.
    let openings =
        part.utf8.count < 3
        ? ["", "password=\"", "password=„", "db://u:", pem("BEGIN", privateKey)]
        : [part == "null | " ? "token: " : ""]
    for prefix in openings {
        let secret = "ghp" + "_" + fake(36)
        let name = prefix.debugDescription + " " + part.debugDescription
        let result = redactInLinearTime(name) {
            prefix + String(repeating: part, count: $0 / part.utf8.count) + "\n" + secret
        }
        #expect(!result.contains(secret), "\(name)")
    }
}
