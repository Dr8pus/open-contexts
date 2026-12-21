import Foundation

public enum WindowSearch {
    public struct Match {
        public let window: WindowInfo
        public let appRanges: [NSRange]
        public let titleRanges: [NSRange]
        fileprivate let score: Int

        public var rank: Int { score }

        public init(window: WindowInfo, appRanges: [NSRange], titleRanges: [NSRange], score: Int) {
            self.window = window
            self.appRanges = appRanges
            self.titleRanges = titleRanges
            self.score = score
        }
    }

    private struct LooseUnit {
        let text: String
        let range: NSRange
    }

    /// Matches a query against an app name using the same ranking and pinyin rules as window search.
    public static func matchName(_ name: String, query: String) -> (score: Int, ranges: [NSRange])? {
        var ranges: [NSRange] = []
        var score = 0
        for token in query.split(whereSeparator: \.isWhitespace) {
            guard let match = matchText(name, token: String(token)) else { return nil }
            ranges += match.ranges
            score += match.score
        }
        return (score, ranges)
    }

    /// Permissive matcher for launch candidates: accepts full pinyin, syllable initials,
    /// partial syllables and mixed abbreviations (微信: weixin / wx / wxin / we).
    public static func matchNameLoose(_ name: String, query: String) -> (score: Int, ranges: [NSRange])? {
        let units = looseUnits(for: name)
        var ranges: [NSRange] = []
        var score = 0
        for token in query.split(whereSeparator: \.isWhitespace) {
            let token = String(token)
            let match = matchText(name, token: token) ?? looseMatch(units: units, token: token)
            guard let match else { return nil }
            ranges += match.ranges
            score += match.score
        }
        return (score, ranges)
    }

    private static func looseUnits(for text: String) -> [LooseUnit] {
        var units: [LooseUnit] = []
        var wordStart: String.Index?
        var word = ""

        func flushWord() {
            guard let start = wordStart, !word.isEmpty else { return }
            let end = text.index(start, offsetBy: word.count)
            units.append(LooseUnit(text: word.lowercased(), range: NSRange(start..<end, in: text)))
            wordStart = nil
            word = ""
        }

        for index in text.indices {
            let character = text[index]
            if let scalar = character.unicodeScalars.first, isHan(scalar) {
                flushWord()
                let end = text.index(after: index)
                units.append(LooseUnit(text: pinyin(for: character), range: NSRange(index..<end, in: text)))
            } else if character.isLetter || character.isNumber {
                if wordStart == nil { wordStart = index }
                word.append(character)
            } else {
                flushWord()
            }
        }
        flushWord()
        return units
    }

    private static func looseMatch(units: [LooseUnit], token: String) -> (score: Int, ranges: [NSRange])? {
        let token = token.lowercased()
        guard !token.isEmpty, !units.isEmpty else { return nil }
        var best: (score: Int, ranges: [NSRange])?
        for start in units.indices {
            var remaining = Substring(token)
            var ranges: [NSRange] = []
            var skipped = 0
            var consumed = 0
            var index = start
            while index < units.count, !remaining.isEmpty {
                let unit = units[index]
                var matchedLength = 0
                for length in stride(from: min(unit.text.count, remaining.count), through: 1, by: -1) {
                    if remaining.hasPrefix(unit.text.prefix(length)) {
                        matchedLength = length
                        break
                    }
                }
                if matchedLength > 0 {
                    ranges.append(unit.range)
                    remaining = remaining.dropFirst(matchedLength)
                    consumed += matchedLength
                } else {
                    skipped += 1
                }
                index += 1
            }
            guard remaining.isEmpty else { continue }
            let score = 700 - skipped * 30 - start * 5 + consumed
            if best == nil || score > best!.score {
                best = (score, ranges)
            }
        }
        return best
    }

    public static func filter(_ windows: [WindowInfo], query: String) -> [Match] {
        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else {
            return windows.map { Match(window: $0, appRanges: [], titleRanges: [], score: 0) }
        }
        // Swift's stable sort keeps the original window order for equal scores.
        return windows.compactMap { match($0, tokens: tokens) }.sorted { $0.score > $1.score }
    }

