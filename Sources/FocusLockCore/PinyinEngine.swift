import Foundation

/// High-speed offline Mandarin Pinyin engine supporting full pinyin, syllable segmentation,
/// initial-consonant abbreviations (简拼), multi-character phrases, and usage-frequency learning.
public final class PinyinEngine: @unchecked Sendable {
    private struct LexiconItem {
        let word: String
        let fullJoined: String     // e.g. "nihao"
        let initials: String       // e.g. "nh"
        let syllableCount: Int
        let baseWeight: Int
    }

    private var exactMap: [String: [LexiconItem]] = [:]
    private var initialMap: [String: [LexiconItem]] = [:]
    private var singleCharMap: [String: [LexiconItem]] = [:]
    private var validSyllables: Set<String> = []
    private var userBoost: [String: Int] = [:]
    private let boostDefaultsKey = "FocusLock.PinyinUserBoost.v1"
    private let lock = NSLock()

    public private(set) var loadedEntryCount: Int = 0

    public init(lexiconURL: URL? = nil, persistBoost: Bool = true) {
        if persistBoost, let saved = UserDefaults.standard.dictionary(forKey: boostDefaultsKey) as? [String: Int] {
            self.userBoost = saved
        }
        let resolvedURL = lexiconURL ?? Self.discoverLexiconURL()
        if let url = resolvedURL, let content = try? String(contentsOf: url, encoding: .utf8) {
            load(tsvContent: content)
        } else {
            loadBuiltinFallback()
        }
    }

    public static func discoverLexiconURL() -> URL? {
        if let bundled = Bundle.main.url(forResource: "pinyin_lexicon", withExtension: "tsv") {
            return bundled
        }
        let cwdCandidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/pinyin_lexicon.tsv")
        if FileManager.default.fileExists(atPath: cwdCandidate.path) {
            return cwdCandidate
        }
        if let execURL = Bundle.main.executableURL {
            let nearExec = execURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Resources/pinyin_lexicon.tsv")
            if FileManager.default.fileExists(atPath: nearExec.path) {
                return nearExec
            }
        }
        return nil
    }

    private func load(tsvContent: String) {
        var count = 0
        tsvContent.enumerateLines { line, _ in
            guard !line.isEmpty else { return }
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 3, let weight = Int(parts[2]) else { return }
            let rawPinyin = String(parts[0]).lowercased()
            let word = String(parts[1])
            let syllables = rawPinyin.split(separator: "'").map(String.init)
            guard !syllables.isEmpty else { return }

            let joined = syllables.joined()
            let initials = String(syllables.compactMap { $0.first })
            let item = LexiconItem(
                word: word,
                fullJoined: joined,
                initials: initials,
                syllableCount: syllables.count,
                baseWeight: weight
            )

            self.exactMap[joined, default: []].append(item)
            if syllables.count == 1 {
                self.validSyllables.insert(joined)
                self.singleCharMap[joined, default: []].append(item)
            } else {
                for syl in syllables {
                    self.validSyllables.insert(syl)
                }
                if initials.count >= 2 {
                    self.initialMap[initials, default: []].append(item)
                }
            }
            count += 1
        }

        // Pre-sort buckets by descending weight
        for key in exactMap.keys {
            exactMap[key]?.sort { $0.baseWeight > $1.baseWeight }
        }
        for key in singleCharMap.keys {
            singleCharMap[key]?.sort { $0.baseWeight > $1.baseWeight }
        }
        for key in initialMap.keys {
            initialMap[key]?.sort { $0.baseWeight > $1.baseWeight }
        }
        self.loadedEntryCount = count
    }

    private func loadBuiltinFallback() {
        let fallback = """
        ni'hao\t你好\t980
        wo\t我\t990
        ni\t你\t990
        ta\t他\t980
        de\t的\t1000
        shi\t是\t990
        bu\t不\t990
        le\t了\t1000
        hao\t好\t980
        zhong'wen\t中文\t970
        jiao'dian\t焦点\t980
        suo'ding\t锁定\t980
        ce'shi\t测试\t970
        """
        load(tsvContent: fallback)
    }

