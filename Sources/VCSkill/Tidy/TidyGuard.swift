import Foundation
import VCCore

/// 整理の結果を、**コードで検査する**（SPEC F79(4)）。通らなければ、**元の文字を入力する**（言語モデルの出力は、信頼しない）。
/// 検査は、「整える」の、**極端な長さの変化**（別の文を作った・ほとんど消した）だけを、断る（**検査は、なるべく緩く**：数字・否定の検査は、置かない。利用者の判断：2026-11-29）。
public enum TidyRejection: Error, Equatable, CustomStringConvertible, Sendable {
    /// 出力から、`<tidied_text>` を、取り出せない。
    case unreadable
    /// 長さが、極端に違う。
    case lengthChanged
    /// モデルが、失敗した・使えない。
    case failed(String)
    /// 時間内に、終わらなかった。
    case timedOut

    public var description: String {
        switch self {
        case .unreadable: return tr("整理の結果を読めませんでした")
        case .lengthChanged: return tr("整理で長さが大きく変わったので、元の文字を入れました")
        case let .failed(why): return tr("整理できませんでした（\(why)）")
        case .timedOut: return tr("整理が間に合いませんでした")
        }
    }
}

public enum TidyGuard {
    /// 整える価値のある、最小の長さ（これより短い文は、整理しない）。
    public static let minimumLength = 6
    /// 結果の長さの、元に対する範囲（言い直し・つなぎ言葉の除去で、縮む）。短い文は、絶対の差（`lengthSlack`）も許す。
    public static let lengthRange: ClosedRange<Double> = 0.4...1.6
    public static let lengthSlack = 6

    /// 出力から、整えた文字を取り出す（タグの中。なければ、nil）。
    public static func extract(_ response: String) -> String? {
        let hasOpen = response.contains("<tidied_text>"), hasClose = response.contains("</tidied_text>")
        guard hasOpen, hasClose,
              let open = response.range(of: "<tidied_text>"), let close = response.range(of: "</tidied_text>", range: open.upperBound..<response.endIndex) else { return nil }
        let text = String(response[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// タグがない出力の、取り出し：Apple の小さなモデルは、タグを付け忘れて、整えた文字だけを返すことがある。**元の文字と、文字の並びが、十分に重なる 1 行**だけ、整えた文字として受ける（ほかの言語へそれた出力・前置きのある出力・タグの残骸は、元の文字のまま）。
    /// 重なり：出力の 2 文字の並びの、`minimumOverlap` 以上が、元の文字にもある（つなぎ言葉を抜いた継ぎ目の分だけ、新しい並びができる）。
    public static func untagged(_ response: String, original: String) -> String? {
        let text = response.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("<"), !text.contains(">"), !text.contains("\n") else { return nil }
        let have = bigrams(original)
        let mine = bigrams(text)
        guard !mine.isEmpty else { return nil }
        let shared = mine.filter { have.contains($0) }.count
        return Double(shared) / Double(mine.count) >= minimumOverlap ? text : nil
    }

    public static let minimumOverlap = 0.6

    /// 句読点・空白を除いた、2 文字の並び。
    private static func bigrams(_ text: String) -> Set<String> {
        let letters = Array(text.filter { !$0.isWhitespace && !$0.isPunctuation })
        guard letters.count >= 2 else { return [] }
        return Set((0..<(letters.count - 1)).map { String(letters[$0...($0 + 1)]) })
    }

    /// 検査。通れば nil、通らなければ、その理由。
    public static func check(original: String, tidied: String) -> TidyRejection? {
        // 長さ
        let o = Double(original.count), t = Double(tidied.count)
        if abs(o - t) > Double(lengthSlack), !(lengthRange.contains(t / max(o, 1))) { return .lengthChanged }
        return nil
    }
}
