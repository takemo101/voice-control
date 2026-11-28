import Foundation

/// いまの話の出力の検査（**コード**。モデルの出力は、信頼しない）：囲みから、題と要点を取り出す・長さを切る・**話にない数字を出さない**。
public enum LiveDigestGuard {
    public static let maxTopicLength = 30
    public static let maxPoints = 3
    public static let maxPointLength = 60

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

    /// 話題の変わり目の番号（1 から）を取り出す。`nil`：変わらない・読めない・範囲外（読めないときも、変わらないことにする：誤って区切るより、続けるほうが、害が小さい）。
    /// `<switch>3</switch>` が正式。小さなモデルは、囲みを書かずに、「3」や、行をそのまま写した「[3] 相手: …」を返すので、**先頭の番号**も、受ける。
    /// ただし、番号のあとに文字があれば、**その番号の行と、合っているとき**だけ（小さなモデルは、ありもしない行を、作る）。`NONE` が付いていたら、変わらない。
    static func extractSwitch(_ response: String, lines: [String]) -> Int? {
        var body = response.trimmingCharacters(in: .whitespacesAndNewlines)
        if let open = body.range(of: "<switch>") {
            body = String(body[open.upperBound...])
            if let close = body.range(of: "</switch>") { body = String(body[..<close.lowerBound]) }
        }
        body = body.precomposedStringWithCompatibilityMapping
        guard !body.uppercased().hasPrefix("NONE"), let match = body.range(of: #"^\s*\[?\s*[0-9]{1,3}"#, options: .regularExpression),
              let number = Int(body[match].filter(\.isNumber)), (1...max(lines.count, 1)).contains(number) else { return nil }
        let rest = body[match.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " \t\n]:：.、"))
        if rest.isEmpty { return number }
        if rest.uppercased().hasPrefix("NONE") { return nil }
        // 写した行が、その番号の行と、合っているか（話し手の名前は、除く）
        let echoed = rest.replacingOccurrences(of: #"^(相手|自分)\s*[:：]\s*"#, with: "", options: .regularExpression).prefix(4)
        let actual = lines[number - 1].replacingOccurrences(of: #"^(相手|自分)\s*[:：]\s*"#, with: "", options: .regularExpression)
        return echoed.isEmpty || actual.hasPrefix(echoed) || actual.contains(echoed) ? number : nil
    }

    /// 検査。通れば nil。`source`：元の文字（前回の要約・発話）。
    static func check(text: String, source: String) -> SummaryFailure? { SummaryGuard.check(summary: text, source: source) }
}
