import Foundation

/// いまの話（SPEC F83）に渡す、確定した 1 つの発話（話し手の名前つき）。
public struct LiveLine: Sendable, Equatable {
    public let id: UUID
    public let date: Date
    public let speaker: String
    public let text: String
    public init(id: UUID, date: Date, speaker: String, text: String) { self.id = id; self.date = date; self.speaker = speaker; self.text = text }

    var summaryLine: SummaryLine { SummaryLine(speaker: speaker, text: text) }
}

/// 会議の途中結果：いま話している話題（短い題）と、ここまでの要点。毎回、前回のものを、**上書き**する（履歴は、持たない）。
public struct LiveDigest: Sendable, Equatable {
    /// いま話している話題（1 行）。
    public var topic: String
    /// ここまでの要点（短い文を、最大 `LiveDigestGuard.maxPoints` 個）。
    public var points: [String]
    /// 作った時刻。
    public var updatedAt: Date

    public init(topic: String, points: [String], updatedAt: Date) { self.topic = topic; self.points = points; self.updatedAt = updatedAt }

    /// 題と要点の文字（数字の検査の元・次の更新の「前回」に渡す）。
    var text: String { ([topic] + points).joined(separator: "\n") }
}

/// 更新が起きた時点の、「いまの話」の記録（会話のリストの途中に、入れる目印）。**更新のたびに、1 つ**。
public struct LiveMark: Sendable, Equatable, Identifiable {
    public let id: UUID
    /// 更新に使った、最後の発話の時刻（会話のリストの、目印を入れる位置の、代わり：下の発話が、消された・ないとき）。
    public let at: Date
    /// 更新に使った、**最後の発話**（会話のリストで、目印を、その直後に入れる）。同時刻の別の発話・時刻の並びのずれに、影響されない。
    public let afterEntry: UUID?
    /// 更新した時刻。
    public let updatedAt: Date
    /// そのときの、いまの話題。
    public let topic: String
    /// この更新で取り込んだ、**新しい発話が、いま言ったこと**（1 文）。要点が上限に達して、増えなくなっても、目印に、何かが出る。モデルが書かなければ nil。
    public let recent: String?
    /// 前回に、なかった要点（この更新で、増えたもの）。
    public let newPoints: [String]

    public init(id: UUID = UUID(), at: Date, afterEntry: UUID? = nil, updatedAt: Date, topic: String, recent: String? = nil, newPoints: [String]) {
        self.id = id; self.at = at; self.afterEntry = afterEntry; self.updatedAt = updatedAt; self.topic = topic; self.recent = recent; self.newPoints = newPoints
    }
}

/// いまの話の状態（値。**純粋**）：途中結果・更新ごとの目印・もう渡した発話。
public struct LiveDigestState: Sendable, Equatable {
    public var digest: LiveDigest?
    /// 更新ごとの目印（時系列）。
    public var marks: [LiveMark] = []
    /// すでに要約に入れた発話（発話の削除・遅れて届いた発話があっても、同じ発話を 2 度渡さない）。
    public var consumed: Set<UUID> = []

    public init(digest: LiveDigest? = nil, marks: [LiveMark] = [], consumed: Set<UUID> = []) { self.digest = digest; self.marks = marks; self.consumed = consumed }

    /// まだ要約に入れていない発話（渡された順のまま）。
    public func pending(_ lines: [LiveLine]) -> [LiveLine] { lines.filter { !consumed.contains($0.id) } }
}

/// 更新の時機（**純粋**）。値は、仮：実際の会議と、各エンジンの速さで、測ってから決める。
public enum LiveSchedule {
    /// これだけ（確定した発話が）たまったら、更新する（最初の更新は、`firstMinimumLines`）。
    public static let minimumLines = 5
    public static let firstMinimumLines = 3
    /// 新しい発話が 1 つでもあれば、前回からこれだけたつと、更新する（秒）。
    public static let interval: TimeInterval = 60
    /// 失敗したあと、もう一度試すまで、待つ（秒）。
    public static let retryAfterFailure: TimeInterval = 60

    /// 更新を始めてよいか。`sinceLastRun`：前回の更新（なければ、会議を始めて）から、何秒。`sinceFailure`：前回の失敗から、何秒（失敗していなければ nil）。
    public static func shouldRun(pending: Int, hasDigest: Bool, sinceLastRun: TimeInterval, sinceFailure: TimeInterval?, running: Bool) -> Bool {
        guard !running, pending > 0 else { return false }
        if let sinceFailure, sinceFailure < retryAfterFailure { return false }
        return pending >= (hasDigest ? minimumLines : firstMinimumLines) || sinceLastRun >= interval
    }
}
