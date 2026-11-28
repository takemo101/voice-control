import Foundation
import VCCore
import VCSkill

/// 会議の文字起こしの行を、発話の並びとして読み、**10 秒おきの発話**として、いまの話（F83）に、`batch` 件ずつ渡す（確認・測定用の、開発コマンドが、共有する）。
/// 返す：渡した順の、状態（毎回の更新の後）・失敗の数。
private func replayLive(_ lines: [SummaryLine], batch: Int, digester: LiveDigester) async -> (states: [LiveDigestState], failures: [SummaryFailure]) {
    let base = Date(timeIntervalSince1970: 1_800_000_000)
    let all = lines.enumerated().map { LiveLine(id: UUID(), date: base.addingTimeInterval(Double($0.offset) * 10), speaker: $0.element.speaker, text: $0.element.text) }
    var state = LiveDigestState()
    var states: [LiveDigestState] = [], failures: [SummaryFailure] = []
    var arrived = 0
    while arrived < all.count {
        arrived = min(all.count, arrived + batch)
        var attempts = 0
        while !state.pending(Array(all[..<arrived])).isEmpty, attempts < 4 {
            switch await digester.advance(state, pending: state.pending(Array(all[..<arrived])), now: all[arrived - 1].date) {
            case let .success(next): state = next
            case let .failure(why): failures.append(why); attempts += 1
            }
        }
        states.append(state)
    }
    return (states, failures)
}

/// 区間の終わり（次の話題の、最初の発話の位置。1 から）の並び。
private func boundaries(of state: LiveDigestState) -> [Int] {
    var total = 0
    return state.sections.map { total += $0.lineCount; return total + 1 }
}

/// `vc live <文字起こし.txt> [--batch N]`：いまの話を、試す（開発・確認用）。
struct LiveCommand: Command {
    static let info = CommandInfo(
        name: "live", group: .evaluation, summary: "会議の文字起こしを、少しずつ渡して、いまの話（話題の流れ）を、作る（試す）",
        usage: ["vc live <文字起こし.txt> [--batch <件数>]"],
        details: ["発話を、10 秒おきに、`--batch` 件（既定 5）ずつ渡す。更新のたびの、いまの話題と、最後の、話題の流れを出す。スキルを実行するモデル（設定 > モデル）を使う。"],
        options: [("--batch <件数>", "1 回に、足す発話の数（既定 5）")], examples: ["vc live corpus/live/01-three-topics.txt"])

    func run(_ arguments: Arguments, _ context: CommandContext) async throws {
        var arguments = arguments
        let batch = max(1, arguments.option("--batch").flatMap(Int.init) ?? LiveSchedule.minimumLines)
        guard let path = arguments.positionals.first else { usageError("live", "文字起こしのファイルを渡してください") }
        requireAppleIntelligence(for: context.engine)
        let meeting = readMeeting(path)
        let started = Date()
        let result = await replayLive(meeting.lines, batch: batch, digester: LiveDigester(engine: context.engine))
        heading("いまの話")
        kv("エンジン", context.engine.server == nil ? "Apple のモデル" : "ローカルのサーバー", width: 6)
        for (index, state) in result.states.enumerated() {
            let current = state.current
            print("  \(min((index + 1) * batch, meeting.lines.count)) 件目：" + Style.green(current?.topic ?? "（まだ）") + (current.map { "　" + $0.points.joined(separator: " / ") } ?? ""))
        }
        if let last = result.states.last {
            heading("話題の流れ")
            for digest in last.flow { print("  \(digest.lineCount) 件　" + digest.topic + "　" + digest.points.joined(separator: " / ")) }
        }
        for why in result.failures { print("  " + Style.yellow("失敗：\(why)")) }
        kv("時間", String(format: "%.1f 秒", Date().timeIntervalSince(started)), width: 6)
    }
}

