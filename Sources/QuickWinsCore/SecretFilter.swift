/// Ersetzt Zugangsdaten durch `[ENTFERNT]` und lässt den übrigen Text unverändert.
///
/// Im Zweifel verschwindet etwas zu viel: Ein fehlendes Wort im Tagebuch ist harmlos, ein Schlüssel nicht.
/// Was erkannt wird und was nicht, steht in `docs/secret-filter.md`.
public func redact(_ text: String) -> String {
    var bytes = Array(text.utf8)
    var passes = 0
    // Beide Suchen lesen denselben Text, gelöscht wird, was eine von beiden findet. Nacheinander nähme die eine
    // der anderen den Namen weg oder verdeckte in `password.value="${DB_PASSWORD:-"…"}"` das innere Geheimnis.
    while true {
        let usual = secretRanges(in: bytes, isRare: false)
        let rare = secretRanges(in: bytes, isRare: true)
        // Finden beide dasselbe, ist auch danach für keine mehr etwas übrig. Sonst kann ein neuer Treffer
        // freiliegen. Deshalb ändert zweimal filtern nichts.
        if usual == rare {
            if usual.isEmpty, passes == 0 { return text }
            return String(decoding: replacing(usual, in: bytes), as: UTF8.self)
        }
        let ranges = disjoint(merged(usual, rare), in: bytes, scope: RedactionScope(passes))
        bytes = replacing(ranges, in: bytes)
        passes += 1
    }
}

/// Alles, was eine Suche samt ihren Wiederholungen findet, als getrennte Bereiche in `text` nach Anfang geordnet.
///
/// Von Hand geschrieben statt mit `NSRegularExpression`: ICU bricht bei zu tiefem Stapel ohne Fehlermeldung
/// ab, dann bliebe der Rest ungefiltert.
private func secretRanges(in text: [UInt8], isRare: Bool) -> [Range<Int>] {
    var found: [Range<Int>] = []
    var bytes = text
    var passes = 0
    var isChanged = true
    // Eine Ersetzung kann einen neuen Treffer freilegen. Übliche Texte brauchen höchstens drei Durchläufe. Mehr
    // braucht nur eine Kette, in der jeder Treffer den nächsten freilegt: Dann verschwinden ganze Zeilen,
    // zuletzt alles.
    while isChanged {
        isChanged = false
        // Zuerst Adressen: Danach steht in `https://x-access-token:…@host` kein Name mehr, der den Host mitnimmt.
        for step in [Scanner.urlCredentials, Scanner.secrets] {
            let hits = bytes.withUnsafeBufferPointer {
                step(Scanner(bytes: $0, isRare: isRare))()
            }
            if hits.isEmpty { continue }
            isChanged = true
            let ranges = disjoint(hits, in: bytes, scope: RedactionScope(passes))
            found = disjoint(
                merged(found, origins(of: ranges, replaced: found)), in: text, scope: .match)
            bytes = replacing(found, in: text)
        }
        passes += 1
    }
    return found
}

/// Rechnet Bereiche auf den Text zurück, in dem `replaced` noch nicht ersetzt war. Ein Bereich, der ein
/// eingesetztes `[ENTFERNT]` berührt, umfasst alles, was es ersetzt hat.
private func origins(of ranges: [Range<Int>], replaced: [Range<Int>]) -> [Range<Int>] {
    var next = 0
    var shift = 0
    func origin(_ position: Int, _ inside: (Range<Int>) -> Int) -> Int {
        while next < replaced.count,
            replaced[next].lowerBound - shift + marker.count <= position
        {
            shift += replaced[next].count - marker.count
            next += 1
        }
        return next < replaced.count && replaced[next].lowerBound - shift < position
            ? inside(replaced[next]) : position + shift
    }
    return ranges.map { range in
        let start = origin(range.lowerBound) { $0.lowerBound }
        return start..<origin(range.upperBound) { $0.upperBound }
    }
}

/// Nicht `private`, damit der Test die Stufen direkt prüfen kann.
enum RedactionScope {
    case match, line, text

    init(_ passes: Int) { self = passes < 2 ? .match : passes < 3 ? .line : .text }
}

/// Überschneidungen werden zu einem Bereich, angrenzende bleiben getrennt.
func disjoint(_ ranges: [Range<Int>], in bytes: [UInt8], scope: RedactionScope) -> [Range<Int>] {
    if scope == .text { return [0..<bytes.count] }
    let ranges = scope == .line ? lines(of: ranges, in: bytes) : ranges
    var result: [Range<Int>] = []
    for range in ranges where range.upperBound > result.last?.upperBound ?? 0 {
        if let last = result.last, range.lowerBound < last.upperBound {
            result[result.count - 1] = last.lowerBound..<range.upperBound
        } else {
            result.append(range)
        }
    }
    return result
}

private func replacing(_ ranges: [Range<Int>], in bytes: [UInt8]) -> [UInt8] {
    var result: [UInt8] = []
    result.reserveCapacity(bytes.count)
    var position = 0
    for range in ranges {
        result += bytes[position..<range.lowerBound]
        result += marker
        position = range.upperBound
    }
    return result + bytes[position...]
}

private func lines(of ranges: [Range<Int>], in bytes: [UInt8]) -> [Range<Int>] {
    var lines: [Range<Int>] = []
    var end = 0
    for range in ranges where range.upperBound > end {
        var start = max(range.lowerBound, end)
        while start > end, bytes[start - 1] != "\n" { start -= 1 }
        end = range.upperBound
        while end < bytes.count, bytes[end] != "\n" { end += 1 }
        lines.append(start..<end)
    }
    return lines
}

/// Beide Listen sind nach Anfang geordnet, das Ergebnis auch.
private func merged(_ first: [Range<Int>], _ second: [Range<Int>]) -> [Range<Int>] {
    if first.isEmpty { return second }
    if second.isEmpty { return first }
    var result: [Range<Int>] = []
    result.reserveCapacity(first.count + second.count)
    var i = 0
    for range in second {
        while i < first.count, first[i].lowerBound <= range.lowerBound {
            result.append(first[i])
            i += 1
        }
        result.append(range)
    }
    return result + first[i...]
}

private let schemes: [StaticString] = ["bearer", "basic", "token", "bot", "apikey"]
private let literals: [StaticString] = [
    "true", "false", "null", "nil", "none", "undefined", "string", "str", "int", "bool", "boolean",
    "number", "any", "include", "omit", "same-origin",
]
private let marker = Array("[ENTFERNT]".utf8)

/// Eigenschaften eines Bytes. Nachschlagen in einer Tabelle ist auch im Debug-Build schnell.
private struct ByteClass: OptionSet {
    let rawValue: UInt8

    static let digit = ByteClass(rawValue: 1)
    static let lower = ByteClass(rawValue: 2)
    static let upper = ByteClass(rawValue: 4)
    static let dash = ByteClass(rawValue: 8)
    static let base64 = ByteClass(rawValue: 16)
    static let space = ByteClass(rawValue: 32)
    static let quote = ByteClass(rawValue: 64)
    /// Satz- und Trennzeichen, die einen Wert beenden können.
    static let punctuation = ByteClass(rawValue: 128)

    static func of(_ byte: UInt8) -> ByteClass {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): .digit
        case UInt8(ascii: "a")...UInt8(ascii: "z"): .lower
        case UInt8(ascii: "A")...UInt8(ascii: "Z"): .upper
        default:
            if "-_".utf8.contains(byte) {
                .dash
            } else if "+/=".utf8.contains(byte) {
                .base64
            } else if " \t\n\r\u{b}\u{c}".utf8.contains(byte) {
                .space
            } else if "\"'`".utf8.contains(byte) {
                .quote
            } else if "&;,.()]{}>".utf8.contains(byte) {
                .punctuation
            } else {
                []
            }
        }
    }
}

private let letters: UInt8 = 6
private let alphanumerics: UInt8 = 7
private let wordBytes: UInt8 = 15
private let base64Bytes: UInt8 = 23
private let spaces: UInt8 = 32
private let quotes: UInt8 = 64
private let punctuation: UInt8 = 128

