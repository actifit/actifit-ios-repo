//
//  ArenaSpotlightQuality.swift
//  Actifit
//
//  Whether a "Share your check-in" text would pass the Arena Spotlight bot's quality check, so
//  the composer only offers Post for a reply the bot would vote.
//
//  A PORT of actifit-bot arena_spotlight.js qualityCheck (stripPrefill, GENERIC, LOREM,
//  KEYBOARD_ROWS, MASH_WORDS, DENSE, SYLLABIC, isMashWord, DEFAULTS.quality), the same as the
//  website's utils/arenaSpotlight.js and Android's ArenaSpotlightQuality.java. KEEP IN STEP with
//  the bot: it is the judge, this copy only stops a post it would refuse.
//  ArenaSpotlightQualityTests checks it against the JS verdicts in
//  ActifitTests/arena_spotlight_corpus.jsonl (Android's corpus, scored by the website's copy).
//
//  JS semantics are spelled out instead of left to ICU (NSRegularExpression): JS \s is a fixed
//  set of Unicode whitespace, JS \b and /i without the u flag are ASCII-only, JS lengths count
//  UTF-16 units, JS compares strings by code units (Swift by canonical equivalence), and JS
//  toLowerCase writes a word-final Σ as ς. Two known gaps, both rare: prefillTail's {0,40}
//  counts code points here but UTF-16 units in JS (only astral characters in a "— label:"
//  differ, and then iOS strips more, so it is stricter), and letter / script classes follow
//  iOS's Unicode version rather than Node's (only the emoji table is pinned).
//

import Foundation

enum ArenaSpotlightQuality {

    // bot DEFAULTS.quality
    static let minLetters = 20
    static let minWords = 5
    static let minDenseChars = 12
    static let minSyllabicChars = 8
    static let minDistinctLetters = 8
    static let minUniqueWordRatio = 0.5
    static let minVowelWordRatio = 0.6
    static let maxMashWordRatio = 0.2
    static let maxVowelPairRatio = 0.45
    static let minDistinctPairRatio = 0.2

    /// The bot's reasons.
    static let tooShort = "too short"
    static let tooFewWords = "too few words"
    static let noContent = "no content beyond prefill or generic comments"
    static let loremIpsum = "lorem ipsum"
    static let repeatedWords = "repeated words"

    /// Composer hints for a text the bot would refuse.
    enum Hint { case more, generic, real }

    /// The bot's reason this text would be refused, or nil when it passes. `titles`: the served
    /// routine's own titles, which the bot knows from its routine files.
    static func reason(_ body: String, titles: [String] = []) -> String? {
        var text = stripPrefill(body, keys: titleKeys(titles))
        text = replace(mdImage, text, " ")
        text = replace(mdLink, text, "$1")
        text = replace(url, text, " ")
        text = replace(domain, text, " ")
        text = replace(tag, text, " ")
        text = dropPictographic(text)
        text = replace(letterRun, text, "$1$1")
        text = jsLowercased(text)

        if lorem.firstMatch(in: text, range: whole(text)) != nil { return loremIpsum }
        if count(letter, replace(generic, text, " ")) < 5 { return noContent }
        let letters = all(letterCluster, text)
        let words = all(word, text).filter { $0.utf16.count >= 2 }
        let dense = count(denseChar, text)
        if dense > 0 && Double(dense) >= Double(letters.count) / 2 {
            let syllabic = count(syllabicChar, text)
            if Double(dense - syllabic) / Double(minDenseChars) + Double(syllabic) / Double(minSyllabicChars) < 1 {
                return tooShort
            }
        } else {
            if letters.count < minLetters { return tooShort }
            let real = words.filter { !matches(latinWord, $0) || matches(vowel, $0) }
            if real.count < minWords { return tooFewWords }
        }
        if Set(letters.map(units)).count < minDistinctLetters { return "too few distinct letters" }
        if !words.isEmpty && Double(Set(words.map(units)).count) / Double(words.count) < minUniqueWordRatio {
            return repeatedWords
        }
        let cyrillic = words.filter { matches(cyrillicWord, $0) }
        if !cyrillic.isEmpty && Double(cyrillic.filter(isMashWord).count) / Double(cyrillic.count) > maxMashWordRatio {
            return "keyboard mash"
        }
        let latin = words.filter { matches(latinWord, $0) }
        if !latin.isEmpty {
            if Double(latin.filter { matches(vowel, $0) }.count) / Double(latin.count) < minVowelWordRatio { return "no vowels" }
            if Double(latin.filter(isMashWord).count) / Double(latin.count) > maxMashWordRatio { return "keyboard mash" }
            var pairs: [String] = []
            for w in latin {
                let l = Array(w.unicodeScalars.filter { $0.value >= 0x61 && $0.value <= 0x7A })
                if l.count < 2 { continue }
                for k in 0..<(l.count - 1) { pairs.append(String(l[k]) + String(l[k + 1])) }
            }
            if pairs.count >= 10 {
                let vowelPairs = pairs.filter { $0.unicodeScalars.allSatisfy { "aeiouy".unicodeScalars.contains($0) } }.count
                if Double(vowelPairs) / Double(pairs.count) > maxVowelPairRatio { return "implausible letters" }
                if Double(Set(pairs).count) / Double(pairs.count) < minDistinctPairRatio { return "implausible letters" }
            }
        }
        return nil
    }

