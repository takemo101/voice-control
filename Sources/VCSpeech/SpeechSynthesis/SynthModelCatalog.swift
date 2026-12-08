import Foundation
import VCCore

/// ダウンロードして使える、読み上げのモデル 1 つ（SPEC F86。sherpa-onnx で動かす）。
public struct SynthModel: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// 選ぶときの説明（特徴・大きさ・ライセンス）。
    public let summary: String
    /// 取得の定義：**リポジトリ・版（commit）・ファイル名・バイト数・SHA-256 を固定**する。
    public let spec: ModelSpec
    /// モデルの声の数（`sid` は、0 から）。
    public let voiceCount: Int
    /// モデルの重みのライセンスの題（設定ウィンドウに出す。全文は、モデルの `LICENSE` と `THIRD_PARTY_NOTICES.md`）。
    public let licenseTitle: String

    public var directory: URL { ModelStore.defaultDirectory(for: spec) }
    public var isInstalled: Bool { ModelStore.isInstalled(spec, in: directory) }
    public func file(_ name: String) -> URL { directory.appendingPathComponent(name) }
}

/// 読み上げに使えるモデルの一覧。**ライセンスが明確で、測って役に立ったものだけ**。
/// Supertonic 3（31 言語。日本語を含む）の int8 版：sherpa-onnx 用に変換されたもの（`csukuangfj2`）。参考：openbot が、同じモデルを使っている。
/// 測定（docs/verification.md「読み上げのモデル」）：日本語の文を合成し、Apple の認識に通して、文が正しく戻ることを確かめた。
public enum SynthModelCatalog {
    public static let supertonic3 = SynthModel(
        id: "supertonic-3", name: "Supertonic 3",
        summary: "この Mac の中で、声を作ります（31 言語。日本語を含む）。約 140 MB・読み始めまで 1 秒ほど。モデルの重みは、BigScience OpenRAIL-M（用途の制限があります）。",   // l10n-skip（静的な説明。画面には、tr で包んで出す）
        spec: ModelSpec(
            name: "supertonic-3-int8",
            baseURL: URL(string: "https://huggingface.co/csukuangfj2/sherpa-onnx-supertonic-3-tts-int8-2026-05-11/resolve/cca5a0e6c96e1d2c720986bf7e75fcc81dee3ae4")!,
            files: [
                ModelFile(name: "duration_predictor.int8.onnx", bytes: 3_700_147, sha256: "c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db"),
                ModelFile(name: "text_encoder.int8.onnx", bytes: 36_416_150, sha256: "c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff"),
                ModelFile(name: "vector_estimator.int8.onnx", bytes: 78_400_833, sha256: "20cd86fa5c6effedfda0e7cffe5b0569ca401c440a0c3a1d72bf39286c0db3fd"),
                ModelFile(name: "vocoder.int8.onnx", bytes: 25_991_073, sha256: "e923d60f53f95eb1ce235f1dc33ec56d9c057823c96fa6f8acf98f32b0da6152"),
                ModelFile(name: "unicode_indexer.bin", bytes: 262_144, sha256: "8402ca48e5189a8950138580b0fff64db6f072f24ac07cd54ba8b2fbb9883b30"),
                ModelFile(name: "voice.bin", bytes: 517_168, sha256: "67d5209b0ee8ce6c74105ffbe12fe6a7628aea3b4ba2fcb308a4a67938a93ce8"),
                ModelFile(name: "tts.json", bytes: 8_253, sha256: "42078d3aef1cd43ab43021f3c54f47d2d75ceb4e75f627f118890128b06a0d09"),
                ModelFile(name: "LICENSE", bytes: 1_070, sha256: "0dfe0d0ba84416fe3879d9a34f4909d8d0137c78d1e95834177b0414ac096fa2"),
            ]),
        voiceCount: 10,
        licenseTitle: "BigScience OpenRAIL-M")

    public static let all: [SynthModel] = [supertonic3]

    public static func model(id: String) -> SynthModel? { all.first { $0.id == id } }
}

extension Settings {
    /// 設定で選んだ読み上げのモデル（なければ・知らない名前・まだ取得していないものは、nil：Mac の声）。
    public var selectedSynthModel: SynthModel? {
        guard let id = ttsModel, let model = SynthModelCatalog.model(id: id), model.isInstalled else { return nil }
        return model
    }

    /// 選んだ声の番号（0 から。範囲の外は、0）。
    public func synthVoice(in model: SynthModel) -> Int {
        guard let voice = ttsVoice, (0..<model.voiceCount).contains(voice) else { return 0 }
        return voice
    }
}