/// Wird einmal angelegt und nie verändert oder freigegeben.
private nonisolated(unsafe) let classTable: UnsafePointer<UInt8> = {
    let table = UnsafeMutablePointer<UInt8>.allocate(capacity: 256)
    for value in 0...255 {
        (table + value).initialize(to: ByteClass.of(UInt8(value)).rawValue)
    }
    return UnsafePointer(table)
}()

/// Bis auf die Adressen lesen alle Suchen denselben unveränderten Text. Ein Wert kann den nächsten Namen
/// verschlucken, etwa in `password: abc,api_key: …`. Deshalb sucht auch jede im Wert weiter statt dahinter.
/// Ein Fehlversuch darf nicht bis zum Textende lesen, sonst wächst die Zeit quadratisch.
/// Jede Suche liefert Bereiche nach Anfang geordnet.
private struct Scanner {
    let bytes: UnsafeBufferPointer<UInt8>
    let count: Int
    let classes = classTable
    let cache = Cache()
    /// Erkennt auch ungewöhnliche Schreibweisen: Werte wie „zwei Wörter“, `'a'"b"` und `ab"&c`, Namen wie
    /// `password.value`, `password-1`, „Passwort“ und `API  Key`, dazu `"--password" "…"` und `Bearer\ …`.
    let isRare: Bool

    /// Zuletzt gelesener Wert und Bearer-Text. Wer darin neu anfängt, endet an derselben Stelle.
    final class Cache {
        var value = 0..<0
        var bearer = 0..<0
        /// Je eines für doppelte und einfache typografische Anführungszeichen.
        var typographic = [(range: 0..<0, isClosed: false), (range: 0..<0, isClosed: false)]
    }

    init(bytes: UnsafeBufferPointer<UInt8>, isRare: Bool) {
        self.bytes = bytes
        self.isRare = isRare
        count = bytes.count
    }

    func secrets() -> [Range<Int>] {
        [knownKeys(), headers(), options(), assignments()]
            .reduce(merged(keyBlocks(), keyEndBlocks()), merged)
    }
}

// MARK: - Private Schlüssel

extension Scanner {
    /// Ohne BEGIN: Schlüsselzeilen direkt vor einem END-Marker samt Marker.
    /// Normaler Text davor bleibt, und ein allein erwähnter END-Marker bleibt stehen.
    func keyEndBlocks() -> [Range<Int>] {
        var found: [Range<Int>] = []
        var blockStart: Int?
        var lineStart = 0
        while lineStart < count {
            var lineEnd = lineStart
            var next = count
            while lineEnd < count {
                if let after = lineBreakEnd(at: lineEnd) {
                    next = after
                    break
                }
                lineEnd += 1
            }
            var markerStart: Int?
            var markerEnd = 0
            var j = lineStart
            while j < lineEnd {
                if bytes[j] == "-", has("-----END", at: j),
                    let end = keyLineEnd(from: j + 9), end <= lineEnd
                {
                    markerStart = j
                    markerEnd = end
                    break
                }
                j += 1
            }
            if let markerStart {
                let lineStartIsKey = isKeyLine(lineStart..<markerStart)
                if let start = blockStart ?? (lineStartIsKey ? lineStart : nil) {
                    found.append(start..<markerEnd)
                }
                blockStart = nil
            } else if isKeyLine(lineStart..<lineEnd) {
                if blockStart == nil { blockStart = lineStart }
            } else {
                blockStart = nil
            }
            lineStart = next
        }
        return found
    }

    /// Eine Zeile mit einem Schlüsselstück, das auch in einem abgeschnittenen Block zählt.
    private func isKeyLine(_ range: Range<Int>) -> Bool {
        var i = range.lowerBound
        while i < range.upperBound {
            guard classes[Int(bytes[i])] & base64Bytes != 0 else {
                i += 1
                continue
            }
            let start = i
            var seen: UInt8 = 0
            while i < range.upperBound, classes[Int(bytes[i])] & base64Bytes != 0 {
                seen |= classes[Int(bytes[i])]
                i += 1
            }
            let length = i - start
            if length >= 40, seen & letters == letters { return true }
            if length >= 16, seen & ~letters != 0 { return true }
            if length >= 12, seen & 1 != 0, seen & 16 != 0 { return true }
        }
        return false
    }

    /// Mit Ende bis zum Ende, ohne Ende (abgeschnittene Ausgabe) alle Zeilen, die nach Schlüssel aussehen.
    /// Steht zwischen Anfang und Ende nur normaler Text, verschwindet nur der Anfang.
    func keyBlocks() -> [Range<Int>] {
        var found: [Range<Int>] = []
        var i = 0
        while i < count {
            guard bytes[i] == "-", has("-----BEGIN ", at: i),
                let header = keyLineEnd(from: i + 11)
            else {
                i += 1
                continue
            }
            var limit = header
            var close: Int?
            while limit < count {
                if bytes[limit] == "-" {
                    if has("-----BEGIN", at: limit) { break }
                    if has("-----END", at: limit) {
                        close = keyLineEnd(from: limit + 9)
                        break
                    }
                }
                limit += 1
            }
            let end =
                close.map { isProse(header..<limit) ? header : $0 }
                ?? keyBodyEnd(from: header, limit: limit)
            found.append(i..<end)
            i = end
        }
        return found
    }

    /// Ende von `… PRIVATE KEY-----` oder `… PRIVATE KEY BLOCK-----`.
    private func keyLineEnd(from start: Int) -> Int? {
        var i = start
        while i < count, i < start + 100,
            classes[Int(bytes[i])] & 5 != 0 || bytes[i] == " "
        { i += 1 }
        guard has("-----", at: i), ends("PRIVATE KEY", at: i) || ends("PRIVATE KEY BLOCK", at: i)
        else { return nil }
        return i + 5
    }

    /// Nur Wörter in üblicher Schreibweise und Zahlen, in jeder Zeile mit Text auch ein kleingeschriebenes Wort.
    /// Im Zweifel `false`, denn auch von einem gekürzten Schlüssel darf nichts stehen bleiben.
    private func isProse(_ range: Range<Int>) -> Bool {
        var i = range.lowerBound
        var isFirstLine = true
        var words = 0
        var hasLowerWord = false
        var isText = false
        while i < range.upperBound {
            if let next = lineBreakEnd(at: i) {
                // Ein einzelnes Wort in einer eigenen Zeile kann die letzte Zeile eines Schlüssels sein.
                if words > 0, !hasLowerWord || (words == 1 && !isFirstLine) { return false }
                isFirstLine = false
                words = 0
                hasLowerWord = false
                i = next
                continue
            }
            if let next = ansiEnd(from: i) {
                i = next
                continue
            }
            // Zeichen aus Base64 und Auslassungen
            if "+/=".utf8.contains(bytes[i]) || has("...", at: i) || has("…", at: i) {
                return false
            }
            let start = i
            while i < range.upperBound, classes[Int(bytes[i])] == 4 { i += 1 }
            let lower = i
            while i < range.upperBound, classes[Int(bytes[i])] == 2 { i += 1 }
            if i > start {
                if lower - start > 1, i > lower { return false }
                words += 1
                if lower == start, i - start >= 3 {
                    hasLowerWord = true
                    isText = true
                }
            } else {
                while i < range.upperBound, classes[Int(bytes[i])] == 1 { i += 1 }
            }
            if i == start {
                i += 1
            } else if i - start >= 40
                || (i < range.upperBound && classes[Int(bytes[i])] & alphanumerics != 0)
            {
                return false
            }
        }
        // Auch die letzte Zeile vor END prüfen, wenn kein Umbruch dazwischensteht.
        if words > 0, !hasLowerWord || (words == 1 && !isFirstLine) { return false }
        return isText && (words == 0 || hasLowerWord)
    }