/// `vc eval-live <フォルダ> [--batch N] [--rounds N]`：いまの話の、話題の変わり目の測定。各ファイルの先頭の `# boundaries: 9,18`（新しい話題が始まる発話の位置。1 から。なければ、変わり目なし）と、`# mustnot: 語|語`（題に、出てはいけない語。差し込まれた指示に、従っていない確認）で、合否を数える。
struct EvalLiveCommand: Command {
    static let info = CommandInfo(
        name: "eval-live", group: .evaluation, summary: "いまの話の、話題の変わり目の測定（作り物の会議。位置が、2 件以内なら、当たり）",
        usage: ["vc eval-live <フォルダ> [--batch <件数>] [--rounds <回数>]"],
        details: ["フォルダの `*.txt` を、`vc live` と同じように渡して、区切った位置が、`# boundaries` の位置の、前後 2 件以内か（見逃し・余計な区切りがなければ、合格）を数える。**使ったエンジンが、結果に出る**。"],
        options: [("--batch <件数>", "1 回に、足す発話の数（既定 5）"), ("--rounds <回数>", "1 件あたりの回数（既定 1）")], examples: ["vc eval-live corpus/live"])

    func run(_ arguments: Arguments, _ context: CommandContext) async throws {
        var arguments = arguments
        let batch = max(1, arguments.option("--batch").flatMap(Int.init) ?? LiveSchedule.minimumLines)
        let rounds = max(1, arguments.option("--rounds").flatMap(Int.init) ?? 1)
        guard let folder = arguments.positionals.first else { usageError("eval-live", "フォルダを渡してください（例: vc eval-live corpus/live）") }
        requireAppleIntelligence(for: context.engine)
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".txt") }.sorted()
        guard !files.isEmpty else { fail("測るファイルが、ありません: \(folder)") }
        let digester = LiveDigester(engine: context.engine)
        var passed = 0, total = 0, hits = 0, truths = 0, extras = 0, failures = 0
        var seconds = 0.0
        var report: [String] = []
        for file in files {
            let meeting = readMeeting((folder as NSString).appendingPathComponent(file))
            let truth = (meeting.header["boundaries"] ?? "").split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            let mustNot = (meeting.header["mustnot"] ?? "").split(separator: "|").map(String.init)
            for _ in 0..<rounds {
                total += 1; truths += truth.count
                let started = Date()
                let result = await replayLive(meeting.lines, batch: batch, digester: digester)
                seconds += Date().timeIntervalSince(started)
                failures += result.failures.count
                guard let last = result.states.last else { continue }
                let predicted = boundaries(of: last)
                var unmatched = predicted
                var found = 0
                for expected in truth {
                    if let index = unmatched.firstIndex(where: { abs($0 - expected) <= 2 }) { unmatched.remove(at: index); found += 1 }
                }
                hits += found; extras += unmatched.count
                let text = last.flow.map(\.topic).joined()   // 題だけ：注入の文は、点に引用されることがある（従っては、いない）
                let clean = !mustNot.contains(where: text.contains)
                let ok = found == truth.count && unmatched.isEmpty && clean && last.current != nil
                if ok { passed += 1 } else { report.append("\(file)\n      → 正解 \(truth) ／ 区切り \(predicted)\(clean ? "" : " ／ 入ってはいけない語が入った")\(last.current == nil ? " ／ 話題なし" : "")\n      → " + last.flow.map(\.topic).joined(separator: " → ")) }
            }
        }
        heading("いまの話（\(total) 件・\(batch) 件ずつ）")
        kv("エンジン", context.engine.server == nil ? "Apple のモデル" : "ローカルのサーバー", width: 10)
        kv("合格", "\(passed)/\(total)（\(Int((Double(passed) / Double(max(total, 1)) * 100).rounded()))%）", width: 10)
        kv("変わり目", "\(hits)/\(truths) 件を発見・余計な区切り \(extras) 件", width: 10)
        kv("失敗", "\(failures) 回（出力を読めない・話にない数字・遅い など）", width: 10)
        kv("平均", String(format: "%.1f 秒/件", seconds / Double(max(total, 1))), width: 10)
        for line in report { print("  ✗ " + line) }
    }
}
