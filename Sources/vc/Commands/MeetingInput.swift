import Foundation
import VCCore
import VCSkill

// 会議の文字起こしを使う、開発用コマンド（`vc summary`・`vc eval-summary`・`vc live`・`vc eval-live`・`vc tidy`）が、共有する、入力と表示。

/// 会議の文字起こし（`相手: …` `自分: …` の行）を読む（要約の確認・測定用の、開発コマンドが、共有する）。
func readMeeting(_ path: String) -> (lines: [SummaryLine], header: [String: String]) {
    let text: String
    do { text = try String(contentsOfFile: path, encoding: .utf8) } catch { fail("読めません: \(path)（\(error)）") }
    var header: [String: String] = [:]
    var lines: [SummaryLine] = []
    for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
        let line = String(raw)
        if line.hasPrefix("#") {
            let body = line.dropFirst().trimmingCharacters(in: .whitespaces)
            if let colon = body.firstIndex(of: ":") { header[String(body[..<colon])] = body[body.index(after: colon)...].trimmingCharacters(in: .whitespaces) }
            continue
        }
        guard let colon = line.firstIndex(where: { $0 == ":" || $0 == "：" }) else { continue }
        lines.append(SummaryLine(speaker: String(line[..<colon]), text: line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)))
    }
    return (lines, header)
}

/// 測定のフォルダの `*.txt`（名前順）。**読めないフォルダ（権限・パスの誤り）と、空のフォルダを、区別する**（原因が、分かるように）。
func meetingFiles(in folder: String) -> [String] {
    let names: [String]
    do { names = try FileManager.default.contentsOfDirectory(atPath: folder) } catch { fail("フォルダを読めません: \(folder)（\(error.localizedDescription)）") }
    let files = names.filter { $0.hasSuffix(".txt") }.sorted()
    guard !files.isEmpty else { fail("測るファイルが、ありません: \(folder)") }
    return files
}

/// 結果の表示に出す、使ったエンジンの名前（どのモデルで測ったかを、残す）。
func engineLabel(_ engine: Engine) -> String { engine.server == nil ? "Apple のモデル" : "ローカルのサーバー" }