    private func keyBodyEnd(from start: Int, limit: Int) -> Int {
        var end = start
        var line = start
        var skipped = 0
        var bodyWords = 0
        while line < limit {
            var words = 0
            var lastRun = line..<line
            var firstQuoteRun: Range<Int>?
            var longRun: Int?
            var isCertain = false
            var i = line
            var next = limit
            var isInWord = false
            while i < limit {
                if let after = lineBreakEnd(at: i) {
                    next = min(after, limit)
                    break
                }
                let kind = classes[Int(bytes[i])]
                if kind & spaces != 0 {
                    isInWord = false
                    i += 1
                    continue
                }
                if !isInWord { words += 1 }
                isInWord = true
                guard kind & base64Bytes != 0 else {
                    if kind & quotes != 0, firstQuoteRun == nil, !lastRun.isEmpty {
                        firstQuoteRun = lastRun
                    }
                    i += 1
                    continue
                }
                let run = i
                var seen: UInt8 = 0
                while i < limit, classes[Int(bytes[i])] & base64Bytes != 0 {
                    seen |= classes[Int(bytes[i])]
                    i += 1
                }
                lastRun = run..<i
                let isMixed = seen & letters == letters
                if i - run >= 40, isMixed {
                    longRun = i
                    isCertain = true
                } else if i - run >= 16, seen & ~letters != 0 {
                    longRun = i
                }
            }
            if let longRun, skipped == 0 || isCertain {
                end = longRun
                skipped = 0
                bodyWords = words
            } else if bodyWords > 0, skipped == 0, words == bodyWords, !lastRun.isEmpty {
                // Kurze letzte Zeile mit gleichem Aufbau wie die davor.
                return (firstQuoteRun ?? lastRun).upperBound
            } else if line > start || words > 0 {
                // Kopfzeilen wie `Proc-Type` oder `Version`, Leerzeilen und Auslassungen.
                skipped += 1
                if skipped > 6 { return end }
            }
            line = next
        }
        return end
    }

    /// Echter Zeilenumbruch oder einer, der in JSON, einer URL oder HTML als Text steht.
    private func lineBreakEnd(at i: Int) -> Int? {
        switch bytes[i] {
        case "\n", "\r":
            return has("\r\n", at: i) ? i + 2 : i + 1
        case "\\":
            var slashEnd = i
            while slashEnd < count, slashEnd - i < 8, bytes[slashEnd] == "\\" { slashEnd += 1 }
            guard slashEnd < count, bytes[slashEnd] != "\\" else { return nil }
            if hasIgnoringCase("r", at: slashEnd) {
                let afterR = slashEnd + 1
                let secondSlashes = backslashesEnd(from: afterR)
                if secondSlashes > afterR, secondSlashes < count,
                    hasIgnoringCase("n", at: secondSlashes)
                {
                    return secondSlashes + 1
                }
                return afterR
            }
            if hasIgnoringCase("n", at: slashEnd) { return slashEnd + 1 }
            for text in ["u000a", "u000d"] as [StaticString]
            where hasIgnoringCase(text, at: slashEnd) {
                return slashEnd + text.utf8CodeUnitCount
            }
            return nil
        case "%":
            if hasIgnoringCase("%0d%0a", at: i) { return i + 6 }
            return hasIgnoringCase("%0a", at: i) || hasIgnoringCase("%0d", at: i) ? i + 3 : nil
        case "<": return has("<br", at: i) ? i + 3 : nil
        default: return nil
        }
    }
}

// MARK: - URLs

extension Scanner {
    /// `nutzer:passwort@`, auch mit `@` oder `/` im Passwort. Ohne Doppelpunkt zählt nur ein langer Wert.
    func urlCredentials() -> [Range<Int>] {
        var found: [Range<Int>] = []
        var i = 0
        while i < count {
            guard bytes[i] == ":", let start = addressStart(at: i) else {
                i += 1
                continue
            }
            i = start
            while i < count, !endsURLPart(at: i), !":@/".utf8.contains(bytes[i]) {
                if i == start, bytes[i] == "[", !isMarker(at: i) { break }  // IPv6-Adresse
                i += 1
            }
            guard i < count else { break }
            if bytes[i] == "@", i - start >= 20 {
                found.append(start..<i)
            } else if bytes[i] == ":", addressStart(at: i) == nil, !isPort(at: i + 1),
                let end = passwordEnd(from: i + 1)
            {
                found.append(start..<end)
                i = end
            }
        }
        return found
    }

    /// Hinter `://` oder der JSON-Schreibweise `:\/\/`.
    private func addressStart(at i: Int) -> Int? {
        if has("://", at: i) { return i + 3 }
        return has(":\\/\\/", at: i) ? i + 5 : nil
    }

    private func endsURLPart(at i: Int) -> Bool {
        spaceLength(at: i) > 0 || bytes[i] == "\"" || bytes[i] == "<"
            || bytes[i] == ">"
    }

    private func isPort(at start: Int) -> Bool {
        var i = start
        while i < count, i < start + 5, classes[Int(bytes[i])] & 1 != 0 { i += 1 }
        return i > start && i < count && ("/?#".utf8.contains(bytes[i]) || has("\\/", at: i))
    }

    /// Letztes `@` im ersten Abschnitt zwischen Schrägstrichen, der eines enthält.
    private func passwordEnd(from start: Int) -> Int? {
        var i = start
        var end: Int?
        while i < count, !endsURLPart(at: i) {
            switch bytes[i] {
            case "@": end = i
            case "/": if end != nil { return end }
            case ":": if addressStart(at: i) != nil { return end }
            default: break
            }
            i += 1
        }
        return end
    }
}

// MARK: - Schlüssel mit bekanntem Format

/// Zusammenhängende Zeichen aus `[A-Za-z0-9_-]`. Wird nur einmal je Lauf gelesen, auch bei vielen Anfängen darin.
private struct WordRun {
    var end = 0
    var lastDigit = -1
    var lastUpper = -1
    var lastLower = -1
    /// Anfang der letzten 16 Zeichen ohne Strich.
    var lastLongPart = -1
}

extension Scanner {
    /// Formate nach den Gitleaks-Regeln v8.30.1 und den Seiten der Anbieter, geprüft am 25.12.2026.
    func knownKeys() -> [Range<Int>] {
        var found: [Range<Int>] = []
        var run = WordRun()
        var i = 0
        while i < count {
            if let end = knownKeyEnd(at: i, run: &run) {
                let start = has("hooks", at: i) ? webhookStart(at: i) ?? i : i
                found.append(start..<end)
                i = end
            } else {
                i += 1
            }
        }
        return found
    }