    static func passes(_ body: String, titles: [String] = []) -> Bool {
        return reason(body, titles: titles) == nil
    }

    /// The composer's hint for `body`, which the app prefilled with `prefill`, or nil when it
    /// passes. The user's own text must pass on its own too: the bot keeps a long or punctuated
    /// routine detail of the prefill, so the untouched prefill could pass the bot's check by itself.
    static func hint(_ body: String, prefill: String, titles: [String] = []) -> Hint? {
        let h = hint(body, titles: titles)
        let p = prefill.trimmingCharacters(in: .whitespacesAndNewlines)
        if h != nil || p.isEmpty { return h }
        return hint(body.replacingOccurrences(of: p, with: " ", options: .literal), titles: titles)
    }

    /// Not enough of the user's own words (including the untouched prefill) is .more; greetings,
    /// praise, lorem or repeats are .generic; anything else (keyboard mash, no vowels...) is .real.
    static func hint(_ body: String, titles: [String] = []) -> Hint? {
        guard let r = reason(body, titles: titles) else { return nil }
        switch r {
        case tooShort, tooFewWords: return .more
        case noContent:
            // Still typing: few letters of the user's own beyond the prefill is "write more".
            return count(letter, stripPrefill(body, keys: titleKeys(titles))) < minLetters ? .more : .generic
        case loremIpsum, repeatedWords: return .generic
        default: return .real
        }
    }

    // MARK: - Prefill

    /// Routine titles in every language (the bot reads them from arena_routines/*.json title +
    /// i18n.*.title), as the website's ROUTINE_TITLES. KEEP IN STEP with actifit-bot.
    static let routineTitles = [
        "Hold Strong routine", "روتين Hold Strong", "Hold Strong Routine", "Rutina Hold Strong", "Routine Hold Strong",
        "Hold Strong रूटीन", "Hold Strong ルーティン", "Hold Strong 루틴", "Hold Strong-routine", "Trening Hold Strong",
        "Rotina Hold Strong", "Комплекс Hold Strong", "Hold Strong rutini", "Ìlànà Hold Strong", "Hold Strong 练习",
        "14-Day Mobility routine",
        "Daily Hops routine", "Daily Hops Routine", "Daily Hops rutini", "Daily Hops रूटीन", "Daily Hops ルーティン",
        "Daily Hops 练习", "Daily Hops 루틴", "Daily Hops-routine", "Rotina Daily Hops", "Routine Daily Hops",
        "Rutina Daily Hops", "Trening Daily Hops", "Ìlànà Daily Hops", "Комплекс Daily Hops", "روتين Daily Hops"
    ]

    /// The level names the site and apps write next to a routine title (bot LEVEL_NAMES). Every
    /// app arena_level_* label must be one (a test checks it).
    static let levelNames = [
        "Easy", "Standard", "Hard", "سهل", "عادي", "صعب", "Leicht", "Schwer", "Fácil", "Estándar", "Difícil", "Facile",
        "Difficile", "आसान", "सामान्य", "कठिन", "やさしい", "標準", "きつい", "Łatwy", "Standardowy", "Trudny", "Padrão",
        "Лёгкий", "Стандартный", "Сложный", "Kolay", "Standart", "Zor", "Легкий", "Стандартний", "Складний", "简单", "标准",
        "困难", "쉬움", "보통", "어려움", "Makkelijk", "Standaard", "Zwaar", "Normal", "Rọrùn", "Àárín", "Le"
    ]

