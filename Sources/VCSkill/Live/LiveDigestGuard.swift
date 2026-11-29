import Foundation

/// いまの話の出力の検査（**コード**。モデルの出力は、信頼しない）：囲みから、題と要点を取り出す・長さを切る・**話にない数字を出さない**。
public enum LiveDigestGuard {
    public static let maxTopicLength = 30
    public static let maxPoints = 5
    public static let maxPointLength = 60
    public static let maxRecentLength = 70

    /// 出力から、題と要点を取り出す。題が取り出せなければ nil。
    /// **囲みの名前も・閉じ方も、当てにしない**（小さなモデルは、`<topic>` を `<release>` や `<採用>` に替えたり、閉じる囲み・`<points>` を、書き忘れる）：`<points>` の手前の、最初の空でない行（囲みを外したもの）が、題。要点は、`<points>` の中の行・`<points>` がなければ、題より後の行。
    static func extract(_ response: String) -> (topic: String, points: [String])? {
        if response.contains("<transcript") || response.contains("<previous") { return nil }   // 入力の囲みを写した出力は、使わない
        let head: String, rest: String
        if let open = response.range(of: "<points>") {
            head = String(response[..<open.lowerBound]); rest = String(response[open.upperBound...])
        } else {
            let lines = response.split(separator: "\n", omittingEmptySubsequences: true)
            guard let first = lines.first else { return nil }
            head = String(first); rest = lines.dropFirst().joined(separator: "\n")
        }
        guard let topicLine = head.split(separator: "\n").lazy.compactMap({ clean(String($0), limit: maxTopicLength) }).first else { return nil }
        var pointsBody = rest
        if let close = pointsBody.range(of: "</points>") { pointsBody = String(pointsBody[..<close.lowerBound]) }
        let points = pointsBody.split(separator: "\n").compactMap { clean(String($0), limit: maxPointLength) }.prefix(maxPoints)
        return (topicLine, Array(points))
    }

    /// 「この間」の 1 文を取り出す（`<recent>…</recent>`。閉じ方の揺れ〔`/recent>`〕・囲みなしも受ける）。入力を写した答え・空は、nil。
    static func extractRecent(_ response: String) -> String? {
        if response.contains("<transcript") { return nil }
        var text = response
        if let open = text.range(of: "<recent>") { text = String(text[open.upperBound...]) }
        if let close = text.range(of: #"<?/+recent>?"#, options: .regularExpression) { text = String(text[..<close.lowerBound]) }
        return clean(text.split(separator: "\n").first.map(String.init) ?? "", limit: maxRecentLength)
    }

    /// 1 行に整える：箇条書きの印・見出しの印・強調・残った囲みを外し、長ければ切る（切ったら「…」）。空なら nil。
    static func clean(_ text: String, limit: Int) -> String? {
        var line = SummaryGuard.plain(text).replacingOccurrences(of: "\n", with: " ")
        line = line.replacingOccurrences(of: #"^\s*(?:[-*•・]+|#+)\s*"#, with: "", options: .regularExpression)
        line = line.replacingOccurrences(of: #"</?[^<>\n]{1,40}>"#, with: "", options: .regularExpression)   // どんな名前の囲みも、外す
        line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "<", with: "").replacingOccurrences(of: ">", with: "")
        line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.isEmpty { return nil }
        return line.count > limit ? String(line.prefix(limit)) + "…" : line
    }

    /// 検査。通れば nil。`source`：元の文字（前回の要約・発話）。
    static func check(text: String, source: String) -> SummaryFailure? { SummaryGuard.check(summary: text, source: source) }
}