    private func knownKeyEnd(at i: Int, run: inout WordRun) -> Int? {
        switch bytes[i] {
        case "s", "r":
            guard i + 3 < count, bytes[i + 1] == "k" else { return nil }
            if bytes[i + 2] == "_" {
                return stripeEnd(at: i, isSeparate: isBoundary(at: i))
            }
            // Anthropic, OpenAI und andere mit diesem Anfang
            guard bytes[i] == "s", bytes[i + 2] == "-" else {
                return nil
            }
            read(&run, at: i)
            guard run.end - i >= 23, run.lastDigit > i else { return nil }
            if has("sk-ant-", at: i) || has("T3Blbk", at: i + 23) { return run.end }
            // Die übrigen Bedingungen unterscheiden Schlüssel von CSS-Klassen wie `sk-toggleable-2-content`.
            guard run.lastLongPart >= i + 3 || (run.lastUpper > i && run.lastLower > i + 2) else {
                return nil
            }
            let isLongPrefix =
                has("sk-proj-", at: i) || has("sk-svcacct-", at: i) || has("sk-admin-", at: i)
                || has("sk-or-v1-", at: i)
            return isLongPrefix || isBoundary(at: i) ? run.end : nil
        case "g":
            if has("github_pat_", at: i) { return end(from: i + 11, of: wordBytes, atLeast: 20) }
            guard i + 4 < count, bytes[i + 1] == "h",
                bytes[i + 3] == "_",
                "pousr".utf8.contains(bytes[i + 2])
            else { return nil }
            // `ghs_<App-ID>_<JWT>`
            var token = i + 4
            while token < count, classes[Int(bytes[token])] & 1 != 0 { token += 1 }
            if token < count, bytes[token] == "_" { token += 1 }
            if has("eyJ", at: token) { return jwtEnd(from: token) }
            return end(from: i + 4, of: alphanumerics, atLeast: 20)
        case "A":
            if has("AIza", at: i) { return end(from: i + 4, of: wordBytes, atLeast: 35) }
            if has("ABSK", at: i), let end = end(from: i + 4, of: base64Bytes, atLeast: 40) {
                return end
            }
            if has("AQ.", at: i), let end = end(from: i + 3, of: wordBytes, atLeast: 30) {
                // Ohne die Mischung träfe das auch `FAQ.langer-abschnitt`.
                return contains([1, 2, 4], in: i + 3..<end) ? end : nil
            }
            let isAccessID =
                has("AKIA", at: i) || has("ASIA", at: i) || has("ABIA", at: i) || has("ACCA", at: i)
                || (has("A3T", at: i) && i + 3 < count && classes[Int(bytes[i + 3])] & 5 != 0)
            guard isAccessID, i + 20 <= count else { return nil }
            for position in i + 4..<i + 20 {
                let isBase32 =
                    classes[Int(bytes[position])] & 4 != 0
                    || (UInt8(ascii: "2")...UInt8(ascii: "7")).contains(bytes[position])
                if !isBase32 { return nil }
            }
            return i + 20
        case "b":
            return has("bedrock-api-key-", at: i)
                ? end(from: i + 16, of: base64Bytes, atLeast: 20) : nil
        case "G":
            return has("GOCSPX-", at: i) ? end(from: i + 7, of: wordBytes, atLeast: 20) : nil
        case "y":
            guard has("ya29.", at: i), let end = end(from: i + 5, of: wordBytes, atLeast: 20) else {
                return nil
            }
            return dottedEnd(from: end, parts: .max)
        case "1":
            return has("1//0", at: i) ? end(from: i + 4, of: wordBytes, atLeast: 30) : nil
        case "x":
            let start = has("xoxe.", at: i) ? i + 5 : i
            guard
                has("xapp-", at: start) || has("xwfp-", at: start)
                    || (has("xox", at: start) && start + 4 < count
                        && classes[Int(bytes[start + 3])] & 2 != 0
                        && bytes[start + 4] == "-")
            else { return nil }
            read(&run, at: start)
            return run.end - start >= 15 && run.lastDigit > start ? run.end : nil
        case "w":
            return has("whsec_", at: i) ? end(from: i + 6, of: base64Bytes, atLeast: 20) : nil
        case "h":
            return webhookStart(at: i).flatMap { start in
                var end = start
                while end < count, classes[Int(bytes[end])] & 31 != 0 || has("\\/", at: end) {
                    end += 1
                }
                return end - start >= 20 ? end : nil
            }
        case "e":
            guard has("eyJ", at: i) else { return nil }
            read(&run, at: i)
            guard run.end - i >= 20 else { return nil }
            let hasSecondPart = has(".ey", at: run.end)
            // Ohne die Bedingungen träfe das auch Namen wie `KeyJournalEntryListView`.
            guard hasSecondPart || (run.lastDigit > i && (run.end - i >= 60 || isBoundary(at: i)))
            else {
                return nil
            }
            return dottedEnd(from: run.end, parts: 4)
        default: return nil
        }
    }

    private func stripeEnd(at i: Int, isSeparate: Bool) -> Int? {
        var start = i + 3
        if has("org_", at: start) { start += 4 }
        guard has("live_", at: start) || has("test_", at: start) || has("prod_", at: start),
            let end = end(from: start + 5, of: alphanumerics, atLeast: 10)
        else { return nil }
        // `disk_test_integration.py` ist kein Schlüssel.
        let hasDigit = contains([1], in: start + 5..<end)
        return end - start >= 29
            || (hasDigit && (isSeparate || contains([2, 4], in: start + 5..<end))) ? end : nil
    }

    private func jwtEnd(from start: Int) -> Int {
        var end = start
        while end < count, classes[Int(bytes[end])] & wordBytes != 0 { end += 1 }
        return dottedEnd(from: end, parts: 4)
    }

    private func dottedEnd(from start: Int, parts: Int) -> Int {
        var end = start
        var parts = parts
        while parts > 0, end + 1 < count, bytes[end] == ".",
            classes[Int(bytes[end + 1])] & wordBytes != 0
        {
            end += 1
            while end < count, classes[Int(bytes[end])] & wordBytes != 0 { end += 1 }
            parts -= 1
        }
        return end
    }

    /// Anfang der Kennung in einer Slack-Webhook-Adresse, die Adresse selbst bleibt stehen.
    private func webhookStart(at i: Int) -> Int? {
        guard has("hooks.slack.com", at: i) else { return nil }
        for path in [
            "/services/", "/workflows/", "/triggers/", "\\/services\\/", "\\/workflows\\/",
            "\\/triggers\\/",
        ] as [StaticString] where has(path, at: i + 15) {
            return i + 15 + path.utf8CodeUnitCount
        }
        return nil
    }

    private func read(_ run: inout WordRun, at start: Int) {
        guard start >= run.end else { return }
        run = WordRun()
        var i = start
        var part = start
        while i < count {
            let kind = classes[Int(bytes[i])]
            if kind & wordBytes == 0 { break }
            if kind == 1 { run.lastDigit = i }
            if kind == 2 { run.lastLower = i }
            if kind == 4 { run.lastUpper = i }
            i += 1
            if kind == 8 { part = i }
            if i - part >= 16 { run.lastLongPart = i - 16 }
        }
        run.end = i
    }

    /// Davor steht kein Buchstabe und keine Ziffer. Escapes und Farbcodes zählen nicht als Text.
    private func isBoundary(at i: Int) -> Bool {
        guard i > 0, classes[Int(bytes[i - 1])] & alphanumerics != 0 else { return true }
        if i >= 2, bytes[i - 2] == "\\", "nrtfbv0".utf8.contains(bytes[i - 1]) {
            return true
        }
        if isHex(i - 2, i) {
            if i >= 3, bytes[i - 3] == "%" { return true }
            if ends("\\x", at: i - 2) { return true }
            if isHex(i - 4, i - 2), hasIgnoringCase("\\u", at: i - 6) { return true }
        }
        return ansiStart(before: i) != nil
    }

    private func isHex(_ start: Int, _ end: Int) -> Bool {
        guard start >= 0 else { return false }
        for i in start..<end {
            let lower = bytes[i] | 0x20
            let isLetter = lower >= UInt8(ascii: "a") && lower <= UInt8(ascii: "f")
            if classes[Int(bytes[i])] & 1 == 0, !isLetter { return false }
        }
        return true
    }
}

// MARK: - Header

extension Scanner {
    /// Mit `Authorization` davor zählt jeder Wert nach dem Schema, sonst nur ein langer.
    func headers() -> [Range<Int>] {
        var found: [Range<Int>] = []
        var i = 0
        while i < count {
            var range: Range<Int>?
            switch bytes[i] {
            case "a", "A":
                if hasIgnoringCase("authorization", at: i) { range = authorization(from: i + 13) }
            case "b", "B":
                if hasIgnoringCase("bearer", at: i) { range = bearer(from: i + 6) }
            default: break
            }
            if let range {
                if !(range.count == marker.count && isMarker(at: range.lowerBound)) {
                    found.append(range)
                }
                i = max(i + 1, range.lowerBound)
            } else {
                i += 1
            }
        }
        return found
    }

