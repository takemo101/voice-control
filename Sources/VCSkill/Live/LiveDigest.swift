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

/// 1 つの話題の要約（いまの話・終わった区間のどちらも、この形）。
public struct LiveDigest: Sendable, Equatable, Identifiable {
    public let id: UUID
    /// 短い題（1 行）。
    public var topic: String
    /// 要点（短い文を、最大 `LiveDigestGuard.maxPoints` 個）。
    public var points: [String]
    /// その話題の、最初・最後の発話の時刻（区間の範囲。カードを差し込む位置・畳む範囲の目印）。
    public var from: Date
    public var to: Date
    /// その話題の発話の数。
    public var lineCount: Int
    /// 要約を作った時刻。
    public var updatedAt: Date

    public init(id: UUID, topic: String, points: [String], from: Date, to: Date, lineCount: Int, updatedAt: Date) {
        self.id = id; self.topic = topic; self.points = points; self.from = from; self.to = to; self.lineCount = lineCount; self.updatedAt = updatedAt
    }

    /// 題と要点の文字（数字の検査の元・次の更新の「前回」に渡す）。
    var text: String { ([topic] + points).joined(separator: "\n") }
}

/// いまの話の、全体の状態（値。**純粋**）：いまの話題・終わった区間・もう渡した発話。
public struct LiveDigestState: Sendable, Equatable {
    public var current: LiveDigest?
    /// 終わった区間（時系列）。
    public var sections: [LiveDigest] = []
    /// すでに要約に入れた発話（発話の削除・遅れて届いた発話があっても、同じ発話を 2 度渡さない）。
    public var consumed: Set<UUID> = []

    public init(current: LiveDigest? = nil, sections: [LiveDigest] = [], consumed: Set<UUID> = []) {
        self.current = current; self.sections = sections; self.consumed = consumed
    }

    /// まだ要約に入れていない発話（渡された順のまま）。
    public func pending(_ lines: [LiveLine]) -> [LiveLine] { lines.filter { !consumed.contains($0.id) } }

    /// 話題の流れ（終わった区間 → いま）。
    public var flow: [LiveDigest] { sections + (current.map { [$0] } ?? []) }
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
    /// 1 つの区間の長さの上限（これを超えたら、話題が変わらなくても、区切る）。
    public static let maxSectionSeconds: TimeInterval = 600
    public static let maxSectionLines = 80
    /// 区間の短さの下限：これより短い区間になる変わり目は、無視する（話の細かい揺れで、区間が、細かく切れない）。
    public static let minimumSectionLines = 3

    /// 更新を始めてよいか。`sinceLastRun`：前回の更新（なければ、会議を始めて）から、何秒。`sinceFailure`：前回の失敗から、何秒（失敗していなければ nil）。
    public static func shouldRun(pending: Int, hasDigest: Bool, sinceLastRun: TimeInterval, sinceFailure: TimeInterval?, running: Bool) -> Bool {
        guard !running, pending > 0 else { return false }
        if let sinceFailure, sinceFailure < retryAfterFailure { return false }
        return pending >= (hasDigest ? minimumLines : firstMinimumLines) || sinceLastRun >= interval
    }
}