    private static let prefillMaxDetail = 60

    /// A prefill detail whose letters and digits are exactly a title, or a title plus a level name
    /// (either order), is prefill whatever its brackets, separator, punctuation, emoji or length.
    /// Anything else there is the user's text when longer than 60 UTF-16 units or punctuated.
    static func stripPrefill(_ text: String, keys: Set<String>) -> String {
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in prefill.matches(in: text, range: whole(text)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let group = m.range(at: 1)
            let detail = group.location == NSNotFound ? "" : ns.substring(with: group)
            let d = replace(trim, detail, "")
            let isPrefill = knownRoutineTitle(d, keys: keys)
                || (d.utf16.count <= prefillMaxDetail && detailPunct.firstMatch(in: d, range: whole(d)) == nil)
            out += isPrefill ? " " : " " + detail + " "
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return replace(prefillTail, out, " ")
    }

    private static func titleKey(_ t: String) -> String {
        return replace(notLetterOrDigit, jsLowercased(t.precomposedStringWithCompatibilityMapping), "")
    }

    private static func addTitleKeys(_ keys: inout Set<String>, _ titles: [String]) {
        for t in titles {
            let k = titleKey(t)
            guard !k.isEmpty else { continue }
            keys.insert(k)
            for l in levelKeys {
                keys.insert(k + l)
                keys.insert(l + k)
            }
        }
    }

    private static let levelKeys = levelNames.map(titleKey).filter { !$0.isEmpty }
    private static let routineTitleKeys: Set<String> = {
        var keys = Set<String>()
        addTitleKeys(&keys, routineTitles)
        return keys
    }()

    private static func titleKeys(_ titles: [String]) -> Set<String> {
        guard !titles.isEmpty else { return routineTitleKeys }
        var keys = routineTitleKeys
        addTitleKeys(&keys, titles)
        return keys
    }

    private static func knownRoutineTitle(_ detail: String, keys: Set<String>) -> Bool {
        let d = titleKey(detail)
        return !d.isEmpty && keys.contains(d)
    }

    // MARK: - Patterns (JS semantics spelled out)

    private static let wsChars = "\\t\\n\\x{0B}\\f\\r \\x{A0}\\x{1680}\\x{2000}-\\x{200A}\\x{2028}\\x{2029}\\x{202F}\\x{205F}\\x{3000}\\x{FEFF}"
    private static let ws = "[" + wsChars + "]"
    private static let nws = "[^" + wsChars + "]"
    private static let w = "[A-Za-z0-9_]"
    /// JS \b without the u flag: an ASCII word boundary.
    private static let b = "(?:(?<=" + w + ")(?!" + w + ")|(?<!" + w + ")(?=" + w + "))"

    /// An ASCII-only case-insensitive literal, as JS /i without the u flag (ICU would also fold
    /// U+017F and U+212A, and full-fold ligatures).
    private static func ci(_ ascii: String) -> String {
        return ascii.map { ch -> String in
            ch.isASCII && ch.isLetter ? "[" + ch.lowercased() + ch.uppercased() + "]" : String(ch)
        }.joined()
    }

    private static let http = ci("http") + "[sS]?://"
    /// The same under JS /iu (simple case folding), where U+017F also matches "s". ICU's own
    /// case-insensitive mode would full-fold ligatures as well ("ﬁ" = "fi"), which JS doesn't.
    private static let httpU = ci("http") + "[sS\\x{17F}]?://"

    /// JS /giu; the only letters are the link and tags, matched as JS folds them.
    private static let prefill = re("[^\\n\\x{2705}.!?\\x{3002}\\x{FF01}\\x{FF1F}]{0,100}?\\p{Nd}+" + ws + "*/" + ws
        + "*\\p{Nd}+[^\\n\\x{2705}]{0,100}\\x{2705}([^\\n\\x{2705}\\x{2014}]{0,200}?)" + ws + "*\\x{2014}" + ws
        + "*[^\\x{2014}\\n]{0,40}?:" + ws + "*(?:" + httpU + ")?(?:" + ci("www") + "\\.)?" + ci("actifit") + "\\."
        + ci("io") + "/" + ci("arena") + "/?(?:" + ws + "*#" + ci("actifit") + "(?:" + ci("arena")
        + ")?(?![\\p{L}\\p{N}_]))*")
    private static let prefillTail = re("\\x{2014}" + ws + "*[^\\x{2014}\\n]{0,40}?:" + ws + "*(?:" + http + ")?(?:"
        + ci("www") + "\\.)?" + ci("actifit") + "\\." + ci("io") + "/" + ci("arena") + "/?")
    private static let detailPunct = re("[.!?\\x{3002}\\x{FF01}\\x{FF1F}\\x{061F}]")
    private static let trim = re("^" + ws + "+|" + ws + "+\\z")
    private static let notLetterOrDigit = re("[^\\p{L}\\p{N}]+")

    private static let mdImage = re("!\\[[^\\]]*\\]\\([^)]*\\)")
    private static let mdLink = re("\\[([^\\]]*)\\]\\([^)]*\\)")
    private static let url = re(b + http + nws + "+")
    private static let domain = re(b + "(?:" + ci("www") + "\\.)?[a-zA-Z0-9-]+\\.(?:" + ci("io|com|net|org|blog|app|me|tv|co")
        + ")" + b + nws + "*")
    private static let tag = re("(^|" + ws + ")[@#][\\p{L}\\p{N}_.-]+")
    private static let letterRun = re("(\\p{L})\\1{2,}")

    private static let genericWords = ["thanks for sharing", "congratulations", "keep it up", "keep going", "well done",
        "good job", "great work", "great job", "nice post", "great post", "thank you", "awesome", "amazing", "congrats",
        "my friend", "testing", "thanks", "buddy", "great", "hello", "nice", "good", "cool", "very", "test", "wow", "hey",
        "lol", "done", "hi", "gm", "gn", "ok", "yo"]
    // The text is already lower case when these run.
    private static let generic = re(b + "(?:" + genericWords.joined(separator: "|") + ")" + b)
    private static let lorem = re(b + "lorem" + ws + "+ipsum" + b + "|" + b + "dolor" + ws + "+sit" + ws + "+amet" + b
        + "|" + b + "(?:consectetur|adipiscing|perspiciatis)" + b)
    private static let keyboardRows = ["qwertyuiop", "asdfghjkl", "zxcvbnm", "йцукенгшщзхъ", "фывапролджэ", "ячсмитьбю"]
    private static let mashWords = Set(["qwer", "asdf", "zxcv", "hjkl", "uiop", "sdfg", "dfgh", "fghj", "ghjk",
        "xcvb", "cvbn", "vbnm", "йцук", "фыва", "ячсм"].map(units))

    private static let letter = re("\\p{L}")
    private static let letterCluster = re("\\p{L}\\p{M}*")
    private static let word = re("\\p{L}[\\p{L}\\p{M}'\\x{2019}-]*")
    private static let latinWord = re("^[a-z'\\x{2019}-]+\\z")
    private static let cyrillicWord = re("^[\\p{Script=Cyrillic}'\\x{2019}-]+\\z")
    private static let vowel = re("[aeiouy]")
    private static let denseChar = re("[\\p{Script=Han}\\p{Script=Hangul}\\p{Script=Hiragana}\\p{Script=Katakana}\\p{Script=Thai}]")
    private static let syllabicChar = re("[\\p{Script=Hangul}\\p{Script=Hiragana}\\p{Script=Katakana}]")

    static func isMashWord(_ w: String) -> Bool {
        if mashWords.contains(units(w)) { return true }
        let ns = w as NSString
        for row in keyboardRows {
            for r in [row, String(row.reversed())] {
                let chars = Array(r)
                guard chars.count >= 5 else { continue }
                for k in 0...(chars.count - 5) where ns.range(of: String(chars[k..<k + 5]), options: .literal).location != NSNotFound {
                    return true
                }
            }
        }
        return false
    }

    /// \p{Extended_Pictographic} plus skin tones, ZWJ and VS16, as inclusive code point ranges
    /// (Node's Unicode data, the same table as Android's), so the iOS Unicode version can't differ.
    private static let pictographic: [UInt32] = [
        0xA9, 0xA9, 0xAE, 0xAE, 0x200D, 0x200D, 0x203C, 0x203C,
        0x2049, 0x2049, 0x2122, 0x2122, 0x2139, 0x2139, 0x2194, 0x2199,
        0x21A9, 0x21AA, 0x231A, 0x231B, 0x2328, 0x2328, 0x23CF, 0x23CF,
        0x23E9, 0x23F3, 0x23F8, 0x23FA, 0x24C2, 0x24C2, 0x25AA, 0x25AB,
        0x25B6, 0x25B6, 0x25C0, 0x25C0, 0x25FB, 0x25FE, 0x2600, 0x2604,
        0x260E, 0x260E, 0x2611, 0x2611, 0x2614, 0x2615, 0x2618, 0x2618,
        0x261D, 0x261D, 0x2620, 0x2620, 0x2622, 0x2623, 0x2626, 0x2626,
        0x262A, 0x262A, 0x262E, 0x262F, 0x2638, 0x263A, 0x2640, 0x2640,
        0x2642, 0x2642, 0x2648, 0x2653, 0x265F, 0x2660, 0x2663, 0x2663,
        0x2665, 0x2666, 0x2668, 0x2668, 0x267B, 0x267B, 0x267E, 0x267F,
        0x2692, 0x2697, 0x2699, 0x2699, 0x269B, 0x269C, 0x26A0, 0x26A1,
        0x26A7, 0x26A7, 0x26AA, 0x26AB, 0x26B0, 0x26B1, 0x26BD, 0x26BE,
        0x26C4, 0x26C5, 0x26C8, 0x26C8, 0x26CE, 0x26CF, 0x26D1, 0x26D1,
        0x26D3, 0x26D4, 0x26E9, 0x26EA, 0x26F0, 0x26F5, 0x26F7, 0x26FA,
        0x26FD, 0x26FD, 0x2702, 0x2702, 0x2705, 0x2705, 0x2708, 0x270D,
        0x270F, 0x270F, 0x2712, 0x2712, 0x2714, 0x2714, 0x2716, 0x2716,
        0x271D, 0x271D, 0x2721, 0x2721, 0x2728, 0x2728, 0x2733, 0x2734,
        0x2744, 0x2744, 0x2747, 0x2747, 0x274C, 0x274C, 0x274E, 0x274E,
        0x2753, 0x2755, 0x2757, 0x2757, 0x2763, 0x2764, 0x2795, 0x2797,
        0x27A1, 0x27A1, 0x27B0, 0x27B0, 0x27BF, 0x27BF, 0x2934, 0x2935,
        0x2B05, 0x2B07, 0x2B1B, 0x2B1C, 0x2B50, 0x2B50, 0x2B55, 0x2B55,
        0x3030, 0x3030, 0x303D, 0x303D, 0x3297, 0x3297, 0x3299, 0x3299,
        0xFE0F, 0xFE0F, 0x1F004, 0x1F004, 0x1F02C, 0x1F02F, 0x1F094, 0x1F09F,
        0x1F0AF, 0x1F0B0, 0x1F0C0, 0x1F0C0, 0x1F0CF, 0x1F0D0, 0x1F0F6, 0x1F0FF,
        0x1F170, 0x1F171, 0x1F17E, 0x1F17F, 0x1F18E, 0x1F18E, 0x1F191, 0x1F19A,
        0x1F1AE, 0x1F1E5, 0x1F201, 0x1F20F, 0x1F21A, 0x1F21A, 0x1F22F, 0x1F22F,
        0x1F232, 0x1F23A, 0x1F23C, 0x1F23F, 0x1F249, 0x1F25F, 0x1F266, 0x1F321,
        0x1F324, 0x1F393, 0x1F396, 0x1F397, 0x1F399, 0x1F39B, 0x1F39E, 0x1F3F0,
        0x1F3F3, 0x1F3F5, 0x1F3F7, 0x1F4FD, 0x1F4FF, 0x1F53D, 0x1F549, 0x1F54E,
        0x1F550, 0x1F567, 0x1F56F, 0x1F570, 0x1F573, 0x1F57A, 0x1F587, 0x1F587,
        0x1F58A, 0x1F58D, 0x1F590, 0x1F590, 0x1F595, 0x1F596, 0x1F5A4, 0x1F5A5,
        0x1F5A8, 0x1F5A8, 0x1F5B1, 0x1F5B2, 0x1F5BC, 0x1F5BC, 0x1F5C2, 0x1F5C4,
        0x1F5D1, 0x1F5D3, 0x1F5DC, 0x1F5DE, 0x1F5E1, 0x1F5E1, 0x1F5E3, 0x1F5E3,
        0x1F5E8, 0x1F5E8, 0x1F5EF, 0x1F5EF, 0x1F5F3, 0x1F5F3, 0x1F5FA, 0x1F64F,
        0x1F680, 0x1F6C5, 0x1F6CB, 0x1F6D2, 0x1F6D5, 0x1F6E5, 0x1F6E9, 0x1F6E9,
        0x1F6EB, 0x1F6F0, 0x1F6F3, 0x1F6FF, 0x1F7DA, 0x1F7FF, 0x1F80C, 0x1F80F,
        0x1F848, 0x1F84F, 0x1F85A, 0x1F85F, 0x1F888, 0x1F88F, 0x1F8AE, 0x1F8AF,
        0x1F8BC, 0x1F8BF, 0x1F8C2, 0x1F8CF, 0x1F8D9, 0x1F8FF, 0x1F90C, 0x1F93A,
        0x1F93C, 0x1F945, 0x1F947, 0x1F9FF, 0x1FA58, 0x1FA5F, 0x1FA6E, 0x1FAFF,
        0x1FC00, 0x1FFFD
    ]

    private static func isPictographic(_ cp: UInt32) -> Bool {
        var lo = 0, hi = pictographic.count / 2 - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if cp < pictographic[2 * mid] { hi = mid - 1 }
            else if cp > pictographic[2 * mid + 1] { lo = mid + 1 }
            else { return true }
        }
        return false
    }