    private func authorization(from start: Int) -> Range<Int>? {
        var i = start
        while i < count {
            let kind = classes[Int(bytes[i])]
            if isRare, let quote = typographicQuote(at: i) {
                i = quote.end
                continue
            }
            guard kind & quotes != 0 || "\\]*".utf8.contains(bytes[i]) else { break }
            i += 1
        }
        i = gapEnd(from: i)
        guard let separator = separatorEnd(at: i) else { return nil }
        let start = gapEnd(from: separator)
        i = openingQuoteEnd(from: start)
        var hasScheme = false
        while let next = schemeEnd(at: i) {
            hasScheme = true
            i = next
        }
        if hasScheme { i = openingQuoteEnd(from: i) }
        let end = valueEnd(from: i)
        let length = end - (typographicQuote(at: start) == nil ? i : start)
        guard end > i, hasScheme || length >= 40 || (length >= 16 && contains([1], in: i..<end))
        else { return nil }
        return i..<end
    }

    private func schemeEnd(at i: Int) -> Int? {
        for scheme in schemes where hasIgnoringCase(scheme, at: i) {
            let end = i + scheme.utf8CodeUnitCount
            let next = gapEnd(from: end)
            return next > end ? next : nil
        }
        return nil
    }

    private func bearer(from start: Int) -> Range<Int>? {
        var i = gapEnd(from: start)
        if let separator = separatorEnd(at: i) { i = gapEnd(from: separator) }
        guard i > start else { return nil }
        i = openingQuoteEnd(from: i)
        if !cache.bearer.contains(i) {
            var end = i
            while end < count,
                classes[Int(bytes[end])] & 31 != 0 || bytes[end] == "." || bytes[end] == "~"
            { end += 1 }
            cache.bearer = i..<end
        }
        let end = cache.bearer.upperBound
        guard end - i >= 40 || (end - i >= 16 && contains([1], in: i..<end)) else { return nil }
        return i..<max(end, valueEnd(from: i))
    }

    private func openingQuoteEnd(from i: Int) -> Int {
        if isRare, let quote = typographicQuote(at: i) { return quote.end }
        let end = backslashesEnd(from: i)
        return end < count && classes[Int(bytes[end])] & quotes != 0 ? end + 1 : i
    }
}

// MARK: - Schalter in Befehlen

extension Scanner {
    /// `--password …`, auch als Liste `["--password", "…"]`. Mit `=` ist es eine Zuweisung.
    func options() -> [Range<Int>] {
        var found: [Range<Int>] = []
        var i = 0
        while i < count {
            guard bytes[i] == "-" else {
                i += 1
                continue
            }
            let option = i
            while i < count, classes[Int(bytes[i])] & wordBytes != 0 { i += 1 }
            guard has("--", at: option), secretName(endingAt: i, isEquals: true, value: i),
                !(["--no-", "--show-", "--ask-"] as [StaticString]).contains(where: {
                    hasIgnoringCase($0, at: option)
                }),
                let start = optionValueStart(from: i)
            else { continue }
            let (range, _, resume) = value(from: start)
            if let range, !(range.count == marker.count && isMarker(at: range.lowerBound)) {
                found.append(range)
            }
            i = resume
        }
        return found
    }

    /// `nil`, wenn kein Wert folgt, sondern ein Schalter, ein Shell-Zeichen oder das Zeilenende.
    private func optionValueStart(from end: Int) -> Int? {
        var i = gapEnd(from: end)
        let quote = backslashesEnd(from: end)
        let typographic = isRare ? typographicQuote(at: quote)?.end : nil
        if quote < count, bytes[quote] == "\"" || bytes[quote] == "'" || typographic != nil {
            let close = typographic ?? quote + 1
            i = gapEnd(from: close)
            guard i < count, bytes[i] == "," || (isRare && i > close) else { return nil }
            if bytes[i] == "," { i = gapEnd(from: i + 1) }
            let content = openingQuoteEnd(from: i)
            return content > i && content < count && bytes[content] != "-" ? i : nil
        }
        guard i > end else { return nil }
        // Der Befehl geht nach `\` in der nächsten Zeile weiter, auch in JSON.
        for next in ["\\\n", "\\\r\n", "\\\\\\n"] as [StaticString] where has(next, at: i) {
            i = gapEnd(from: i + next.utf8CodeUnitCount)
            break
        }
        guard i < count, !"-<>|&;)".utf8.contains(bytes[i]), separatorEnd(at: i) == nil,
            lineBreakEnd(at: i) == nil
        else { return nil }
        return i
    }
}

// MARK: - Zuweisungen

extension Scanner {
    /// `password=…`, `API_KEY: …`, `"clientSecret": "…"`. Gesucht wird das Trennzeichen, der Name steht davor.
    func assignments() -> [Range<Int>] {
        var found: [Range<Int>] = []
        var i = 0
        // Ende des vorigen Trennzeichens. Die Suche nach dem Namen geht nie davor zurück, sonst liest sie
        // denselben Text für jedes Trennzeichen neu.
        var floor = 0
        // Ende des letzten Werts ohne Anführungszeichen und die Stelle, an der noch ein `=` dazu folgen kann:
        // `let token: String = "…"`.
        var valueStop = 0
        var follow = -1
        while i < count {
            let byte = bytes[i]
            guard
                byte == ":" || byte == "=" || byte == "\\"
            else {
                i += 1
                continue
            }
            guard let next = separatorEnd(at: i) else {
                // `==`, `::` und `://` als Ganzes überspringen.
                i += 1
                while i < count, bytes[i] == byte, byte != "\\" { i += 1 }
                continue
            }
            var resume = next
            let isFollowing = i == follow
            if isFollowing || isOpenQuote(after: next, inside: i < valueStop)
                || (secretName(before: i, floor: floor, value: next)
                    && !isFolder(separator: i, value: next))
            {
                let (range, end, start) = value(from: next)
                if let range, !(range.count == marker.count && isMarker(at: range.lowerBound)) {
                    found.append(range)
                }
                resume = start
                if end != valueStop, byte == ":" || isFollowing {
                    let equals = gapEnd(from: end)
                    follow = equals < count && bytes[equals] == "=" ? equals : -1
                }
                if start < end { valueStop = end }
            }
            floor = resume
            i = resume
        }
        return found
    }

    /// `{value: "…"}` als Wert eines geheimen Namens: Der gelöschte Teil endet vor oder in den Anführungszeichen.
    private func isOpenQuote(after separator: Int, inside: Bool) -> Bool {
        guard inside else { return false }
        let start = gapEnd(from: separator)
        return openingQuoteEnd(from: start) > start
    }

    /// `:`, `=`, `:=`, `=>` und die JSON-Schreibweisen `\u003a` und `\u003d`.
    private func separatorEnd(at i: Int) -> Int? {
        guard i < count else { return nil }
        let next = i + 1 < count ? bytes[i + 1] : 0
        switch bytes[i] {
        case ":":
            if next == ":" || has("://", at: i) { return nil }
            return next == "=" ? i + 2 : i + 1
        case "=":
            if next == "=" { return nil }
            return next == ">" ? i + 2 : i + 1
        case "\\":
            return hasIgnoringCase("\\u003d", at: i) || hasIgnoringCase("\\u003a", at: i)
                ? i + 6 : nil
        default: return nil
        }
    }

    private func secretName(before separator: Int, floor: Int, value: Int) -> Bool {
        var end = separator
        // `?=`, `??=`, `||=`, `+=`
        while end > floor, "?|+".utf8.contains(bytes[end - 1]) { end -= 1 }
        while end > floor {
            let byte = bytes[end - 1]
            if byte == " " || byte == "\t" || byte == "*"
                || byte == "\\" || classes[Int(byte)] & quotes != 0
            {
                end -= 1
            } else if end > 1, byte == 0xA0, bytes[end - 2] == 0xC2 {
                end -= 2
            } else if isRare,
                let start = typographicQuoteStart(before: end) ?? zeroWidthStart(before: end)
            {
                end = start
            } else if byte == "]" {
                // `["password"]`, `$x[password]`, `Secret Access Key [None]`
                end -= 1
                if end > 0, classes[Int(bytes[end - 1])] & quotes != 0 { continue }
                if secretName(endingAt: end, isEquals: true, value: value) { return true }
                let limit = max(floor, end - 64)
                while end > limit, bytes[end - 1] != "[",
                    bytes[end - 1] != "\n"
                { end -= 1 }
                guard end > floor, bytes[end - 1] == "[" else { return false }
                end -= 1
            } else if let start = ansiStart(before: end) {
                end = start
            } else {
                break
            }
        }
        return secretName(endingAt: end, isEquals: bytes[separator] != ":", value: value)
    }

