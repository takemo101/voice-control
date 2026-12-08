import VCCore

/// ヘルプでの分類（`vc --help` の見出し。並びも、これ）。
enum CommandGroup: CaseIterable {
    case skills
    case evaluation

    /// 見出し（表示のたびに、表示言語で）。
    var title: String {
        switch self {
        case .skills: return tr("スキルが使うコマンド・診断")
        case .evaluation: return tr("評価・検証（開発用）")
        }
    }
}

/// コマンドの説明（`vc --help`・`vc <コマンド> --help`）。
struct CommandInfo {
    let name: String
    let group: CommandGroup
    let summary: String
    let usage: [String]
    let details: [String]
    let options: [(flag: String, text: String)]
    let examples: [String]
}

/// `vc <name>` の 1 つ。足し方は docs/development.md の「コマンドの足し方」。
protocol Command {
    /// 名前・使い方・説明。`Help` は、ここから文を作る。
    static var info: CommandInfo { get }
    init()
    /// `arguments` は、共通のオプション（`CommonOptions`）を取り除いたあとの残り。自分のオプションは、ここから取り除く（`var` に写して、`option`・`flag`）。
    /// AppKit を使うので、メインアクターで動く（従来の `main.swift` のトップレベルと同じ）。
    @MainActor func run(_ arguments: Arguments, _ context: CommandContext) async throws
}

/// コマンドの一覧。`vc --help` の表示順（グループの中の並び）は、この並び。
enum Commands {
    static let all: [any Command.Type] = [
        SkillsCommand.self, AdapterCommand.self, RunCommand.self, ShowCommand.self, FillersCommand.self, TtsCommand.self, PreviewCommand.self, FindCommand.self, PickCommand.self, DoctorCommand.self,
        ChatCommand.self, TranscribeCommand.self, HotkeyCheckCommand.self, HudPreviewCommand.self, ChatPreviewCommand.self, ChatCheckCommand.self, ChatModelsCommand.self, UpdateCommand.self, SettingsPreviewCommand.self, EvalGateCommand.self, TidyCommand.self, EvalTidyCommand.self, CaptureProbeCommand.self, TranscriptPreviewCommand.self, MenuPreviewCommand.self, LiveCommand.self, EvalLiveCommand.self, SummaryCommand.self, EvalSummaryCommand.self, EvalRouteCommand.self, EvalJudgeCommand.self, EvalPlanCommand.self,
    ]

    static func find(_ name: String) -> (any Command.Type)? { all.first { $0.info.name == name } }
}