    public static func match(_ window: WindowInfo, query: String) -> Match? {
        match(window, tokens: query.split(whereSeparator: \.isWhitespace).map(String.init))
    }

    private static func match(_ window: WindowInfo, tokens: [String]) -> Match? {
        var appRanges: [NSRange] = []
        var titleRanges: [NSRange] = []
        var score = 0
        for token in tokens {
            let app = matchText(window.appName, token: token)
            let title = matchText(window.displayTitle, token: token)
            guard app != nil || title != nil else { return nil }
            appRanges += app?.ranges ?? []
            titleRanges += title?.ranges ?? []
            score += max(app?.score ?? Int.min, title?.score ?? Int.min)
        }
        return Match(window: window, appRanges: appRanges, titleRanges: titleRanges, score: score)
    }

    private static func matchText(_ text: String, token: String) -> (score: Int, ranges: [NSRange])? {
        func isWordStart(_ index: String.Index) -> Bool {
            guard index != text.startIndex else { return true }
            let previous = text[text.index(before: index)]
            return !previous.isLetter && !previous.isNumber
                || previous.isLowercase && text[index].isUppercase
        }

        if let range = text.range(of: token, options: [.caseInsensitive, .diacriticInsensitive]) {
            let score = range == text.startIndex..<text.endIndex ? 1_000
                : range.lowerBound == text.startIndex ? 700
                : isWordStart(range.lowerBound) ? 600 : 500
            return (score, [NSRange(range, in: text)])
        }

        return matchPinyin(text, token: token)
    }

    /// Matches an ASCII token against the toneless pinyin of Chinese characters, e.g. "weixin" or "weix" for 微信.
    /// The match starts at a character and may end inside the last syllable; highlights cover whole characters.
    private static func matchPinyin(_ text: String, token: String) -> (score: Int, ranges: [NSRange])? {
        guard token.unicodeScalars.allSatisfy(\.isASCII),
              text.unicodeScalars.contains(where: isHan) else { return nil }
        let token = token.lowercased()
        let indices = Array(text.indices)
        let syllables = indices.map { pinyin(for: text[$0]) }

        for start in indices.indices where syllables[start].first.map({ token.hasPrefix(String($0)) }) == true {
            var remaining = Substring(token)
            var end = start
            var endsMidSyllable = false
            while end < indices.count, !remaining.isEmpty {
                let syllable = syllables[end]
                if remaining.hasPrefix(syllable) {
                    remaining = remaining.dropFirst(syllable.count)
                } else if syllable.hasPrefix(remaining) {
                    remaining = ""
                    endsMidSyllable = true
                } else {
                    break
                }
                end += 1
            }
            guard remaining.isEmpty else { continue }
            let range = indices[start]..<(end < indices.count ? indices[end] : text.endIndex)
            // Pinyin matches rank just below the equivalent literal match.
            let score = !endsMidSyllable && range == text.startIndex..<text.endIndex ? 950
                : start == 0 ? 650
                : isHan(text[indices[start]].unicodeScalars.first!) || !text[indices[start - 1]].isLetter ? 550 : 450
            return (score, [NSRange(range, in: text)])
        }
        return nil
    }

    private static let pinyinCache = NSCache<NSString, NSString>()

    private static func pinyin(for character: Character) -> String {
        guard let scalar = character.unicodeScalars.first, isHan(scalar) else { return character.lowercased() }
        let key = String(character) as NSString
        if let cached = pinyinCache.object(forKey: key) { return cached as String }
        let latin = String(character).applyingTransform(.mandarinToLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false)?
            .lowercased().filter { !$0.isWhitespace } ?? ""
        let value = latin.isEmpty ? character.lowercased() : latin
        pinyinCache.setObject(value as NSString, forKey: key)
        return value
    }

    private static func isHan(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2EBEF: true
        default: false
        }
    }
}