    private func secretName(endingAt end: Int, isEquals: Bool, value: Int) -> Bool {
        // `password.value`
        let end = isRare && endsIgnoringCase(".value", at: end) ? end - 6 : end
        if secretWord(endingAt: end, isEquals: isEquals, value: value) { return true }
        // Zusätze nach einem Unterstrich: `SECRET_KEY_BASE`, aber nicht `token_count`.
        var start = end
        while start > 0, classes[Int(bytes[start - 1])] & alphanumerics != 0 { start -= 1 }
        guard start > 0, bytes[start - 1] == "_" else { return false }
        for suffix in [
            "count", "type", "limit", "usage", "budget", "ttl", "uri", "url", "name", "file",
            "path", "length",
            "policy",
        ] as [StaticString]
        where end - start == suffix.utf8CodeUnitCount && hasIgnoringCase(suffix, at: start) {
            return false
        }
        while start > 0, classes[Int(bytes[start - 1])] & wordBytes != 0 {
            start -= 1
            if bytes[start] == "_", secretWord(endingAt: start, isEquals: isEquals, value: value) {
                return true
            }
        }
        return false
    }

    private func secretWord(endingAt end: Int, isEquals: Bool, value: Int) -> Bool {
        var end = end
        let number = end
        while end > 0, classes[Int(bytes[end - 1])] & 1 != 0 { end -= 1 }
        // `password-1`
        if isRare, end < number, end > 0, bytes[end - 1] == "-" { end -= 1 }
        guard end > 1 else { return false }
        func hasAny(_ words: [StaticString]) -> Bool {
            for word in words where endsIgnoringCase(word, at: end) { return true }
            return false
        }
        /// Kurze Namen nur als eigenes Wort: `DB_PASS`, `smtpPass`, nicht `bypass`.
        func isWord(_ start: Int) -> Bool {
            isBoundary(at: start)
                || (classes[Int(bytes[start])] == 4 && classes[Int(bytes[start - 1])] == 2)
        }
        switch bytes[end - 1] | 0x20 {
        case "d":
            if endsIgnoringCase("passwd", at: end) {
                return !ends("etc/", at: end - 6)
            }
            if endsIgnoringCase("password", at: end) { return true }
            return endsIgnoringCase("pwd", at: end) && isWord(end - 3)
        case "t": return hasAny(["secret", "passwort", "kennwort"])
        case "n": return hasAny(["token"])
        case "e": return hasAny(["passphrase"])
        case "w":
            return endsIgnoringCase("pw", at: end) && isWord(end - 2)
        case "s":
            if hasAny(["credentials"]) { return true }
            guard endsIgnoringCase("pass", at: end), isWord(end - 4) else { return false }
            // `pass: 12` steht in Testergebnissen.
            let isPart =
                end > 4
                && (bytes[end - 5] == "_"
                    || classes[Int(bytes[end - 5])] & letters != 0)
            return isEquals || isPart
        case "l":
            if hasAny(["credential"]) { return true }
            for word in ["schlüssel", "schluessel"] as [StaticString]
            where endsIgnoringCase(word, at: end) {
                end = separatedEnd(end - word.utf8CodeUnitCount)
                return hasAny(["api"])
            }
            return false
        case "y":
            guard endsIgnoringCase("key", at: end) else { return false }
            end = separatedEnd(end - 3)
            if hasAny([
                "api", "access", "private", "secret", "signing", "encryption", "auth", "master",
                "stripe",
            ]) {
                return true
            }
            if endsIgnoringCase("app", at: end), isWord(end - 3) { return true }
            // Jeder andere Name auf `_KEY`. Diese hier sind üblicherweise harmlos, dann zählt der Wert.
            guard end > 0, bytes[end] == "_", classes[Int(bytes[end - 1])] & alphanumerics != 0
            else { return false }
            for word in [
                "primary", "public", "foreign", "cache", "sort", "partition", "unique",
                "composite", "range", "row", "object", "index", "group", "publishable",
            ] as [StaticString]
            where endsIgnoringCase(word, at: end) && isWord(end - word.utf8CodeUnitCount) {
                return looksSecret(from: value)
            }
            return true
        default: return false
        }
    }

    private func separatedEnd(_ end: Int) -> Int {
        var end = end
        while end > 0, "_-. ".utf8.contains(bytes[end - 1]) {
            end -= 1
            if !isRare { break }
        }
        return end
    }

    /// Mindestens 16 Zeichen mit Buchstaben und Ziffern.
    private func looksSecret(from start: Int) -> Bool {
        let start = openingQuoteEnd(from: gapEnd(from: start))
        var i = start
        while i < count, i < start + 200, classes[Int(bytes[i])] & 31 != 0 || bytes[i] == "." {
            i += 1
        }
        return i - start >= 16 && contains([1, letters], in: start..<i)
    }

    /// `PWD=/…` und `$PWD:/…` meinen in der Shell den Arbeitsordner. In `UID=n;PWD=/…` kann es ein Passwort sein.
    private func isFolder(separator: Int, value: Int) -> Bool {
        let isColon = bytes[separator] == ":"
        let path = isColon ? gapEnd(from: value) : value
        guard path < count, bytes[path] == "/" || bytes[path] == "~" else { return false }
        var end = separator
        if isColon, end > 0, classes[Int(bytes[end - 1])] & quotes != 0 { end -= 1 }
        guard ends("PWD", at: end) || (isColon && ends("pwd", at: end)) else { return false }
        let name = end - 3
        if isColon {
            if name > 0, bytes[name - 1] == "$" { return true }
            guard end == separator, isBoundary(at: name), name == 0 || bytes[name - 1] != "_" else {
                return false
            }
            return
                ([
                    "/Users/", "/home/", "/private/", "/var/", "/tmp", "/opt/", "/root",
                    "/workspace", "~/",
                ] as [StaticString]).contains { has($0, at: path) }
        }
        guard
            bytes[path] == "/" || path + 1 == count || bytes[path + 1] == "/"
                || spaceLength(at: path + 1) > 0
        else { return false }
        var start = name
        while start > 0, bytes[start - 1] == " " || bytes[start - 1] == "\t" { start -= 1 }
        if start > 0, "_-;&?,".utf8.contains(bytes[start - 1]), !ends("&&", at: start) {
            guard bytes[start - 1] == ";" else { return false }
            var before = start - 1
            while before > 0, before > start - 64, bytes[before - 1] != ";",
                spaceLength(at: before - 1) == 0
            {
                before -= 1
            }
            if !isShellVariable(at: before) { return false }
        }
        let close = valueEnd(from: path)
        guard close < count, bytes[close] == ";" else { return true }
        let after = has("; ", at: close) ? close + 2 : close + 1
        return !isParameter(at: after) || isShellVariable(at: after)
    }

    private func isShellVariable(at start: Int) -> Bool {
        (["HOME=", "SHELL=", "OLDPWD=", "PATH=", "TMPDIR=", "LOGNAME=", "LANG=", "TERM=", "SHLVL="]
            as [StaticString]).contains { has($0, at: start) }
    }

