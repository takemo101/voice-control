import Foundation
import VCCore

/// 語彙・置き換えの行の、使えない理由（外から来た文字は、保存のときに、ここで 1 回だけ検査する）。
public enum WordListIssue: Error, Equatable, CustomStringConvertible {
    case empty
    case tooShort
    case tooLong(Int)
    case notAWord
    case tooMany(Int)
    case noArrow
    case replacementEmpty
    case replacementTooLong(Int)
    case sameWord

    public var description: String {
        switch self {
        case .empty: return tr("語が空です")
        case .tooShort: return tr("1 文字の語は、使えません（ふつうの語の一部を、巻き込むため）")
        case let .tooLong(limit): return tr("語が長すぎます（\(limit) 文字まで）")
        case .notAWord: return tr("文字（かな・漢字・英数字）を含み、「<」「>」・制御文字を含まない語にしてください")
        case let .tooMany(limit): return tr("行が多すぎます（\(limit) 行まで）")
        case .noArrow: return tr("「認識された形 → 正しい形」の書き方にしてください")
        case .replacementEmpty: return tr("置き換えたあとの語が、空です")
        case let .replacementTooLong(limit): return tr("置き換えたあとの語が長すぎます（\(limit) 文字まで）")
        case .sameWord: return tr("置き換える前と後が、同じです")
        }
    }
}

/// **語彙**（SPEC F84）：正しく書いてほしい名前・用語。認識に渡し（聞き取りの手がかり）、整理・要約のプロンプトにも渡す。**利用者が書いた語だけ**を持つ。
public enum Vocabulary {
    public static let minLength = 2
    public static let maxLength = 40
    public static let maxCount = 200

    /// 1 行の検査と整形（前後の空白を除き、途中の空白は 1 つにする。濁点などを分けた形は、1 文字の形にそろえる）。
    public static func normalize(_ word: String) -> Result<String, WordListIssue> {
        let collapsed = word.precomposedStringWithCanonicalMapping.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if collapsed.isEmpty { return .failure(.empty) }
        if collapsed.contains(where: { $0 == "<" || $0 == ">" || $0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }) { return .failure(.notAWord) }
        if !collapsed.contains(where: { $0.isLetter || $0.isNumber }) { return .failure(.notAWord) }
        if collapsed.count < minLength { return .failure(.tooShort) }
        if collapsed.count > maxLength { return .failure(.tooLong(maxLength)) }
        return .success(collapsed)
    }

    /// 設定の語彙（使える行だけ・重複〔大文字小文字を区別しない〕は 1 つ・上限まで）。読むときは、不正な行を飛ばす（保存のときに、`validate` が、理由を出す）。
    public static func words(setting: [String]?) -> [String] {
        var seen = Set<String>(), result: [String] = []
        for line in setting ?? [] {
            guard case let .success(word) = normalize(line), seen.insert(word.lowercased()).inserted else { continue }
            result.append(word)
            if result.count == maxCount { break }
        }
        return result
    }

    /// 編集欄の行を、検査する：使える行（整形済み・重複なし）と、最初の不正な行の理由。**不正な行があれば、保存しない**ために使う。
    public static func validate(lines: [String]) -> (words: [String], problem: (line: String, issue: WordListIssue)?) {
        var seen = Set<String>(), result: [String] = []
        for line in lines {
            switch normalize(line) {
            case let .failure(issue): return (result, (line, issue))
            case let .success(word): if seen.insert(word.lowercased()).inserted { result.append(word) }
            }
        }
        if result.count > maxCount { return (Array(result.prefix(maxCount)), ("", .tooMany(maxCount))) }
        return (result, nil)
    }
}

/// **置き換え**（SPEC F84）：「認識された形 → 正しい形」を、**文字列の一致で**行う（言語モデルは使わない）。
/// - 英数字の語（`AI`）：前後が、英数字のつながりでないとき（`said` の中の `ai` には、当たらない）。大文字・小文字は、区別しない。
/// - それ以外（日本語）：部分の一致。
/// - 長い語を先に。**1 回の走査**：置き換えた結果に、もう一度、当てない（`a → b`・`b → c` は、連鎖しない）。
public enum WordReplacements {
    public struct Rule: Equatable, Sendable {
        public let from: String
        public let to: String
        public init(from: String, to: String) { self.from = from; self.to = to }
    }

    public static let maxFromLength = 40
    public static let maxToLength = 80
    public static let maxCount = 200
    /// 「→」のほか、打ちやすい「=>」「->」も読む。
    private static let arrows = ["→", "=>", "->"]

