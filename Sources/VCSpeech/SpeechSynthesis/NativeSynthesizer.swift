import CSherpa
import Foundation
import VCCore

/// 取り込んだ読み上げのモデルで、文字を、音声（16 ビットでなく、-1〜1 の浮動小数点）にする（SPEC F86。sherpa-onnx の C の API）。
/// **音声も文字も、この Mac の外へ出さない**（モデルは、取得のときだけ、ネットワークを使う）。
/// - **作るときに、モデルを読み込む**（約 0.6 秒。メモリは、約 330 MB：使わなくなったら、手放す）。読み込めなければ、そこで投げる。
/// - **生成の途中の音を、順に渡す**（`onSamples`）。`false` を返すと、生成を、そこで止める（取りやめ・Esc で止めるため）。
/// - 一度に 1 つだけ生成する（`lock`）。`@unchecked Sendable` の理由：C のハンドルは、`lock` の中でだけ使う。
public final class NativeSynthesizer: @unchecked Sendable {
    public enum Failure: Error, CustomStringConvertible, Equatable {
        case modelMissing(String)
        case cannotLoad
        case generationFailed

        public var description: String {
            switch self {
            case let .modelMissing(name): return tr("読み上げのモデル \(name) を取得していません（設定ウィンドウ > モデル）")
            case .cannotLoad: return tr("読み上げのモデルを、読み込めません（ファイルが壊れているかもしれません。設定ウィンドウ > モデル で、削除して、取り直してください）")
            case .generationFailed: return tr("読み上げの音声を、作れませんでした")
            }
        }
    }

    private let tts: OpaquePointer
    private let lock = NSLock()
    /// 音声のサンプリング周波数（Hz）。
    public let sampleRate: Int
    /// モデルの声の数。
    public let voiceCount: Int

    public init(model: SynthModel, threads: Int = 4) throws {
        guard model.isInstalled else { throw Failure.modelMissing(model.name) }
        // 文字列は、作るあいだだけ、C の文字列にする
        var owned: [UnsafeMutablePointer<CChar>] = []
        func c(_ text: String) -> UnsafePointer<CChar> {
            let copy = strdup(text)!
            owned.append(copy)
            return UnsafePointer(copy)
        }
        defer { owned.forEach { free($0) } }
        var config = SherpaOnnxOfflineTtsConfig()
        config.model.supertonic.duration_predictor = c(model.file("duration_predictor.int8.onnx").path)
        config.model.supertonic.text_encoder = c(model.file("text_encoder.int8.onnx").path)
        config.model.supertonic.vector_estimator = c(model.file("vector_estimator.int8.onnx").path)
        config.model.supertonic.vocoder = c(model.file("vocoder.int8.onnx").path)
        config.model.supertonic.tts_json = c(model.file("tts.json").path)
        config.model.supertonic.unicode_indexer = c(model.file("unicode_indexer.bin").path)
        config.model.supertonic.voice_style = c(model.file("voice.bin").path)
        config.model.num_threads = Int32(max(1, threads))
        config.model.provider = c("cpu")
        config.max_num_sentences = 1   // 1 文ずつ：最初の音が、早く出る
        guard let handle = SherpaOnnxCreateOfflineTts(&config) else { throw Failure.cannotLoad }
        self.tts = handle
        self.sampleRate = Int(SherpaOnnxOfflineTtsSampleRate(handle))
        self.voiceCount = max(1, Int(SherpaOnnxOfflineTtsNumSpeakers(handle)))
    }

    deinit { SherpaOnnxDestroyOfflineTts(tts) }

    private final class Sink {
        let handler: (UnsafeBufferPointer<Float>) -> Bool
        init(_ handler: @escaping (UnsafeBufferPointer<Float>) -> Bool) { self.handler = handler }
    }

    /// `text` を、`voice`（声の番号）・`language`（`ja`・`en` など）で、生成する。音は、できた順に `onSamples` へ（呼び出しの中でだけ、有効：必要なら、写す）。`false` で、止める。
    public func generate(_ text: String, voice: Int, language: String, speed: Float = 1.0, onSamples: @escaping (UnsafeBufferPointer<Float>) -> Bool) throws {
        lock.lock(); defer { lock.unlock() }
        let sink = Sink(onSamples)
        var config = SherpaOnnxGenerationConfig()
        config.silence_scale = 0.2
        config.speed = speed
        config.sid = Int32(max(0, min(voice, voiceCount - 1)))
        config.num_steps = 0
        let extra = strdup("{\"lang\":\"\(language.filter { $0.isLetter || $0 == "-" })\"}")!
        defer { free(extra) }
        config.extra = UnsafePointer(extra)
        let callback: @convention(c) (UnsafePointer<Float>?, Int32, Float, UnsafeMutableRawPointer?) -> Int32 = { samples, count, _, arg in
            guard let samples, let arg, count > 0 else { return 1 }
            let sink = Unmanaged<Sink>.fromOpaque(arg).takeUnretainedValue()
            return sink.handler(UnsafeBufferPointer(start: samples, count: Int(count))) ? 1 : 0
        }
        let result = withExtendedLifetime(sink) {
            SherpaOnnxOfflineTtsGenerateWithConfig(tts, text, &config, callback, Unmanaged.passUnretained(sink).toOpaque())
        }
        guard let result else { throw Failure.generationFailed }
        SherpaOnnxDestroyOfflineTtsGeneratedAudio(result)
    }
}