    /// Bereich des Werts, `nil` bei leeren Werten und Typen, sein Ende und die Stelle, an der die Suche weitergeht:
    /// ohne Anführungszeichen schon im Wert, er kann weitere Namen enthalten.
    private func value(from start: Int) -> (range: Range<Int>?, end: Int, resume: Int) {
        var i = gapEnd(from: start)
        if has("**", at: i) { i = gapEnd(from: i + 2) }
        // In `${DB_PASSWORD:-\"…\"}` steht ein maskiertes Anführungszeichen hinter `:-`.
        if i < count, bytes[i] == "-" {
            let afterDash = backslashesEnd(from: i + 1)
            if afterDash > i + 1, afterDash < count, classes[Int(bytes[afterDash])] & quotes != 0 {
                i += 1
            }
        }
        guard i < count else { return (nil, count, count) }

        let quote = backslashesEnd(from: i)
        if quote < count, classes[Int(bytes[quote])] & quotes != 0 {
            var content = quote + 1
            // Dreifache Anführungszeichen
            if content + 1 < count, bytes[content] == bytes[quote],
                bytes[content + 1] == bytes[quote]
            {
                content += 2
            }
            let (close, lineEnd) = closingQuote(
                from: content, quote: bytes[quote], backslashes: quote - i)
            if let close {
                // In der Shell gehört auch `"b"` oder `b` in `'a'"b"` und `'a'b` zum Wert. Das öffnende Zeichen
                // bleibt ohne Gegenstück stehen, deshalb verschwindet im nächsten Durchlauf der Rest der Zeile.
                let next = close + 1
                if isRare, quote == i, next < count,
                    classes[Int(bytes[next])] & (quotes | wordBytes) != 0
                {
                    let end = valueEnd(from: next)
                    if end > next { return (content..<end, end, close) }
                }
                return (close > content ? content..<close : nil, close, content)
            }
            // Nicht geschlossen, etwa abgeschnitten: alles bis zum Zeilenende. Endet dagegen nur der Text davor,
            // wie in `"password=" + x`, gibt es keinen Wert.
            if quote == i, valueEnd(from: content) == content { return (nil, content, content) }
            return lineEnd > content
                ? (content..<lineEnd, lineEnd, lineEnd) : (nil, content, content)
        }
        // Der Wert in typografischen Anführungszeichen verschwindet samt Zeichen und direkt folgendem Text.
        let end = max(valueEnd(from: i), isRare ? typographicEnd(from: i) : i)
        if end == i { return (nil, i, i) }
        if let next = literalEnd(i..<end) { return (nil, next, next) }
        return (i..<end, end, i)
    }

    /// Ende von `true`, `null`, `String?` oder `string | null`, sonst `nil`.
    private func literalEnd(_ range: Range<Int>) -> Int? {
        var range = range
        var end: Int?
        while isLiteral(range) {
            end = range.upperBound
            let bar = gapEnd(from: range.upperBound)
            guard bar < count, bytes[bar] == "|" else { break }
            let next = gapEnd(from: bar + 1)
            range = next..<valueEnd(from: next)
        }
        return end
    }

    private func isLiteral(_ range: Range<Int>) -> Bool {
        var end = range.upperBound
        // Höchstens zwei wie in `String??`, sonst liest jeder Name im selben Wert die ganze Folge.
        for _ in 0..<2 where end > range.lowerBound && "?!".utf8.contains(bytes[end - 1]) {
            end -= 1
        }
        // Die meisten Werte sind kürzer oder länger als jedes dieser Wörter.
        guard (3...11).contains(end - range.lowerBound) else { return false }
        for word in literals
        where end - range.lowerBound == word.utf8CodeUnitCount
            && hasIgnoringCase(word, at: range.lowerBound)
        { return true }
        return false
    }

    /// Schließendes Zeichen mit gleich vielen Backslashes davor, sonst das Zeilenende.
    private func closingQuote(from start: Int, quote: UInt8, backslashes: Int) -> (Int?, Int) {
        var i = start
        while i < count, bytes[i] != "\n", bytes[i] != "\r" {
            let end = backslashesEnd(from: i)
            guard end < count else { return (nil, count) }
            if bytes[end] == quote {
                let found = end - i
                if backslashes == 0 ? found % 2 == 0 : found == backslashes {
                    return (backslashes == 0 ? end : i, end)
                }
                // Weniger Backslashes beenden schon den Text außen herum.
                if found < backslashes { return (nil, end) }
                i = end + 1
            } else {
                i = max(end, i + 1)
            }
        }
        return (nil, i)
    }

    /// Ende eines Texts in typografischen Anführungszeichen, ohne schließendes das Zeilenende. Welches Zeichen
    /// schließt, ist je Sprache verschieden: Es zählt jedes der gleichen Art, auf das kein Buchstabe folgt.
    private func typographicEnd(from start: Int) -> Int {
        guard let quote = typographicQuote(at: start) else { return start }
        let kind = quote.isSingle ? 1 : 0
        if !cache.typographic[kind].range.contains(quote.end) {
            var i = quote.end
            var isClosed = false
            while !isClosed, i < count, bytes[i] != "\n", bytes[i] != "\r" {
                guard let next = typographicQuote(at: i) else {
                    i += 1
                    continue
                }
                i = next.end
                isClosed =
                    next.isSingle == quote.isSingle
                    && !isAlphanumeric(at: i)
            }
            cache.typographic[kind] = (quote.end..<i, isClosed)
        }
        let found = cache.typographic[kind]
        if found.isClosed || valueEnd(from: start) > quote.end {
            return found.range.upperBound
        }
        // Endet nur der Text davor, wie in `„password=“ steht dort`, ist das Zeichen das schließende
        // eines früheren und es gibt keinen Wert. Ein öffnendes Zeichen löscht auch bei folgendem
        // Leerraum oder Satzzeichen den Rest der Zeile.
        return hasEarlierTypographicQuote(before: start, isSingle: quote.isSingle)
            ? start : found.range.upperBound
    }

    /// Steht vor `start` in derselben Zeile eine ungerade Zahl gleichartiger typografischer Zeichen?
    private func hasEarlierTypographicQuote(before start: Int, isSingle: Bool) -> Bool {
        var lineStart = start
        while lineStart > 0, bytes[lineStart - 1] != "\n", bytes[lineStart - 1] != "\r" {
            lineStart -= 1
        }
        var count = 0
        var i = lineStart
        while i < start {
            if let next = typographicQuote(at: i) {
                if next.isSingle == isSingle { count += 1 }
                i = next.end
            } else {
                i += 1
            }
        }
        return count % 2 == 1
    }

    /// Ein Wert ohne Anführungszeichen reicht bis zum Leerraum. Satzzeichen gehören dazu, solange danach weder
    /// ein Ende noch der nächste Parameter folgt.
    private func valueEnd(from start: Int) -> Int {
        if !cache.value.contains(start) { cache.value = start..<readValue(from: start) }
        return cache.value.upperBound
    }

    private func readValue(from start: Int) -> Int {
        var i = start
        while i < count {
            let byte = bytes[i]
            let kind = classes[Int(byte)]
            if kind & wordBytes != 0 {
                i += 1
            } else if spaceLength(at: i) > 0 {
                return i
            } else if kind & quotes != 0 {
                let next = i + 1
                if next >= count || spaceLength(at: next) > 0
                    || (classes[Int(bytes[next])] & (quotes | punctuation) != 0
                        && !(isRare && bytes[next] == "&"))
                    || bytes[next] == "\\" || isParameter(at: next)
                {
                    return i
                }
                i = next
            } else if isMarker(at: i) {
                i += marker.count
            } else if kind & punctuation != 0 || byte == "\\" || byte == 0x1B {
                let end = punctuationEnd(from: i)
                if end >= count || spaceLength(at: end) > 0
                    || classes[Int(bytes[end])] & quotes != 0
                    || (byte != "\\" && isParameter(at: end))
                {
                    return i
                }
                i = max(end, i + 1)
            } else {
                i += 1
            }
        }
        return i
    }

    private func punctuationEnd(from start: Int) -> Int {
        var i = start
        while i < count {
            if has("\\\\", at: i) {
                i += 1
            } else if let end = ansiEnd(from: i) {
                i = end
            } else if classes[Int(bytes[i])] & punctuation != 0 || bytes[i] == "\\"
                || (i > start && bytes[i] == "[" && !isMarker(at: i))
            {
                i += 1
            } else {
                break
            }
        }
        return i
    }