    public func recordSelection(word: String) {
        guard !word.isEmpty else { return }
        lock.lock()
        let next = min(500, (userBoost[word] ?? 0) + 25)
        userBoost[word] = next
        let snapshot = userBoost
        lock.unlock()
        UserDefaults.standard.set(snapshot, forKey: boostDefaultsKey)
    }

    /// Segments a raw lowercase pinyin string into Mandarin syllables via dynamic programming.
    public func segmentSyllables(_ raw: String) -> [String] {
        let chars = Array(raw.lowercased().filter { $0 >= "a" && $0 <= "z" })
        let n = chars.count
        guard n > 0 else { return [] }

        // dp[i] = best score to segment chars[0..<i]; minimize token count, prefer complete valid syllables
        var dpScore = Array(repeating: Int.min / 4, count: n + 1)
        var dpPrev = Array(repeating: -1, count: n + 1)
        dpScore[0] = 0

        for i in 0..<n {
            guard dpScore[i] > Int.min / 8 else { continue }
            let maxLen = min(6, n - i)
            var matchedValid = false
            for len in stride(from: maxLen, through: 1, by: -1) {
                let sub = String(chars[i..<(i + len)])
                if validSyllables.contains(sub) {
                    // Reward longer valid syllables and fewer total chunks
                    let score = dpScore[i] + (len * 20) - 5
                    if score > dpScore[i + len] {
                        dpScore[i + len] = score
                        dpPrev[i + len] = i
                    }
                    matchedValid = true
                }
            }
            // Allow partial prefix at the very end (user mid-typing a syllable, e.g. "zh")
            if !matchedValid || i == n - 1 {
                for len in stride(from: maxLen, through: 1, by: -1) where i + len == n {
                    let sub = String(chars[i..<(i + len)])
                    if isSyllablePrefix(sub) {
                        let score = dpScore[i] + (len * 8) - 12
                        if score > dpScore[i + len] {
                            dpScore[i + len] = score
                            dpPrev[i + len] = i
                        }
                    }
                }
                // Fallback single letter so DP always reaches n
                let fallbackScore = dpScore[i] - 30
                if fallbackScore > dpScore[i + 1] {
                    dpScore[i + 1] = fallbackScore
                    dpPrev[i + 1] = i
                }
            }
        }

        var segments: [String] = []
        var cursor = n
        while cursor > 0 && dpPrev[cursor] >= 0 {
            let prev = dpPrev[cursor]
            segments.append(String(chars[prev..<cursor]))
            cursor = prev
        }
        return segments.reversed()
    }

    private func isSyllablePrefix(_ sub: String) -> Bool {
        if validSyllables.contains(sub) { return true }
        for syl in validSyllables {
            if syl.hasPrefix(sub) { return true }
        }
        return false
    }

    /// Queries ranked candidates and formatted syllable display for raw lowercase pinyin input
    /// in either Quanpin (全拼) or any supported Shuangpin (双拼) scheme.
    public func query(
        _ rawInput: String,
        scheme: PinyinScheme = .quanpin,
        limit: Int = 35
    ) -> (segmentedDisplay: String, candidates: [PinyinCandidate]) {
        let cleaned = rawInput.lowercased().filter { $0 >= "a" && $0 <= "z" }
        guard !cleaned.isEmpty else { return ("", []) }

        if scheme.isShuangpin {
            return queryShuangpin(cleaned, scheme: scheme, limit: limit)
        }
        return queryQuanpin(cleaned, limit: limit)
    }

