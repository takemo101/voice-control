import Foundation
import VCCore

/// 語彙の入力の、使えない理由（外から来た文字は、保存のときに、ここで 1 回だけ検査する）。
public enum WordListIssue: Error, Equatable, CustomStringConvertible {
    case empty
    case tooShort
    case tooLong(Int)
    case notAWord
    case tooMany(Int)
    case tooManyForms(Int)
    case termMissing
    case duplicateTerm
    case duplicateForm

    public var description: String {
        switch self {
        case .empty: return tr("語が空です")
        case .tooShort: return tr("1 文字の語は、使えません（ふつうの語の一部を、巻き込むため）")
        case let .tooLong(limit): return tr("語が長すぎます（\(limit) 文字まで）")
        case .notAWord: return tr("文字（かな・漢字・英数字）を含み、「<」「>」・制御文字を含まない語にしてください")
        case let .tooMany(limit): return tr("行が多すぎます（\(limit) 行まで）")
        case let .tooManyForms(limit): return tr("聞き間違いが多すぎます（1 語につき \(limit) 個まで）")
        case .termMissing: return tr("正しい綴りを入れてください")
        case .duplicateTerm: return tr("同じ綴りが、2 回あります")
        case .duplicateForm: return tr("同じ聞き間違いが、ほかの語にもあります")
        }
    }
}

/// **語彙**（SPEC F84）：名前・用語の一覧。1 件は、**正しい綴り**（`term`）と、任意の**聞き間違い**（`soundsLike`：認識が、書きがちな形）。
/// - `term` は、整理・要約・いまの話のプロンプトに、綴りとして渡る。
/// - `soundsLike` は、**文字列の一致で、`term` に置き換わる**（`WordReplacements`。言語モデルは使わない）。
/// **利用者が書いた語だけ**を持つ。
public enum Vocabulary {
    public static let minLength = 2
    public static let maxLength = 40
    public static let maxCount = 200
    public static let maxForms = 16

    /// 1 つの語（綴り・聞き間違い）の検査と整形（前後の空白を除き、途中の空白は 1 つにする。濁点などを分けた形は、1 文字の形にそろえる）。
    public static func normalize(_ word: String) -> Result<String, WordListIssue> {
        let collapsed = word.precomposedStringWithCanonicalMapping.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if collapsed.isEmpty { return .failure(.empty) }
        if collapsed.contains(where: { $0 == "<" || $0 == ">" || $0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }) { return .failure(.notAWord) }
        if !collapsed.contains(where: { $0.isLetter || $0.isNumber }) { return .failure(.notAWord) }
        if collapsed.count < minLength { return .failure(.tooShort) }
        if collapsed.count > maxLength { return .failure(.tooLong(maxLength)) }
        return .success(collapsed)
    }

    /// 編集欄の「聞き間違い」（「、」「,」「，」・改行で区切る）を、語に分ける。
    public static func forms(from text: String) -> [String] {
        text.split(whereSeparator: { "、,，\n".contains($0) }).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// 設定の語彙を、**読む**：使える件だけ（綴りが使えない件・重複した綴りは、飛ばす。使えない聞き間違いも、飛ばす）。保存のときは、`validate` が、理由を出す。
    public static func entries(setting: [VocabularyEntry]?) -> [VocabularyEntry] {
        var seen = Set<String>(), result: [VocabularyEntry] = []
        for entry in setting ?? [] {
            guard case let .success(term) = normalize(entry.term), seen.insert(term.lowercased()).inserted else { continue }
            var forms: [String] = [], formSeen = Set<String>()
            for form in entry.soundsLike {
                guard case let .success(word) = normalize(form), word != term, formSeen.insert(word.lowercased()).inserted else { continue }
                forms.append(word)
                if forms.count == maxForms { break }
            }
            result.append(VocabularyEntry(term: term, soundsLike: forms))
            if result.count == maxCount { break }
        }
        return result
    }

    /// 整理・要約・いまの話のプロンプトに渡す、綴り。
    public static func terms(setting: [VocabularyEntry]?) -> [String] { entries(setting: setting).map(\.term) }

    /// 聞き間違い → 正しい綴り の置き換え規則（認識した文字に、かける）。
    public static func rules(setting: [VocabularyEntry]?) -> [WordReplacements.Rule] {
        entries(setting: setting).flatMap { entry in entry.soundsLike.map { WordReplacements.Rule(from: $0, to: entry.term) } }
    }

    /// 編集欄を、**保存する前に、検査する**。何も書いていない行は、飛ばす。最初の問題で止まる（`term`：問題のあった行の綴り）。
    public static func validate(_ rows: [VocabularyEntry]) -> (entries: [VocabularyEntry], problem: (term: String, issue: WordListIssue)?) {
        var result: [VocabularyEntry] = []
        var terms = Set<String>(), allForms = Set<String>()
        for row in rows {
            let typedTerm = row.term.trimmingCharacters(in: .whitespacesAndNewlines)
            let typedForms = row.soundsLike.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if typedTerm.isEmpty && typedForms.isEmpty { continue }
            if typedTerm.isEmpty { return (result, (typedForms[0], .termMissing)) }
            let term: String
            switch normalize(typedTerm) { case let .success(word): term = word; case let .failure(issue): return (result, (typedTerm, issue)) }
            if !terms.insert(term.lowercased()).inserted { return (result, (term, .duplicateTerm)) }
            var forms: [String] = [], mine = Set<String>()
            for typed in typedForms {
                let form: String
                switch normalize(typed) { case let .success(word): form = word; case let .failure(issue): return (result, (typed, issue)) }
                if form == term || !mine.insert(form.lowercased()).inserted { continue }   // 綴りと同じ・同じ行の重複は、黙って 1 つに
                if !allForms.insert(form.lowercased()).inserted { return (result, (form, .duplicateForm)) }
                forms.append(form)
            }
            if forms.count > maxForms { return (result, (term, .tooManyForms(maxForms))) }
            result.append(VocabularyEntry(term: term, soundsLike: forms))
        }
        if result.count > maxCount { return (Array(result.prefix(maxCount)), ("", .tooMany(maxCount))) }
        return (result, nil)
    }
}

/// **置き換え**（SPEC F84）：「聞き間違い → 正しい綴り」を、**文字列の一致で**行う（言語モデルは使わない）。
/// - 英数字の語（`AI`）：前後が、英数字のつながりでないとき（`said` の中の `ai` には、当たらない）。大文字・小文字は、区別しない。
/// - それ以外（日本語）：部分の一致。
/// - 長い語を先に。**1 回の走査**：置き換えた結果に、もう一度、当てない（`a → b`・`b → c` は、連鎖しない）。
public enum WordReplacements {
    public struct Rule: Equatable, Sendable {
        public let from: String
        public let to: String
        public init(from: String, to: String) { self.from = from; self.to = to }
    }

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
