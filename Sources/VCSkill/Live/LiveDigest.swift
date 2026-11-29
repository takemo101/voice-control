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

/// いまの話の状態（値。**純粋**）：途中結果と、もう渡した発話。
public struct LiveDigestState: Sendable, Equatable {
    public var digest: LiveDigest?
    /// すでに要約に入れた発話（発話の削除・遅れて届いた発話があっても、同じ発話を 2 度渡さない）。
    public var consumed: Set<UUID> = []

    public init(digest: LiveDigest? = nil, consumed: Set<UUID> = []) { self.digest = digest; self.consumed = consumed }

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