    private func queryQuanpin(_ cleaned: String, limit: Int) -> (segmentedDisplay: String, candidates: [PinyinCandidate]) {
        let segments = segmentSyllables(cleaned)
        let display = segments.joined(separator: "'")

        lock.lock()
        let boostSnapshot = userBoost
        lock.unlock()

        var seen = Set<String>()
        var scored: [PinyinCandidate] = []

        func appendCandidate(text: String, matchedLength: Int, score: Int) {
            guard !text.isEmpty, !seen.contains(text) else { return }
            seen.insert(text)
            let totalScore = score + (boostSnapshot[text] ?? 0)
            scored.append(PinyinCandidate(text: text, matchedLength: matchedLength, score: totalScore))
        }

        // 1. Exact full match (phrases & single chars)
        if let exact = exactMap[cleaned] {
            for item in exact.prefix(24) {
                let bonus = item.syllableCount > 1 ? 650 : 500
                appendCandidate(text: item.word, matchedLength: cleaned.count, score: item.baseWeight + bonus)
            }
        }

        // 2. Composed phrase from DP segments when multiple syllables and not fully covered
        if segments.count >= 2 {
            var composed = ""
            var validAll = true
            for seg in segments {
                if let best = bestSingleChar(for: seg, boost: boostSnapshot) {
                    composed.append(best)
                } else {
                    validAll = false
                    break
                }
            }
            if validAll && composed.count == segments.count {
                appendCandidate(text: composed, matchedLength: cleaned.count, score: 1380)
            }

            // Also try matching phrase prefixes of segments (e.g., first 2-3 syllables)
            if segments.count >= 3 {
                let prefix2 = segments[0] + segments[1]
                if let items = exactMap[prefix2] {
                    for item in items.prefix(4) {
                        appendCandidate(text: item.word, matchedLength: prefix2.count, score: item.baseWeight + 300)
                    }
                }
            }
        }

        // 3. Initial-consonant abbreviation match (简拼, e.g. "nh" -> "你好", "jdsd" -> "焦点锁定")
        if cleaned.count >= 2 && cleaned.count <= 6, let abbrs = initialMap[cleaned] {
            for item in abbrs.prefix(12) {
                appendCandidate(text: item.word, matchedLength: cleaned.count, score: item.baseWeight + 260)
            }
        }

        // 4. Single-syllable prefix matches when user is mid-typing a single syllable (e.g. "zh", "xi")
        if segments.count == 1 && exactMap[cleaned] == nil {
            var prefixItems: [LexiconItem] = []
            for (syl, items) in singleCharMap where syl.hasPrefix(cleaned) {
                if let top = items.first {
                    prefixItems.append(top)
                }
                if items.count > 1 {
                    prefixItems.append(items[1])
                }
            }
            prefixItems.sort { $0.baseWeight > $1.baseWeight }
            for item in prefixItems.prefix(16) {
                appendCandidate(text: item.word, matchedLength: cleaned.count, score: item.baseWeight + 150)
            }
        }

        // 5. Leading syllable single-char fallback so user can always pick character-by-character
        if let firstSeg = segments.first, segments.count >= 2, let singles = singleCharMap[firstSeg] {
            for item in singles.prefix(10) {
                appendCandidate(text: item.word, matchedLength: firstSeg.count, score: item.baseWeight)
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.matchedLength != rhs.matchedLength { return lhs.matchedLength > rhs.matchedLength }
            return lhs.text < rhs.text
        }

        return (display, Array(scored.prefix(limit)))
    }

    // MARK: - Shuangpin (双拼) Decoding Engine

    private struct ShuangpinTable {
        let initials: [Character: String]
        let finals: [Character: [String]]
        let zeroInitials: [String: String]
    }

    private func shuangpinTable(for scheme: PinyinScheme) -> ShuangpinTable {
        switch scheme {
        case .xiaohe:
            return ShuangpinTable(
                initials: ["u": "sh", "i": "ch", "v": "zh"],
                finals: [
                    "q": ["iu"], "w": ["ei"], "e": ["e"], "r": ["uan"], "t": ["ue", "ve"],
                    "y": ["un"], "u": ["u"], "i": ["i"], "o": ["o", "uo"], "p": ["ie"],
                    "a": ["a"], "s": ["iong", "ong"], "d": ["ai"], "f": ["en"], "g": ["eng"],
                    "h": ["ang"], "j": ["an"], "k": ["ing", "uai"], "l": ["iang", "uang"],
                    "z": ["ou"], "x": ["ia", "ua"], "c": ["ao"], "v": ["ui", "v"],
                    "b": ["in"], "n": ["iao"], "m": ["ian"]
                ],
                zeroInitials: [
                    "aa": "a", "ai": "ai", "an": "an", "ah": "ang", "ao": "ao",
                    "ee": "e", "ei": "ei", "en": "en", "eg": "eng", "er": "er",
                    "oo": "o", "ou": "ou"
                ]
            )
        case .ziranma:
            return ShuangpinTable(
                initials: ["u": "sh", "i": "ch", "v": "zh"],
                finals: [
                    "q": ["iu"], "w": ["ia", "ua"], "e": ["e"], "r": ["uan", "er"], "t": ["ue", "ve"],
                    "y": ["ing", "uai"], "u": ["u"], "i": ["i"], "o": ["o", "uo"], "p": ["un"],
                    "a": ["a"], "s": ["iong", "ong"], "d": ["iang", "uang"], "f": ["en"], "g": ["eng"],
                    "h": ["ang"], "j": ["an"], "k": ["ao"], "l": ["ai"],
                    "z": ["ei"], "x": ["ie"], "c": ["iao"], "v": ["ui", "v"],
                    "b": ["ou"], "n": ["in"], "m": ["ian"]
                ],
                zeroInitials: [
                    "aa": "a", "ai": "ai", "an": "an", "ah": "ang", "ao": "ao",
                    "ee": "e", "ei": "ei", "en": "en", "eg": "eng", "er": "er",
                    "oo": "o", "ou": "ou"
                ]
            )
        case .microsoft, .sogou:
            return ShuangpinTable(
                initials: ["u": "sh", "i": "ch", "v": "zh"],
                finals: [
                    "q": ["iu"], "w": ["ia", "ua"], "e": ["e"], "r": ["uan", "er"], "t": ["ue", "ve"],
                    "y": ["uai", "v"], "u": ["u"], "i": ["i"], "o": ["o", "uo"], "p": ["un"],
                    "a": ["a"], "s": ["iong", "ong"], "d": ["iang", "uang"], "f": ["en"], "g": ["eng"],
                    "h": ["ang"], "j": ["an"], "k": ["ao"], "l": ["ai"],
                    "z": ["ei"], "x": ["ie"], "c": ["iao"], "v": ["ui", "ue", "ve"],
                    "b": ["ou"], "n": ["in"], "m": ["ian"]
                ],
                zeroInitials: [
                    "oa": "a", "ol": "ai", "oj": "an", "oh": "ang", "ok": "ao",
                    "oe": "e", "oz": "ei", "of": "en", "og": "eng", "or": "er",
                    "oo": "o", "ob": "ou",
                    "aa": "a", "ai": "ai", "an": "an", "ao": "ao", "ee": "e", "ei": "ei", "en": "en", "er": "er", "ou": "ou"
                ]
            )
        case .smartABC:
            return ShuangpinTable(
                initials: ["a": "zh", "e": "ch", "v": "sh"],
                finals: [
                    "q": ["ei"], "w": ["ian"], "e": ["e"], "r": ["iu", "er"], "t": ["iang", "uang"],
                    "y": ["ing"], "u": ["u"], "i": ["i"], "o": ["o", "uo"], "p": ["uan"],
                    "a": ["a"], "s": ["iong", "ong"], "d": ["ia", "ua"], "f": ["en"], "g": ["eng"],
                    "h": ["ang"], "j": ["an"], "k": ["ao"], "l": ["ai"],
                    "z": ["ao"], "x": ["ie"], "c": ["in", "uai"], "v": ["v", "ue", "ve"],
                    "b": ["ou"], "n": ["un"], "m": ["ue", "ui"]
                ],
                zeroInitials: [
                    "oa": "a", "ol": "ai", "oj": "an", "oh": "ang", "ok": "ao",
                    "oe": "e", "oq": "ei", "of": "en", "og": "eng", "or": "er",
                    "oo": "o", "ob": "ou"
                ]
            )
        case .ziguang:
            return ShuangpinTable(
                initials: ["u": "zh", "a": "ch", "i": "sh"],
                finals: [
                    "q": ["ao"], "w": ["en"], "e": ["e"], "r": ["an"], "t": ["eng"],
                    "y": ["in", "uai"], "u": ["u"], "i": ["i"], "o": ["o", "uo"], "p": ["ai"],
                    "a": ["a"], "s": ["ang"], "d": ["ie"], "f": ["ian"], "g": ["iang", "uang"],
                    "h": ["ong", "iong"], "j": ["iu", "er"], "k": ["ei"], "l": ["uan"],
                    "z": ["ou"], "x": ["ia", "ua"], "c": ["ing"], "v": ["v"],
                    "b": ["iao"], "n": ["ue", "ve", "ui"], "m": ["un"]
                ],
                zeroInitials: [
                    "oa": "a", "op": "ai", "or": "an", "os": "ang", "oq": "ao",
                    "oe": "e", "ok": "ei", "ow": "en", "ot": "eng", "oj": "er",
                    "oo": "o", "oz": "ou"
                ]
            )
        default:
            return shuangpinTable(for: .xiaohe)
        }
    }

    /// Expands a 2-letter Shuangpin code into all valid Mandarin full syllables.
    public func decodeShuangpinPair(_ pair: String, scheme: PinyinScheme) -> [String] {
        let chars = Array(pair.lowercased())
        guard chars.count == 2 else { return [] }
        let table = shuangpinTable(for: scheme)

        var candidates: [String] = []
        if let zero = table.zeroInitials[pair.lowercased()], validSyllables.contains(zero) {
            candidates.append(zero)
        }

        let initialKey = chars[0]
        let finalKey = chars[1]
        let initialStr = table.initials[initialKey] ?? String(initialKey)
        let finalsList = table.finals[finalKey] ?? [String(finalKey)]

        for fin in finalsList {
            // Normalize j/q/x/y + v/ve -> ju/qu/xu/yu / jue/que/xue/yue
            var normalizedFin = fin
            if (initialStr == "j" || initialStr == "q" || initialStr == "x" || initialStr == "y") {
                if normalizedFin == "v" { normalizedFin = "u" }
                else if normalizedFin == "ve" { normalizedFin = "ue" }
            }
            let combined = initialStr + normalizedFin
            if validSyllables.contains(combined) && !candidates.contains(combined) {
                candidates.append(combined)
            }
        }
        return candidates
    }

    private func queryShuangpin(_ cleaned: String, scheme: PinyinScheme, limit: Int) -> (segmentedDisplay: String, candidates: [PinyinCandidate]) {
        let chars = Array(cleaned)
        let pairCount = chars.count / 2
        let hasTrailing = (chars.count % 2 == 1)
        let table = shuangpinTable(for: scheme)

        var pairSyllables: [[String]] = []
        var displayParts: [String] = []
        for i in 0..<pairCount {
            let pair = String(chars[(i * 2)..<(i * 2 + 2)])
            let decoded = decodeShuangpinPair(pair, scheme: scheme)
            if !decoded.isEmpty {
                pairSyllables.append(decoded)
                displayParts.append(decoded[0])
            } else {
                pairSyllables.append([pair])
                displayParts.append(pair)
            }
        }

        var trailingInitial: String? = nil
        if hasTrailing, let lastCh = chars.last {
            let expanded = table.initials[lastCh] ?? String(lastCh)
            trailingInitial = expanded
            displayParts.append(expanded)
        }

        let display = displayParts.joined(separator: "'")

        lock.lock()
        let boostSnapshot = userBoost
        lock.unlock()

        var seen = Set<String>()
        var scored: [PinyinCandidate] = []

        func appendCandidate(text: String, matchedLength: Int, score: Int) {
            guard !text.isEmpty, !seen.contains(text) else { return }
            seen.insert(text)
            let totalScore = score + (boostSnapshot[text] ?? 0)
            scored.append(PinyinCandidate(text: text, matchedLength: matchedLength, score: totalScore))
        }

        // Single character typed so far (e.g. "w" or "v" -> zh)
        if pairCount == 0, let initStr = trailingInitial {
            var prefixItems: [LexiconItem] = []
            for (syl, items) in singleCharMap where syl.hasPrefix(initStr) {
                if let top = items.first { prefixItems.append(top) }
                if items.count > 1 { prefixItems.append(items[1]) }
            }
            prefixItems.sort { $0.baseWeight > $1.baseWeight }
            for item in prefixItems.prefix(20) {
                appendCandidate(text: item.word, matchedLength: 1, score: item.baseWeight + 200)
            }
            scored.sort { $0.score > $1.score }
            return (display, Array(scored.prefix(limit)))
        }

        // Generate bounded Cartesian combinations for complete pairs (usually 1-2 combos)
        func syllableCombos(upTo count: Int) -> [[String]] {
            var combos: [[String]] = [[]]
            for i in 0..<count {
                var next: [[String]] = []
                for prefix in combos {
                    for option in pairSyllables[i].prefix(2) {
                        next.append(prefix + [option])
                        if next.count >= 12 { break }
                    }
                    if next.count >= 12 { break }
                }
                combos = next
            }
            return combos
        }

        // 1. Exact full match across all complete pairs (matchedLength = pairCount * 2)
        let fullCombos = syllableCombos(upTo: pairCount)
        let fullRawLen = pairCount * 2
        for combo in fullCombos {
            let joined = combo.joined()
            if let exact = exactMap[joined] {
                for item in exact.prefix(24) {
                    let bonus = item.syllableCount > 1 ? 680 : 520
                    appendCandidate(text: item.word, matchedLength: fullRawLen, score: item.baseWeight + bonus)
                }
            }
        }

        // 2. Composed multi-character word from decoded syllables when >= 2 pairs
        if pairCount >= 2, let primaryCombo = fullCombos.first {
            var composed = ""
            var validAll = true
            for syl in primaryCombo {
                if let best = bestSingleChar(for: syl, boost: boostSnapshot) {
                    composed.append(best)
                } else {
                    validAll = false
                    break
                }
            }
            if validAll && composed.count == primaryCombo.count {
                appendCandidate(text: composed, matchedLength: fullRawLen, score: 1380)
            }

            // Prefix phrase matches (first 2 pairs) when typing >= 3 syllables
            if pairCount >= 3 {
                for combo2 in syllableCombos(upTo: 2) {
                    let key2 = combo2.joined()
                    if let items = exactMap[key2] {
                        for item in items.prefix(4) {
                            appendCandidate(text: item.word, matchedLength: 4, score: item.baseWeight + 320)
                        }
                    }
                }
            }
        }

        // 3. Leading single-syllable fallback (matchedLength = 2 raw keys) so user can pick char-by-char
        if let firstOptions = pairSyllables.first {
            for syl in firstOptions {
                if let singles = singleCharMap[syl] {
                    for item in singles.prefix(pairCount == 1 ? 24 : 10) {
                        appendCandidate(text: item.word, matchedLength: 2, score: item.baseWeight + (pairCount == 1 ? 420 : 0))
                    }
                }
            }
        }

        // 4. Fallback: if user typed a Quanpin word while in Shuangpin mode and no Shuangpin hits matched
        if scored.isEmpty {
            return queryQuanpin(cleaned, limit: limit)
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.matchedLength != rhs.matchedLength { return lhs.matchedLength > rhs.matchedLength }
            return lhs.text < rhs.text
        }
        return (display, Array(scored.prefix(limit)))
    }

    private func bestSingleChar(for syllable: String, boost: [String: Int]) -> String? {
        if let exact = singleCharMap[syllable], let first = exact.max(by: {
            ($0.baseWeight + (boost[$0.word] ?? 0)) < ($1.baseWeight + (boost[$1.word] ?? 0))
        }) {
            return first.word
        }
        // Prefix fallback for trailing partial syllable
        var best: (String, Int)?
        for (syl, items) in singleCharMap where syl.hasPrefix(syllable) {
            if let top = items.first {
                let s = top.baseWeight + (boost[top.word] ?? 0)
                if best == nil || s > best!.1 {
                    best = (top.word, s)
                }
            }
        }
        return best?.0
    }

    /// Maps ASCII punctuation typed while Chinese Bridge is active into full-width Chinese punctuation.
    public static func chinesePunctuation(for ascii: Character) -> String? {
        switch ascii {
        case ",": return "，"
        case ".": return "。"
        case "?": return "？"
        case "!": return "！"
        case ";": return "；"
        case ":": return "："
        case "(": return "（"
        case ")": return "）"
        case "\\": return "、"
        case "<": return "《"
        case ">": return "》"
        default: return nil
        }
    }
}