    /// 1 行を読む。
    public static func parse(_ line: String) -> Result<Rule, WordListIssue> {
        var split: (Range<String.Index>)?
        for arrow in arrows {
            if let found = line.range(of: arrow), split == nil || found.lowerBound < split!.lowerBound { split = found }
        }
        guard let split else { return .failure(line.trimmingCharacters(in: .whitespaces).isEmpty ? .empty : .noArrow) }
        let from: String
        switch Vocabulary.normalize(String(line[..<split.lowerBound])) {
        case let .success(word): from = word
        case let .failure(issue): return .failure(issue == .tooLong(Vocabulary.maxLength) ? .tooLong(maxFromLength) : issue)
        }
        let to = String(line[split.upperBound...]).precomposedStringWithCanonicalMapping.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if to.isEmpty { return .failure(.replacementEmpty) }
        if to.contains(where: { $0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }) { return .failure(.notAWord) }
        if to.count > maxToLength { return .failure(.replacementTooLong(maxToLength)) }
        if from == to { return .failure(.sameWord) }   // 大文字・小文字だけの違い（github → GitHub）は、置き換えとして使える
        return .success(Rule(from: from, to: to))
    }

    /// 設定の置き換え（使える行だけ・上限まで）。読むときは、不正な行を飛ばす。
    public static func rules(setting: [String]?) -> [Rule] {
        var result: [Rule] = []
        for line in setting ?? [] {
            guard case let .success(rule) = parse(line) else { continue }
            result.append(rule)
            if result.count == maxCount { break }
        }
        return result
    }

    /// 編集欄の行を、検査する（`Vocabulary.validate` と同じ）。
    public static func validate(lines: [String]) -> (rules: [Rule], problem: (line: String, issue: WordListIssue)?) {
        var result: [Rule] = []
        for line in lines {
            switch parse(line) {
            case let .failure(issue): return (result, (line, issue))
            case let .success(rule): result.append(rule)
            }
        }
        if result.count > maxCount { return (Array(result.prefix(maxCount)), ("", .tooMany(maxCount))) }
        return (result, nil)
    }

    /// 行の書き方（保存する形）。
    public static func line(_ rule: Rule) -> String { "\(rule.from) → \(rule.to)" }

    private struct Compiled {
        let from: [Character]   // 大文字を小文字にそろえた形
        let to: String
        let wholeWord: Bool
    }

    private static func fold(_ c: Character) -> Character {
        if let v = c.asciiValue, v >= 65, v <= 90 { return Character(UnicodeScalar(v + 32)) }
        return c
    }

    private static func isAsciiWord(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) }

    /// `text` に、置き換えをかける。
    public static func apply(_ rules: [Rule], to text: String) -> String {
        guard !rules.isEmpty, !text.isEmpty else { return text }
        let compiled = rules.sorted { $0.from.count > $1.from.count }.map { rule -> Compiled in
            let chars = Array(rule.from)
            return Compiled(from: chars.map(fold), to: rule.to, wholeWord: isAsciiWord(chars[0]) && isAsciiWord(chars[chars.count - 1]))
        }
        let src = Array(text)
        var out = ""
        var index = 0
        while index < src.count {
            if let hit = compiled.first(where: { matches($0, in: src, at: index) }) {
                out += hit.to
                index += hit.from.count
            } else {
                out.append(src[index])
                index += 1
            }
        }
        return out
    }

    private static func matches(_ rule: Compiled, in src: [Character], at index: Int) -> Bool {
        let n = rule.from.count
        guard index + n <= src.count else { return false }
        for k in 0..<n where fold(src[index + k]) != rule.from[k] { return false }
        if rule.wholeWord {
            if index > 0, isAsciiWord(src[index - 1]) { return false }
            if index + n < src.count, isAsciiWord(src[index + n]) { return false }
        }
        return true
    }
}

/// **貼り付け方**（SPEC F85）。設定 `pasteMode`。
public enum PasteMode: String, CaseIterable, Sendable {
    /// 貼ったあと、元のクリップボードへ戻す（F28。既定）。
    case paste
    /// 貼ったあとも、入力した文字を、クリップボードに残す。
    case keep
    /// 貼らず、クリップボードへコピーするだけ（許可が、要らない）。
    case copy
}

extension Settings {
    /// 設定の貼り付け方。なければ・知らない値は、既定（貼って、戻す）。
    public var pasteModeValue: PasteMode { pasteMode.flatMap(PasteMode.init(rawValue:)) ?? .paste }
}