    private func isParameter(at start: Int) -> Bool {
        var i = start
        while i < count, i < start + 40,
            classes[Int(bytes[i])] & wordBytes != 0 || bytes[i] == "."
        {
            i += 1
        }
        return i > start && i < count && bytes[i] == "="
    }
}

// MARK: - Hilfen

private func == (byte: UInt8, character: Unicode.Scalar) -> Bool { UInt32(byte) == character.value }

private func != (byte: UInt8, character: Unicode.Scalar) -> Bool { UInt32(byte) != character.value }

private func ~= (character: Unicode.Scalar, byte: UInt8) -> Bool { UInt32(byte) == character.value }

extension Scanner {
    private func isMarker(at i: Int) -> Bool {
        bytes[i] == "[" && has("[ENTFERNT]", at: i)
    }

    private func has(_ text: StaticString, at start: Int) -> Bool {
        let length = text.utf8CodeUnitCount
        guard start >= 0, start + length <= count else { return false }
        let pointer = text.utf8Start
        var i = 0
        while i < length {
            if bytes[start + i] != pointer[i] { return false }
            i += 1
        }
        return true
    }

    /// `text` steht in Kleinbuchstaben.
    private func hasIgnoringCase(_ text: StaticString, at start: Int) -> Bool {
        let length = text.utf8CodeUnitCount
        guard start >= 0, start + length <= count else { return false }
        let pointer = text.utf8Start
        var i = 0
        while i < length {
            let byte = bytes[start + i]
            if (classes[Int(byte)] == 4 ? byte | 0x20 : byte) != pointer[i] { return false }
            i += 1
        }
        return true
    }

    private func ends(_ text: StaticString, at end: Int) -> Bool {
        has(text, at: end - text.utf8CodeUnitCount)
    }

    private func endsIgnoringCase(_ text: StaticString, at end: Int) -> Bool {
        hasIgnoringCase(text, at: end - text.utf8CodeUnitCount)
    }

    /// Alle Klassen kommen im Bereich vor.
    private func contains(_ kinds: [UInt8], in range: Range<Int>) -> Bool {
        var seen: UInt8 = 0
        for i in range { seen |= classes[Int(bytes[i])] }
        return kinds.allSatisfy { seen & $0 != 0 }
    }

    private func end(from start: Int, of kinds: UInt8, atLeast minimum: Int) -> Int? {
        var i = start
        while i < count, classes[Int(bytes[i])] & kinds != 0 { i += 1 }
        return i - start >= minimum ? i : nil
    }

    /// Ende eines typografischen Anführungszeichens: „ “ ” ‟ « » und einfach ‚ ‘ ’ ‛ ‹ ›.
    private func typographicQuote(at i: Int) -> (end: Int, isSingle: Bool)? {
        guard i >= 0, i + 1 < count, bytes[i] >= 0xC2 else { return nil }
        if bytes[i] == 0xC2 {
            return bytes[i + 1] == 0xAB || bytes[i + 1] == 0xBB ? (i + 2, false) : nil
        }
        guard bytes[i] == 0xE2, bytes[i + 1] == 0x80, i + 2 < count else { return nil }
        switch bytes[i + 2] {
        case 0x9C...0x9F: return (i + 3, false)
        case 0x98...0x9B, 0xB9, 0xBA: return (i + 3, true)
        default: return nil
        }
    }

    private func typographicQuoteStart(before end: Int) -> Int? {
        [end - 3, end - 2].first { typographicQuote(at: $0)?.end == end }
    }

    /// Buchstabe oder Ziffer an `i`, auch außerhalb von ASCII.
    private func isAlphanumeric(at i: Int) -> Bool {
        guard i < count else { return false }
        let first = bytes[i]
        if first < 0x80 { return classes[Int(first)] & alphanumerics != 0 }
        let length: Int
        var scalar: UInt32
        if first & 0xE0 == 0xC0 {
            length = 1
            scalar = UInt32(first & 0x1F)
        } else if first & 0xF0 == 0xE0 {
            length = 2
            scalar = UInt32(first & 0x0F)
        } else if first & 0xF8 == 0xF0 {
            length = 3
            scalar = UInt32(first & 0x07)
        } else {
            return false
        }
        guard i + length < count else { return false }
        for offset in 1...length {
            let byte = bytes[i + offset]
            guard byte & 0xC0 == 0x80 else { return false }
            scalar = (scalar << 6) | UInt32(byte & 0x3F)
        }
        guard let scalar = Unicode.Scalar(scalar) else { return false }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
            .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }

    /// U+200B bis U+200D, U+2060 und U+FEFF
    private func zeroWidthStart(before end: Int) -> Int? {
        (["\u{200b}", "\u{200c}", "\u{200d}", "\u{2060}", "\u{feff}"] as [StaticString])
            .contains { ends($0, at: end) } ? end - 3 : nil
    }

    private func backslashesEnd(from start: Int) -> Int {
        var i = start
        while i < count, bytes[i] == "\\" { i += 1 }
        return i
    }

    private func spaceLength(at i: Int) -> Int {
        let byte = bytes[i]
        if byte < 0x80 { return classes[Int(byte)] & spaces != 0 ? 1 : 0 }
        if has("\u{a0}", at: i) || has("\u{85}", at: i) { return 2 }
        if has("\u{3000}", at: i) || has("\u{205f}", at: i) { return 3 }
        // U+2000 bis U+200A, U+2028, U+2029, U+202F
        guard byte == 0xE2, i + 2 < count, bytes[i + 1] == 0x80 else { return 0 }
        let last = bytes[i + 2]
        return (0x80...0x8A).contains(last) || last == 0xA8 || last == 0xA9 || last == 0xAF ? 3 : 0
    }

    /// Leerraum in der Zeile, auch maskiert wie in `Bearer\ …`, und Farbcodes.
    private func gapEnd(from start: Int) -> Int {
        var i = start
        while i < count, bytes[i] != "\n", bytes[i] != "\r" {
            let length = spaceLength(at: i)
            if length > 0 {
                i += length
            } else if isRare, has("\\ ", at: i) {
                i += 2
            } else if isRare, has("\\\\ ", at: i) {
                i += 3
            } else if let end = ansiEnd(from: i) {
                i = end
            } else {
                break
            }
        }
        return i
    }

    /// Farbcode wie `ESC[1;32m`, auch ausgeschrieben als `\u001b[1;32m`.
    private func ansiEnd(from start: Int) -> Int? {
        var i: Int
        if bytes[start] == 0x1B {
            i = start + 1
        } else if bytes[start] == "\\" {
            i = start + 1
            // Mehrfach maskiert in verschachteltem JSON. Die Grenze hält lange Folgen von Backslashes linear.
            while i < count, i < start + 8, bytes[i] == "\\" { i += 1 }
            guard
                let code = (["u001b", "x1b", "033", "e"] as [StaticString]).first(where: {
                    hasIgnoringCase($0, at: i)
                })
            else { return nil }
            i += code.utf8CodeUnitCount
        } else {
            return nil
        }
        guard i < count, bytes[i] == "[" else { return nil }
        i += 1
        while i < count, classes[Int(bytes[i])] & 1 != 0 || ";:?".utf8.contains(bytes[i]) { i += 1 }
        return i < count && classes[Int(bytes[i])] & letters != 0 ? i + 1 : nil
    }

    private func ansiStart(before end: Int) -> Int? {
        guard end > 2, classes[Int(bytes[end - 1])] & letters != 0 else { return nil }
        var i = end - 1
        while i > 0, end - i < 32,
            classes[Int(bytes[i - 1])] & 1 != 0 || ";:?".utf8.contains(bytes[i - 1])
        { i -= 1 }
        guard i > 1, bytes[i - 1] == "[" else { return nil }
        i -= 1
        if bytes[i - 1] == 0x1B { return i - 1 }
        for code in ["\\u001b", "\\x1b", "\\033", "\\e"] as [StaticString]
        where endsIgnoringCase(code, at: i) {
            return i - code.utf8CodeUnitCount
        }
        return nil
    }
}
