import AVFoundation
import Foundation
import VCCore
import VCSpeech

/// `vc tts "<文>"`：取り込んだ読み上げのモデル（SPEC F86）で、文を声にする（開発用の確認）。`--out` で WAV に書く・`--play` で鳴らす（設定の声の出どころ〔`SaySpeaker`〕と同じ経路）。
struct TtsCommand: Command {
    static let info = CommandInfo(
        name: "tts", group: .evaluation, summary: "取り込んだ読み上げのモデルで、渡した文を声にする（確認用。WAV に書く・鳴らす）",
        usage: ["vc tts --download", "vc tts <文> [--voice <番号>] [--lang <ja|en>] [--out <file.wav>] [--play [--stop-after <秒>]]"],
        details: [
            "読み上げのモデル（設定ウィンドウ > モデル で取得。`~/.voice-control/models/supertonic-3-int8`）で、文を声にする。生成の速さ（実時間に対する倍率）と、声の数を出す。",
            "--play は、設定の声の出どころと同じ経路（`SaySpeaker`）で、このモデルで鳴らす（生成の速さは、出さない。読めなければ、Mac の声で読み直し、その理由を出す）。文は、画面にだけ出す（ファイル・ログに残さない）。音声は、この Mac の外へ出さない。",
        ],
        options: [("--download", "読み上げのモデルを、取得する（設定ウィンドウの「取得」と同じ。固定した版・SHA-256 を検証。取得のときだけ、通信する）"), ("--voice <番号>", "声の番号（0 から。既定 0）"), ("--lang <ja|en>", "言語（既定 ja）"), ("--out <file.wav>", "WAV に書く（16 ビット・モノラル）"), ("--play", "鳴らす"), ("--stop-after <秒>", "--play のとき、その秒数のあとに止めて、止まるまでの時間を出す（止められるかの確認）")],
        examples: ["vc tts \"確認します。ファイルを削除してよろしいですか？\" --out /tmp/tts.wav", "vc tts \"こんにちは\" --voice 3 --play"])

    func run(_ arguments: Arguments, _ context: CommandContext) async throws {
        var arguments = arguments
        let voice = arguments.option("--voice").flatMap(Int.init) ?? 0
        let language = arguments.option("--lang") ?? "ja"
        let out = arguments.option("--out")
        let play = arguments.flag("--play")
        let stopAfter = arguments.option("--stop-after").flatMap(Double.init)
        let model = SynthModelCatalog.supertonic3
        if arguments.flag("--download") {
            let lastPrinted = LastPrinted()
            do {
                try await ModelStore.download(model.spec, to: model.directory) { progress in
                    let percent = progress.total > 0 ? Int(Double(progress.received) / Double(progress.total) * 100) : 0
                    if lastPrinted.shouldPrint(file: progress.file, percent: percent) { print("  \(progress.file)　\(percent)%") }
                }
            } catch { fail("\(error)") }
            print("  " + Style.green("✓") + tr(" 取得しました：\(model.directory.path)"))
            return
        }
        guard let text = arguments.positionals.first else { usageError("tts", tr("読み上げる文を渡してください（例: vc tts \"こんにちは\"）")) }
        guard model.isInstalled else { fail("\(NativeSynthesizer.Failure.modelMissing(model.name))") }
        if play {
            // 鳴らす：設定の声の出どころ（`SaySpeaker`）と同じ経路で。読めなければ、Mac の声で読み直す（その理由を、出す）
            await MainActor.run {
                var settings = context.currentSettings()
                settings.ttsModel = model.id; settings.ttsVoice = voice
                SaySpeaker.shared.configure(settings: settings)
                SaySpeaker.shared.say(text)
            }
            try? await Task.sleep(nanoseconds: 300_000_000)   // 始まる前に抜けないよう、少し待つ
            if let stopAfter {
                try? await Task.sleep(nanoseconds: UInt64(stopAfter * 1_000_000_000))
                let stopped = Date()
                SaySpeaker.shared.stop()
                while SaySpeaker.shared.isSpeaking() { try? await Task.sleep(nanoseconds: 10_000_000) }
                print("  " + String(format: tr("止めてから、止まるまで：%.2f 秒"), Date().timeIntervalSince(stopped)))
                return
            }
            while SaySpeaker.shared.isSpeaking() { try? await Task.sleep(nanoseconds: 100_000_000) }
            if let failure = SaySpeaker.shared.synthFailure { print("  " + Style.yellow(tr("取り込んだ声で読めませんでした（Mac の声で読みました）：\(failure)"))) } else { print("  " + Style.green("✓") + tr(" 読み終えました")) }
            return
        }
        let loadStart = Date()
        let synth: NativeSynthesizer
        do { synth = try NativeSynthesizer(model: model) } catch { fail("\(error)") }
        let loaded = Date().timeIntervalSince(loadStart)
        var samples: [Float] = []
        let generateStart = Date()
        do { try synth.generate(text, voice: voice, language: language) { chunk in samples.append(contentsOf: chunk); return true } } catch { fail("\(error)") }
        let elapsed = Date().timeIntervalSince(generateStart)
        let seconds = Double(samples.count) / Double(synth.sampleRate)
        heading("読み上げ")
        kv("モデル", "\(model.name)（声 \(synth.voiceCount) 個・\(synth.sampleRate) Hz）", width: 8)
        kv("読み込み", String(format: "%.2f 秒", loaded), width: 8)
        kv("音声の長さ", String(format: "%.2f 秒", seconds), width: 8)
        kv("生成", String(format: "%.2f 秒（実時間の %.2f 倍）", elapsed, seconds > 0 ? elapsed / seconds : 0), width: 8)
        if let out { try Self.writeWAV(samples, sampleRate: synth.sampleRate, to: URL(fileURLWithPath: (out as NSString).expandingTildeInPath)); kv("書いた", out, width: 8) }
    }

    /// 16 ビット・モノラルの WAV。
    static func writeWAV(_ samples: [Float], sampleRate: Int, to url: URL) throws {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { var v = value.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        let byteCount = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + byteCount)); data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1)); append(UInt32(sampleRate)); append(UInt32(sampleRate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(byteCount))
        for sample in samples { append(Int16(max(-1, min(1, sample)) * 32767)) }
        try data.write(to: url)
    }
}

/// 進み具合の表示を、10% ごとに間引く（ファイルが変わったときは、出す）。
private final class LastPrinted: @unchecked Sendable {
    private let lock = NSLock()
    private var file = ""
    private var step = -1
    func shouldPrint(file: String, percent: Int) -> Bool {
        lock.withLock {
            let current = percent / 10
            if file != self.file || current != step { self.file = file; step = current; return true }
            return false
        }
    }
}
