import Foundation
import VCCore
import VCSkill

/// いまの話（SPEC F83）の、動かし役：発話がたまったら（`LiveSchedule`）、**1 つずつ**（同時に走らせない）、`LiveDigester` で、いまの話題・区間の要約を、作り直す。
/// 失敗しても、**前の要約は、そのまま**（`status` に、小さく出す）：文字起こしは、止まらない。状態（`LiveDigestState`）の規則は、`VCSkill` にある（ここは、時機と、画面への知らせだけ）。
@MainActor final class LiveDigestController: ObservableObject {
    enum Status: Equatable {
        case idle
        case updating
        case failed(String)
    }

    @Published private(set) var state = LiveDigestState()
    @Published private(set) var status = Status.idle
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
        guard LiveSchedule.shouldRun(pending: pending.count, hasDigest: state.current != nil, sinceLastRun: now.timeIntervalSince(lastRun), sinceFailure: lastFailure.map { now.timeIntervalSince($0) }, running: false) else { return }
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

    /// 新しい会議：要約も、区間も、消す。
    func reset() {
        running?.cancel(); running = nil
        stopTicker()
        enabled = false
        state = LiveDigestState()
        status = .idle
        lastFailure = nil
    }

    /// 区間のカードを、1 つ消す。
    func removeSection(id: UUID) { state.sections.removeAll { $0.id == id } }

    /// 見た目の確認用：作り物の状態を、差し込む。
    func seed(_ state: LiveDigestState, status: Status = .idle) { self.state = state; self.status = status }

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
                guard !pending.isEmpty, goal == .empty || pending.count >= LiveSchedule.minimumLines || state.current == nil else { break }
                switch await digester.advance(state, pending: pending, now: Date()) {
                case let .success(next):
                    guard !Task.isCancelled else { return }
                    state = next
                    lastRun = Date(); lastFailure = nil
                case let .failure(why):
                    guard !Task.isCancelled else { return }
                    status = .failed("\(why)")
                    lastFailure = Date()
                    return
                }
            }
            if !Task.isCancelled { status = .idle }
        }
    }
}
