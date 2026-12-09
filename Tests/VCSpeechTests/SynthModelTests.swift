import Foundation
import Testing
import VCCore
@testable import VCSpeech

/// 取り込んだ読み上げのモデル（F86）：**取得の定義が、固定されている**ことと、設定の読み。実際の合成は、モデルが要る（`vc tts`・検証記録）ので、ここでは、動かさない。
@Suite struct SynthModelTests {
    @Test func everyFileOfTheModelIsPinnedByVersionSizeAndChecksum() {
        let model = SynthModelCatalog.supertonic3
        let url = model.spec.baseURL.absoluteString
        #expect(url.hasPrefix("https://huggingface.co/") && url.range(of: #"/resolve/[0-9a-f]{40}$"#, options: .regularExpression) != nil)   // 動く名前（main）ではなく、commit
        #expect(!model.spec.files.isEmpty)
        for file in model.spec.files {
            #expect(file.bytes > 0)
            #expect(file.sha256.count == 64 && file.sha256.allSatisfy { $0.isHexDigit && !$0.isUppercase })
        }
        #expect(Set(model.spec.files.map(\.name)).count == model.spec.files.count)
        // 読み込みが使うファイルは、すべて、取得の対象に入っている
        for needed in ["duration_predictor.int8.onnx", "text_encoder.int8.onnx", "vector_estimator.int8.onnx", "vocoder.int8.onnx", "unicode_indexer.bin", "voice.bin", "tts.json"] {
            #expect(model.spec.files.contains { $0.name == needed })
        }
        #expect(SynthModelCatalog.model(id: model.id) == model && SynthModelCatalog.model(id: "なにか") == nil)
    }

    /// 取得していないモデルは、黙って別のものにならず、「取得していない」と投げる（呼び出し側が、Mac の声へ戻す）。
    @Test func aModelThatWasNotDownloadedIsRefusedWithAClearReason() {
        let missing = SynthModel(id: "none", name: "なし", summary: "", spec: ModelSpec(name: "synth-test-not-installed-\(UUID().uuidString)", baseURL: URL(string: "https://example.invalid/x")!, files: [ModelFile(name: "a.bin", bytes: 1, sha256: String(repeating: "0", count: 64))]), voiceCount: 3, licenseTitle: "")
        #expect(!missing.isInstalled)
        #expect(throws: NativeSynthesizer.Failure.modelMissing("なし")) { try NativeSynthesizer(model: missing) }
    }

    @Test func theSelectedVoiceStaysInsideTheModelsRange() {
        let model = SynthModelCatalog.supertonic3
        var settings = Settings()
        #expect(settings.synthVoice(in: model) == 0)
        settings.ttsVoice = 4; #expect(settings.synthVoice(in: model) == 4)
        settings.ttsVoice = model.voiceCount; #expect(settings.synthVoice(in: model) == 0)   // 範囲の外は、先頭
        settings.ttsVoice = -1; #expect(settings.synthVoice(in: model) == 0)
    }

    @Test func aSavedModelChoiceRoundTripsAndAnUnknownOneSelectsNothing() throws {
        var settings = Settings()
        settings.ttsModel = "supertonic-3"; settings.ttsVoice = 2
        let back = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
        #expect(back.ttsModel == "supertonic-3" && back.ttsVoice == 2)
        settings.ttsModel = "知らないモデル"
        #expect(settings.selectedSynthModel == nil)   // 知らない名前は、Mac の声
    }
}
