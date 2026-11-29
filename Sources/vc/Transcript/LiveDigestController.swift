import Foundation
import VCCore
import VCSkill

/// いまの話（SPEC F83）の、動かし役：発話がたまったら（`LiveSchedule`）、**1 つずつ**（同時に走らせない）、`LiveDigester` で、途中結果（いまの話題・ここまでの要点）を、作り直す。
/// 失敗しても、**前の要約は、そのまま**（`status` に、小さく出す）：文字起こしは、止まらない。状態（`LiveDigestState`）の規則は、`VCSkill` にある（ここは、時機と、画面への知らせだけ）。
@MainActor final class LiveDigestController: ObservableObject {
    enum Status: Equatable {
        case idle
        case updating
        case failed(String)
    }

    @Published private(set) var state = LiveDigestState()
    @Published private(set) var status = Status.idle
    /// 直前の更新で、**新しく増えた要点**（帯で、数秒だけ、目立たせる）。
    @Published private(set) var freshPoints: Set<String> = []
    /// 動かしているか（設定 `liveSummary`）。オフの間は、何もしない（前の状態は、残す）。
    @Published private(set) var enabled = false

    private var engine: Engine = .apple
    /// 確定した発話を、渡してもらう口（`TranscriptSession` が、記録から作る）。
    private var lines: () -> [LiveLine] = { [] }
    private var running: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    /// 前回の更新（なければ、動かし始めた時刻）・前回の失敗。
    private var lastRun = Date()
    private var lastFailure: Date?
    private var fresh: Task<Void, Never>?
    /// 続けて失敗した回数（同じ発話で、何度も失敗するとき、その発話を、飛ばす）。
    private var failureStreak = 0
    /// 同じ発話で、これだけ続けて失敗したら、その発話を飛ばす（モデルが、特定の内容を、断り続けても、いまの話が、止まらない）。
    private static let skipAfterFailures = 3

    /// 動かし始める（会議を始めたとき・パネルで、オンにしたとき）。`enabled` が false なら、止める。
    func configure(enabled: Bool, engine: Engine, lines: @escaping () -> [LiveLine]) {
        self.engine = engine
        self.lines = lines
        guard enabled != self.enabled else { return }
        self.enabled = enabled
        if enabled {
            lastRun = Date()
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))   // try?: 取りやめられたら、ループを抜ける（`isCancelled`）
                    self?.poll()
                }
            }
        } else {
            ticker?.cancel(); ticker = nil
        }
    }

    /// 時機なら、更新を始める（発話が確定するたび・5 秒おきに、呼ばれる）。
    func poll(now: Date = Date()) {
        guard enabled, running == nil else { return }
        let pending = state.pending(lines())
        guard LiveSchedule.shouldRun(pending: pending.count, hasDigest: state.digest != nil, sinceLastRun: now.timeIntervalSince(lastRun), sinceFailure: lastFailure.map { now.timeIntervalSince($0) }, running: false) else { return }
        run(until: .caughtUp)
    }

    /// 止めたとき：残りの発話を、取り込んで、話題の流れを、完成させる（会議の Markdown に、入る）。
    func flush() async {
        await running?.value
        guard enabled, !state.pending(lines()).isEmpty else { return }
        run(until: .empty)
        await running?.value
    }

    /// 止めたとき：5 秒おきの確認を、やめる（動いている更新は、終わらせる）。
    func stopTicker() { ticker?.cancel(); ticker = nil }

    /// 新しい会議：途中結果を、消す。
    func reset() {
        running?.cancel(); running = nil
        stopTicker()
        enabled = false
        state = LiveDigestState()
        status = .idle
        lastFailure = nil
        freshPoints = []
    }

    /// 会話のリストの途中の目印を、1 つ消す（発話・途中結果は、そのまま）。
    func removeMark(id: UUID) { state.marks.removeAll { $0.id == id } }

    /// 見た目の確認用：作り物の状態を、差し込む。
    func seed(_ state: LiveDigestState, status: Status = .idle, fresh: Set<String> = []) { self.state = state; self.status = status; freshPoints = fresh }

    /// 前回になかった要点を、数秒だけ、「新しい」とする（読んでいる最中に、何が変わったかが、分かる）。最初の更新は、すべてが新しいので、印をつけない。
    private func markFresh(old: LiveDigest?, new: LiveDigest?) {
        fresh?.cancel()
        guard let old, let new else { freshPoints = []; return }
        freshPoints = Set(new.points).subtracting(old.points)
        guard !freshPoints.isEmpty else { return }
        fresh = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))   // try?: 取りやめられたら、そのまま抜ける
            if !Task.isCancelled { self?.freshPoints = [] }
        }
    }

    private enum Goal { case caughtUp, empty }

    /// 渡す発話が、なくなる（`caughtUp`：残りが、更新の時機に満たなくなる・`empty`：全部）まで、1 回ずつ、更新する。
    private func run(until goal: Goal) {
        let digester = LiveDigester(engine: engine)
        status = .updating
        running = Task { [weak self] in
            guard let self else { return }
            defer { running = nil }
            while !Task.isCancelled {
                let pending = state.pending(lines())
                guard !pending.isEmpty, goal == .empty || pending.count >= LiveSchedule.minimumLines || state.digest == nil else { break }
                switch await digester.advance(state, pending: pending, now: Date()) {
                case let .success(next):
                    guard !Task.isCancelled else { return }
                    markFresh(old: state.digest, new: next.digest)
                    state = next
                    lastRun = Date(); lastFailure = nil; failureStreak = 0
                case let .failure(why):
                    guard !Task.isCancelled else { return }
                    status = .failed("\(why)")
                    lastFailure = Date()
                    failureStreak += 1
                    if failureStreak >= Self.skipAfterFailures {   // 同じ発話で、続けて失敗：飛ばして、次へ進む
                        state.consumed.formUnion(digester.nextBatch(pending).map(\.id))
                        failureStreak = 0
                    }
                    return
                }
            }
            if !Task.isCancelled { status = .idle }
        }
    }
}
