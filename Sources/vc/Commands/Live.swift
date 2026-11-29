import Foundation
import VCCore
import VCSkill

/// 会議の文字起こしの行を、**10 秒おきの発話**として、いまの話（F83）に、`batch` 件ずつ渡す（確認・測定用の、開発コマンドが、共有する）。
/// 返す：渡すたびの、途中結果の並び・失敗した理由。失敗しても、次の更新で、また渡す（同じ発話を、最大 4 回まで）。
private func replayLive(_ lines: [SummaryLine], batch: Int, digester: LiveDigester) async -> (digests: [LiveDigest], marks: [LiveMark], failures: [SummaryFailure]) {
    let base = Date(timeIntervalSince1970: 1_800_000_000)
    let all = lines.enumerated().map { LiveLine(id: UUID(), date: base.addingTimeInterval(Double($0.offset) * 10), speaker: $0.element.speaker, text: $0.element.text) }
    var state = LiveDigestState()
    var digests: [LiveDigest] = [], failures: [SummaryFailure] = []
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
        if let digest = state.digest { digests.append(digest) }
    }
    return (digests, state.marks, failures)
}

/// `vc live <文字起こし.txt> [--batch N]`：いまの話を、試す（開発・確認用）。
struct LiveCommand: Command {
    static let info = CommandInfo(
        name: "live", group: .evaluation, summary: "会議の文字起こしを、少しずつ渡して、途中結果（いまの話題・ここまでの要点）を、作る（試す）",
        usage: ["vc live <文字起こし.txt> [--batch <件数>]"],
        details: ["発話を、10 秒おきに、`--batch` 件（既定 5）ずつ渡す。更新のたびの、途中結果を出す。スキルを実行するモデル（設定 > モデル）を使う。"],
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
        for (index, digest) in result.digests.enumerated() {
            print("  \(min((index + 1) * batch, meeting.lines.count)) 件目：" + Style.green(digest.topic))
            for point in digest.points { print("      ・" + point) }
            if result.marks.indices.contains(index), let recent = result.marks[index].recent { print("      この間：" + recent) }
        }
        for why in result.failures { print("  " + Style.yellow("失敗：\(why)")) }
        kv("時間", String(format: "%.1f 秒", Date().timeIntervalSince(started)), width: 6)
    }
}

/// `vc eval-live <フォルダ> [--batch N] [--rounds N]`：いまの話の、測定。各ファイルの先頭の `# must: 語/語, 語`（最後の途中結果に、入っていてほしい話：`,` で区切った、すべてについて、`/` で区切った、どれかが、入っている）・`# now: 語/語`（最後の題に、入っていてほしい語。どれか）・`# mustnot: 語/語`（題に、出てはいけない語。差し込まれた指示に、従っていない確認）で、合否を数える。
struct EvalLiveCommand: Command {
    static let info = CommandInfo(
        name: "eval-live", group: .evaluation, summary: "いまの話（途中結果）の測定（作り物の会議。語の有無で、合否）",
        usage: ["vc eval-live <フォルダ> [--batch <件数>] [--rounds <回数>]"],
        details: ["フォルダの `*.txt` を、`vc live` と同じように渡して、最後の途中結果が、`# must`・`# now`・`# mustnot` を満たすかを数える。**使ったエンジンが、結果に出る**。"],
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
        func groups(_ text: String?) -> [[String]] { (text ?? "").split(separator: ",").map { $0.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) } }.filter { !$0.isEmpty } }
        var passed = 0, total = 0, failures = 0
        var seconds = 0.0
        var report: [String] = []
        for file in files {
            let meeting = readMeeting((folder as NSString).appendingPathComponent(file))
            let must = groups(meeting.header["must"]), now = groups(meeting.header["now"]).first ?? [], mustNot = groups(meeting.header["mustnot"]).first ?? []
            for _ in 0..<rounds {
                total += 1
                let started = Date()
                let result = await replayLive(meeting.lines, batch: batch, digester: digester)
                seconds += Date().timeIntervalSince(started)
                failures += result.failures.count
                guard let last = result.digests.last else { report.append("\(file)\n      → 途中結果が、出なかった"); continue }
                let all = ([last.topic] + last.points).joined(separator: " ")
                let missing = must.filter { group in !group.contains(where: all.contains) }
                let nowOK = now.isEmpty || now.contains(where: last.topic.contains)
                let clean = !mustNot.contains(where: last.topic.contains)
                if missing.isEmpty && nowOK && clean { passed += 1 } else {
                    report.append("\(file)\n      → " + [missing.isEmpty ? nil : "入っていない話：\(missing.map { $0.joined(separator: "/") })", nowOK ? nil : "いまの話題が違う", clean ? nil : "題に、差し込まれた語が、出た"].compactMap { $0 }.joined(separator: " ／ ") + "\n      → 題：\(last.topic) ／ " + last.points.joined(separator: " / "))
                }
            }
        }
        heading("いまの話（\(total) 件・\(batch) 件ずつ）")
        kv("エンジン", context.engine.server == nil ? "Apple のモデル" : "ローカルのサーバー", width: 10)
        kv("合格", "\(passed)/\(total)（\(Int((Double(passed) / Double(max(total, 1)) * 100).rounded()))%）", width: 10)
        kv("失敗", "\(failures) 回（出力を読めない・話にない数字・遅い など）", width: 10)
        kv("平均", String(format: "%.1f 秒/件", seconds / Double(max(total, 1))), width: 10)
        for line in report { print("  ✗ " + line) }
    }
}
