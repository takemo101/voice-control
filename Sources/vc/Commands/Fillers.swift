import Foundation
import VCCore
import VCSpeech

/// つなぎ言葉の辞書に、語を足す：`filler-add` スキル（声で「『あのさ』をつなぎ言葉に追加して」）が、呼ぶ。**足すだけ**（外す・オン／オフは、設定ウィンドウ > 音声入力（マイク））。
/// 語の検査（短すぎ・長すぎ・助詞で終わる・多すぎ）は、`FillerWords.adding` が、1 回だけ行う（言語モデルが取り出した語は、信頼しない）。
struct FillersCommand: Command {
    static let info = CommandInfo(
        name: "fillers", group: .skills, summary: tr("つなぎ言葉の辞書に、語を足す（`filler-add` スキルが使う）"),
        usage: [tr("vc fillers add <語>…")],
        details: [
            tr("音声入力（マイク）で、入力する文字から消す、つなぎ言葉（えーと・um など）の辞書に、語を足す。すでにあれば、何もしない。辞書は、次の入力から有効。"),
            tr("語の検査：2〜20 文字・文字（かな・漢字・英数字）を含む・最後が助詞（を・は・も・が・に）でない・辞書は 200 語まで。通らない語は、理由を出して、辞書に入れない。"),
            tr("外す・既定に戻す・オン／オフは、設定ウィンドウ > 音声入力（マイク）で行う。設定は ~/.voice-control/settings.json の `fillers`（辞書）と `removeFillers`（オン／オフ）。"),
        ],
        options: [],
        examples: ["vc fillers add あのさ", "vc fillers add \"you know\""])   // l10n-skip: 入力例のコマンド

    func run(_ arguments: Arguments, _ context: CommandContext) async throws {
        guard arguments.positionals.first == "add" else { usageError("fillers", tr("使えるのは `vc fillers add <語>` だけです（外す・オン／オフは、設定ウィンドウ > 音声入力（マイク））")) }
        let words = Array(arguments.positionals.dropFirst())
        guard !words.isEmpty else { usageError("fillers", tr("語を渡してください（例: vc fillers add あのさ）")) }
        var settings = context.currentSettings()
        let enabled = FillerWords.isEnabled(setting: settings.removeFillers)
        var current = FillerWords.list(setting: settings.fillers)
        var added: [String] = [], existing: [String] = []
        for word in words {
            switch FillerWords.adding(word, to: current) {
            case let .success(result):
                current = result.list
                let shown = word.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                if result.added { added.append(shown) } else { existing.append(shown) }
            case let .failure(error): fail(tr("「\(word.prefix(30))」を足せません：\(error)"))
            }
        }
        if !added.isEmpty {
            settings.fillers = current
            do { try settings.save() } catch { fail(tr("設定を保存できません: \(error)")) }
        }
        var line = Style.green("✓")
        line += added.isEmpty ? " " + tr("辞書に、すでにあります：\(existing.joined(separator: "・"))") : " " + tr("辞書に追加しました：\(added.joined(separator: "・"))") + (existing.isEmpty ? "" : "（" + tr("すでにあった：\(existing.joined(separator: "・"))") + "）")
        print(line + Style.dim("（" + tr("辞書 \(current.count) 語。つなぎ言葉の除去は、いま \(enabled ? "on" : "off")") + "）"))
        if !enabled { notice(tr("音声入力で消すには、設定ウィンドウ > 音声入力（マイク）で「つなぎ言葉を消す」をオンにしてください")) }
    }
}
