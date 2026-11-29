import Foundation
import VCCore

/// いまの話（SPEC F83）：発話の流れから、**ここまでの要点と、いまの話題**を、少しずつ作り直す。
/// - 毎回、**前回の要約＋新しい発話**だけを渡す（全文を、毎回は、読まない）。結果は、前回のものを、上書きする。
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

    /// 新しい発話を、途中結果に取り込む。成功なら、新しい状態（`consumed` に、渡した発話が入る）。渡した発話は、`pending` の先頭から、`budget` 文字まで。
    public func advance(_ state: LiveDigestState, pending: [LiveLine], now: Date) async -> Result<LiveDigestState, SummaryFailure> {
        let batch = nextBatch(pending)
        guard !batch.isEmpty else { return .success(state) }
        let lines = batch.map(\.summaryLine)
        let output: String
        switch await ask(system: LiveDigestPrompt.updateSystem, user: LiveDigestPrompt.updateUser(previous: state.digest?.text, lines: lines)) {
        case let .success(text): output = text
        case let .failure(why): return .failure(why)
        }
        guard let extracted = LiveDigestGuard.extract(ToolLoopAgent.withoutThinking(output)) else { return .failure(.unreadable) }
        let text = ([extracted.topic] + extracted.points).joined(separator: "\n")
        let source = ([state.digest?.text ?? ""] + lines.map(\.formatted)).joined(separator: "\n")
        if let why = LiveDigestGuard.check(text: text, source: source) { return .failure(why) }
        var next = state
        let added = extracted.points.filter { !(state.digest?.points.contains($0) ?? false) }
        next.digest = LiveDigest(topic: extracted.topic, points: extracted.points, updatedAt: now)
        // 要点が増えなかった（上限に達している・言い換えだけ）ときは、目印に、何も出ない：新しい発話が、いま言ったことを、別に、1 文にする（失敗しても、更新は、成功のまま）
        let recent = added.isEmpty ? await recentSentence(lines) : nil
        next.marks.append(LiveMark(at: batch.last?.date ?? now, updatedAt: now, topic: extracted.topic, recent: recent, newPoints: added))   // 更新のたびに、会話のリストへ入れる目印
        next.consumed.formUnion(batch.map(\.id))
        return .success(next)
    }

    /// 新しい発話が、いま言ったことの 1 文（話にない数字が出た・読めない・失敗なら nil）。
    private func recentSentence(_ lines: [SummaryLine]) async -> String? {
        guard case let .success(output) = await ask(system: LiveDigestPrompt.recentSystem, user: LiveDigestPrompt.recentUser(lines: lines)),
              let sentence = LiveDigestGuard.extractRecent(ToolLoopAgent.withoutThinking(output)),
              LiveDigestGuard.check(text: sentence, source: lines.map(\.formatted).joined(separator: "\n")) == nil else { return nil }
        return sentence
    }

    /// 次の更新で渡す発話（`pending` の先頭から、`budget` 文字まで。1 つが長ければ、その 1 つ）。
    public func nextBatch(_ pending: [LiveLine]) -> [LiveLine] {
        guard !pending.isEmpty else { return [] }
        let chunk = SummaryChunker.chunks(pending.map(\.summaryLine), budget: budget).first ?? []
        return Array(pending.prefix(max(chunk.count, 1)))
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
