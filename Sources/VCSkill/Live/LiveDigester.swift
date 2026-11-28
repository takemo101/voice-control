import Foundation
import VCCore

/// いまの話（SPEC F83）：発話の流れから、いまの話題の要約を、**少しずつ**作り直す。
/// - 毎回、**前回の要約＋新しい発話**だけを渡す（全文を、毎回は、読まない）。
/// - 先に、新しい発話の中に、話題の変わり目が、あるかを、**番号で選ばせる**。あれば、そこまでで、いまの区間を終え（区間の要約になる）、そこから、新しい話題を始める。
/// - 区間が、長くなりすぎたら（時間・発話の数）、話題が変わらなくても、区切る。
/// - 出力は、信頼しない：`LiveDigestGuard` が、取り出しと、**話にない数字**を、検査する。**失敗しても、状態は、変えない**（発話は、次の更新で、また渡る）。
public struct LiveDigester: Sendable {
    public typealias Complete = Summarizer.Complete

    /// 1 回の呼び出しの時間の上限（秒）。
    public let timeout: TimeInterval
    /// 1 回に渡す、発話の文字数の目安（溜まっていたら、先の分だけ。残りは、次の更新）。
    public let budget: Int
    private let complete: Complete

    public init(engine: Engine, timeout: TimeInterval = 30, budget: Int = 2800) {
        self.init(timeout: timeout, budget: budget) { system, user in try await ModelCall.complete(engine: engine, system: system, user: user) }
    }

    public init(timeout: TimeInterval = 30, budget: Int = 2800, complete: @escaping Complete) {
        self.timeout = timeout
        self.budget = max(200, budget)
        self.complete = complete
    }

    /// 新しい発話を、状態に取り込む。成功なら、新しい状態（`consumed` に、渡した発話が入る）。渡した発話は、`pending` の先頭から、`budget` 文字まで。
    public func advance(_ state: LiveDigestState, pending: [LiveLine], now: Date) async -> Result<LiveDigestState, SummaryFailure> {
        guard let batch = firstBatch(pending) else { return .success(state) }
        var next = state
        var newTopicStart: Int?   // 新しい話題が始まる発話の位置（0 から）
        if let current = state.current {
            if Self.mustClose(current, batch: batch) {
                newTopicStart = 0
            } else {
                switch await detectSwitch(previous: current, batch: batch) {
                case let .success(position):
                    // 終える区間が短すぎる（変わり目の手前までで、数件）なら、細かな揺れとして、無視する
                    if let position, current.lineCount + position >= LiveSchedule.minimumSectionLines { newTopicStart = position }
                case let .failure(why): return .failure(why)
                }
            }
        }
        if let start = newTopicStart, let current = state.current {
            var closing = current
            if start > 0, start <= Self.keepAsItIsUpTo {
                // 変わり目の手前の数件は、締めの言葉（「以上です」「お願いします」）のことが多い：要約を作り直すと、本題の要点が、締めの言葉に、置き換わる。そのまま残して、範囲だけ延ばす
                closing.to = max(closing.to, batch[start - 1].date)
                closing.lineCount += start
            } else if start > 0 {
                switch await digest(previous: current, lines: Array(batch[..<start]), now: now) {
                case let .success(updated): closing = updated
                case let .failure(why): return .failure(why)
                }
            }
            switch await digest(previous: nil, lines: Array(batch[start...]), now: now) {
            case let .success(started): next.current = started
            case let .failure(why): return .failure(why)
            }
            next.sections.append(closing)
        } else {
            switch await digest(previous: state.current, lines: batch, now: now) {
            case let .success(updated): next.current = updated
            case let .failure(why): return .failure(why)
            }
        }
        next.consumed.formUnion(batch.map(\.id))
        return .success(next)
    }

    /// 区間を終えるとき、変わり目の手前が、これ以下の件数なら、要約は、作り直さない。
    static let keepAsItIsUpTo = 2

    /// 区間が長すぎる（時間・発話の数）か：話題が変わらなくても、区切る。
    static func mustClose(_ current: LiveDigest, batch: [LiveLine]) -> Bool {
        guard let last = batch.last else { return false }
        return last.date.timeIntervalSince(current.from) > LiveSchedule.maxSectionSeconds || current.lineCount + batch.count > LiveSchedule.maxSectionLines
    }

    /// 先頭から、`budget` 文字までの発話（1 つが長ければ、その 1 つ）。
    private func firstBatch(_ pending: [LiveLine]) -> [LiveLine]? {
        guard !pending.isEmpty else { return nil }
        let chunk = SummaryChunker.chunks(pending.map(\.summaryLine), budget: budget).first ?? []
        return Array(pending.prefix(max(chunk.count, 1)))
    }

    /// 話題の変わり目：新しい話題が始まる発話の位置（0 から）。変わらない・読めないなら nil。
    private func detectSwitch(previous: LiveDigest, batch: [LiveLine]) async -> Result<Int?, SummaryFailure> {
        switch await ask(system: LiveDigestPrompt.switchSystem, user: LiveDigestPrompt.switchUser(previous: previous.text, lines: batch.map(\.summaryLine))) {
        case let .success(output):
            return .success(LiveDigestGuard.extractSwitch(ToolLoopAgent.withoutThinking(output), lines: batch.map { $0.summaryLine.formatted }).map { $0 - 1 })
        case let .failure(why): return .failure(why)
        }
    }

    /// 前回の要約（なければ nil）と、新しい発話から、いまの話題の要約を作る。
    private func digest(previous: LiveDigest?, lines: [LiveLine], now: Date) async -> Result<LiveDigest, SummaryFailure> {
        let summaryLines = lines.map(\.summaryLine)
        switch await ask(system: LiveDigestPrompt.updateSystem, user: LiveDigestPrompt.updateUser(previous: previous?.text, lines: summaryLines)) {
        case let .failure(why): return .failure(why)
        case let .success(output):
            guard let extracted = LiveDigestGuard.extract(ToolLoopAgent.withoutThinking(output)) else { return .failure(.unreadable) }
            let text = ([extracted.topic] + extracted.points).joined(separator: "\n")
            let source = ([previous?.text ?? ""] + summaryLines.map(\.formatted)).joined(separator: "\n")
            if let why = LiveDigestGuard.check(text: text, source: source) { return .failure(why) }
            let first = lines.first?.date ?? now, last = lines.last?.date ?? now
            return .success(LiveDigest(id: previous?.id ?? UUID(), topic: extracted.topic, points: extracted.points,
                                       from: min(previous?.from ?? first, first), to: max(previous?.to ?? last, last),
                                       lineCount: (previous?.lineCount ?? 0) + lines.count, updatedAt: now))
        }
    }

    /// 言語モデルへの 1 回の呼び出し（時間の上限つき）。失敗は、要約の失敗の種類に直す。
    private func ask(system: String, user: String) async -> Result<String, SummaryFailure> {
        let complete = self.complete
        do { return .success(try await ModelCall.withTimeout(timeout) { try await complete(system, user) }) }
        catch is ModelCall.TimeoutError { return .failure(.timedOut) }
        catch is CancellationError { return .failure(.failed(tr("取りやめ"))) }
        catch { return .failure(.failed("\(error)")) }
    }
}
