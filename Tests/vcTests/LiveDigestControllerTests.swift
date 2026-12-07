import Foundation
import Testing
@testable import vc
import VCSkill

/// いまの話の、動かし役（F83）：時機・同時に 1 つ・作り直し／オフ後の古い更新・更新中に消した目印・同じ発話での失敗（台本の偽のモデルで）。
@MainActor @Suite struct LiveDigestControllerTests {
    /// 言語モデルの答えを、**テストが、出す**（呼び出しは、`release` まで、待つ）。
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private(set) var calls = 0
        var failures = 0

        func complete() async throws -> String {
            lock.lock(); calls += 1; let fail = failures > 0; if fail { failures -= 1 }; lock.unlock()
            if fail { throw URLError(.cannotConnectToHost) }
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in lock.lock(); waiting.append(c); lock.unlock() }
            return "<topic>新しい話題</topic><points>- 新しい要点</points>"
        }
        var waitingCount: Int { lock.lock(); defer { lock.unlock() }; return waiting.count }
        func releaseFirst() { lock.lock(); let c = waiting.isEmpty ? nil : waiting.removeFirst(); lock.unlock(); c?.resume() }
    }

    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private func lines(_ count: Int, from: Int = 0) -> [LiveLine] {
        (0..<count).map { LiveLine(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", from + $0))!, date: base.addingTimeInterval(Double(from + $0)), speaker: "相手", text: "発話 \(from + $0)") }
    }
    private func controller(_ gate: Gate, lines provider: @escaping () -> [LiveLine]) -> LiveDigestController {
        let controller = LiveDigestController()
        controller.makeDigester = { _, _ in LiveDigester(timeout: 5, budget: 2800) { _, _ in try await gate.complete() } }
        controller.configure(enabled: true, engine: .apple, lines: provider)
        return controller
    }
    private func until(_ what: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<300 { if what() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
        return what()
    }
    private func digest() -> LiveDigest { LiveDigest(topic: "前の話題", points: ["前の要点"], updatedAt: Date()) }

    /// 実際の不具合：60 秒たっても、残りが 5 件に満たないと、更新が、始まらなかった（時機の判定を通っても、実行の側が、もう一度、件数を見ていた）。
    @Test func aMinuteWithFewNewLinesStillRunsTheUpdateButASecondDoesNot() async {
        let gate = Gate()
        let current = lines(2)
        let live = controller(gate) { current }
        live.seed(LiveDigestState(digest: digest()))
        live.poll(now: Date().addingTimeInterval(10))
        #expect(gate.calls == 0)                                              // 10 秒・2 件：まだ
        live.poll(now: Date().addingTimeInterval(61))
        #expect(await until { gate.waitingCount == 1 })                       // 60 秒たった：1 回、動く
        gate.releaseFirst()
        #expect(await until { live.state.digest?.topic == "新しい話題" && live.status == .idle })
        #expect(gate.calls == 1)                                              // 残りが 5 件に満たないので、続けては、動かない
    }

    /// 更新を待っている間に、利用者が消した目印は、結果が届いても、戻らない。
    @Test func aMarkDeletedWhileTheUpdateWasRunningStaysDeleted() async {
        let gate = Gate()
        let current = lines(5)
        let live = controller(gate) { current }
        let old = LiveMark(at: base, afterEntry: nil, updatedAt: base, topic: "前の目印", newPoints: [])
        live.seed(LiveDigestState(digest: digest(), marks: [old]))
        live.poll()
        #expect(await until { gate.waitingCount == 1 })
        live.removeMark(id: old.id)                                            // 待っている間に、消す
        gate.releaseFirst()
        #expect(await until { live.status == .idle && live.state.digest?.topic == "新しい話題" })
        #expect(live.state.marks.count == 1 && live.state.marks[0].id != old.id && live.state.marks[0].topic == "新しい話題")
    }

    /// 新しい会議（作り直し）のあとに、古い更新が終わっても、新しい更新の持ち主の印を消さない：新しい更新が、動いている間は、3 つ目が、始まらず、古い結果は、取り込まれない。
    @Test func anOldUpdateFinishingAfterAResetNeitherAppliesNorFreesTheNewUpdate() async {
        let gate = Gate()
        var current = lines(5)
        let live = controller(gate) { current }
        live.poll()
        #expect(await until { gate.waitingCount == 1 })                       // 古い更新（会議 1）
        live.reset()
        current = lines(5, from: 100)
        live.configure(enabled: true, engine: .apple, lines: { current })
        live.poll()
        #expect(await until { gate.waitingCount == 2 })                       // 新しい更新（会議 2）
        gate.releaseFirst()                                                    // 古い更新が、終わる
        try? await Task.sleep(for: .milliseconds(100))
        #expect(live.state.digest == nil && live.status == .updating)         // 古い結果は、取り込まない・新しい更新は、まだ動いている
        live.poll()
        #expect(gate.calls == 2)                                              // 3 つ目は、始まらない（同時に 1 つ）
        gate.releaseFirst()
        #expect(await until { live.state.digest != nil && live.status == .idle })
        #expect(live.state.consumed == Set(current.map(\.id)))                // 取り込んだのは、新しい会議の発話だけ
    }

    /// オフにすると、動いている更新も、やめる（結果は、取り込まない）。
    @Test func turningItOffCancelsTheRunningUpdateAndDropsItsResult() async {
        let gate = Gate()
        let current = lines(5)
        let live = controller(gate) { current }
        live.poll()
        #expect(await until { gate.waitingCount == 1 })
        live.configure(enabled: false, engine: .apple, lines: { current })
        gate.releaseFirst()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(live.state.digest == nil && live.status == .idle && !live.enabled)
    }

    /// 同じ発話で、続けて 3 回失敗すると、その発話を飛ばす。**途中で、先頭の発話が変わったら、数え直す**（別の発話の失敗を、足さない）。
    @Test func threeFailuresOnTheSameLinesSkipThemButAChangedFirstLineRestartsTheCount() async {
        let gate = Gate(); gate.failures = 3
        let current = lines(5)
        let same = controller(gate) { current }
        for step in 1...3 {
            same.poll(now: Date().addingTimeInterval(Double(step) * 100))
            #expect(await until { gate.calls == step && same.status != .updating })
        }
        #expect(same.state.consumed == Set(current.map(\.id)) && same.state.digest == nil)   // 3 回目で、飛ばした

        let other = Gate(); other.failures = 3
        var changing = lines(5)
        let moving = controller(other) { changing }
        for step in 1...3 {
            if step == 3 { changing.removeFirst(); changing += lines(1, from: 50) }        // 3 回目の前に、先頭の発話が変わる
            moving.poll(now: Date().addingTimeInterval(Double(step) * 100))
            #expect(await until { other.calls == step && moving.status != .updating })
        }
        #expect(moving.state.consumed.isEmpty)                                              // 数え直したので、まだ飛ばさない
    }
}