    private static func dropPictographic(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for s in text.unicodeScalars {
            out.append(isPictographic(s.value) ? " " : s)
        }
        return String(out)
    }

    // MARK: - Plumbing

    /// JS toLowerCase: as Swift's, plus the Final_Sigma rule (Σ after a cased letter, and not
    /// before one, case-ignorable characters skipped, becomes ς), which Swift doesn't apply.
    static func jsLowercased(_ s: String) -> String {
        var scalars = Array(s.unicodeScalars)
        for i in scalars.indices where scalars[i].value == 0x3A3 {
            var j = i - 1
            while j >= 0 && scalars[j].properties.isCaseIgnorable { j -= 1 }
            guard j >= 0 && scalars[j].properties.isCased else { continue }
            var k = i + 1
            while k < scalars.count && scalars[k].properties.isCaseIgnorable { k += 1 }
            if k < scalars.count && scalars[k].properties.isCased { continue }
            scalars[i] = "\u{3C2}"
        }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: scalars)
        return String(out).lowercased()
    }

    private static func re(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants: a typo must fail the unit tests, not ship.
        return try! NSRegularExpression(pattern: pattern)
    }

    private static func whole(_ s: String) -> NSRange {
        return NSRange(location: 0, length: (s as NSString).length)
    }

    private static func replace(_ r: NSRegularExpression, _ s: String, _ template: String) -> String {
        return r.stringByReplacingMatches(in: s, range: whole(s), withTemplate: template)
    }

    private static func count(_ r: NSRegularExpression, _ s: String) -> Int {
        return r.numberOfMatches(in: s, range: whole(s))
    }

    private static func all(_ r: NSRegularExpression, _ s: String) -> [String] {
        let ns = s as NSString
        return r.matches(in: s, range: whole(s)).map { ns.substring(with: $0.range) }
    }

    private static func matches(_ r: NSRegularExpression, _ s: String) -> Bool {
        return r.firstMatch(in: s, range: whole(s)) != nil
    }

    /// JS compares strings by code units; Swift's == would merge canonically equivalent ones.
    private static func units(_ s: String) -> [UInt16] {
        return Array(s.utf16)
    }
}
