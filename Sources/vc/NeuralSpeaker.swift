import AVFoundation
import Foundation
import VCCore
import VCSpeech

/// 取り込んだ読み上げのモデル（SPEC F86）で、文を声にして、鳴らす。`SaySpeaker` が、設定で選ばれているときだけ、使う。
/// - **文ごとに、作りながら、鳴らす**：次の文を作っている間に、前の文が鳴る（実時間の約 0.2 倍で作れるので、追いつく）。
/// - **止めたら、すぐ止まる**：鳴らしているものを止め、作っている途中のものは、次の音の知らせで、やめる（世代の番号）。
/// - **読み込んだモデルは、使わなくなって 60 秒で、手放す**（メモリ約 330 MB）。
/// - 失敗（読み込めない・作れない）は、**読めなかった文の一覧**といっしょに、知らせる：呼び出し側が、Mac の声で読み直す（黙って読まないままにしない）。
/// `@unchecked Sendable` の理由：`synthesizer` は、`queue` の中だけ。再生の部品・世代・読み途中の数は、`lock` で守る。
final class NeuralSpeaker: @unchecked Sendable {
    static let shared = NeuralSpeaker()

    /// 読む 1 つ分。`token`：読み終わりの知らせの目印（呼び出し側が決める）。
    struct Job: @unchecked Sendable {
        let token: AnyObject
        let text: String
    }

    private static let idleSeconds: TimeInterval = 60

    private let queue = DispatchQueue(label: "voice-control.neural-speech")
    private let lock = NSLock()
    private var generation = 0                       // lock
    private var engine: AVAudioEngine?               // lock
    private var player: AVAudioPlayerNode?           // lock
    private var playerRate = 0                       // lock
    private var unplayed = 0                         // lock：鳴らし終わっていない「区切り」の数
    private var synthesizer: NativeSynthesizer?      // queue だけ
    private var synthesizerID: String?               // queue だけ
    private var idleItem: DispatchWorkItem?          // queue だけ

    private var currentGeneration: Int { lock.withLock { generation } }

    /// `jobs` を、順に、作って、鳴らす。**すぐ戻る**。
    /// `onFinish(token)`：その文を、鳴らし終えた（止めたときは、呼ばれないこともある）。`onFailure(理由, 読めなかった文)`：この先は、鳴らせない（呼び出し側が、読み直す）。
    func speak(_ jobs: [Job], model: SynthModel, voice: Int, language: String,
               onFinish: @escaping @Sendable (AnyObject) -> Void,
               onFailure: @escaping @Sendable (String, [Job]) -> Void) {
        let mine = currentGeneration
        queue.async { [self] in
            idleItem?.cancel(); idleItem = nil
            var remaining = jobs
            while let job = remaining.first {
                guard currentGeneration == mine else { return }   // 止められた
                do {
                    let synth = try loaded(model)
                    try prepare(sampleRate: synth.sampleRate)
                    try synth.generate(job.text, voice: voice, language: language) { [self] samples in
                        guard currentGeneration == mine else { return false }
                        schedule(samples, sampleRate: synth.sampleRate)
                        return true
                    }
                    guard currentGeneration == mine else { return }
                    scheduleEnd(sampleRate: synth.sampleRate) { onFinish(job.token) }
                    remaining.removeFirst()
                } catch {
                    guard currentGeneration == mine else { return }
                    stopPlayback()   // 途中まで作った音を、残さない（Mac の声が、最初から読み直す）
                    unload()
                    onFailure("\(error)", remaining)
                    return
                }
            }
            scheduleIdleUnload()
        }
    }

    /// 止める：鳴らしているものを、すぐ止める。作っている途中のものは、次の音の知らせで、やめる。
    func stop() {
        lock.withLock { generation += 1 }
        stopPlayback()
    }

    // MARK: モデル

    private func loaded(_ model: SynthModel) throws -> NativeSynthesizer {
        if let synthesizer, synthesizerID == model.id { return synthesizer }
        synthesizer = nil
        let made = try NativeSynthesizer(model: model)
        synthesizer = made; synthesizerID = model.id
        return made
    }

    private func unload() { synthesizer = nil; synthesizerID = nil }

    /// 使わなくなって 60 秒で、モデルと再生の部品を手放す（新しく読み始めたら、取りやめる）。
    private func scheduleIdleUnload() {
        let item = DispatchWorkItem { [self] in
            if lock.withLock({ unplayed }) > 0 { scheduleIdleUnload(); return }   // まだ鳴っている間は、手放さない
            unload()
            teardownEngine()
        }
        idleItem = item
        queue.asyncAfter(deadline: .now() + Self.idleSeconds, execute: item)
    }

    // MARK: 再生

    private func prepare(sampleRate: Int) throws {
        try lock.withLock {
            if engine == nil || playerRate != sampleRate {
                tearDownLocked()
                let engine = AVAudioEngine(), player = AVAudioPlayerNode()
                guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 1, interleaved: false) else { throw NativeSynthesizer.Failure.generationFailed }
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: format)
                try engine.start()
                self.engine = engine; self.player = player; playerRate = sampleRate
            }
            if let engine, !engine.isRunning { try engine.start() }
            if let player, !player.isPlaying { player.play() }
        }
    }

    private func buffer(_ samples: UnsafeBufferPointer<Float>, sampleRate: Int) -> AVAudioPCMBuffer? {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0], let base = samples.baseAddress else { return nil }
        channel.update(from: base, count: samples.count)
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }

    private func schedule(_ samples: UnsafeBufferPointer<Float>, sampleRate: Int) {
        guard let buffer = buffer(samples, sampleRate: sampleRate) else { return }
        lock.withLock { player }?.scheduleBuffer(buffer, completionHandler: nil)
    }

    /// 文の終わり：無音の短い塊を置き、**前の音が、すべて鳴ったあと**に、知らせる。
    private func scheduleEnd(sampleRate: Int, then: @escaping @Sendable () -> Void) {
        var silence: [Float] = [0]
        let marker = silence.withUnsafeMutableBufferPointer { buffer(UnsafeBufferPointer($0), sampleRate: sampleRate) }
        guard let marker, let player = lock.withLock({ player }) else { then(); return }
        lock.withLock { unplayed += 1 }
        player.scheduleBuffer(marker, completionCallbackType: .dataPlayedBack) { [self] _ in
            lock.withLock { unplayed = max(0, unplayed - 1) }
            then()
        }
    }

    private func stopPlayback() {
        let current = lock.withLock { player }
        current?.stop()
        lock.withLock { unplayed = 0 }
    }

    private func teardownEngine() { lock.withLock { tearDownLocked() } }

    private func tearDownLocked() {
        player?.stop()
        engine?.stop()
        engine = nil; player = nil; playerRate = 0; unplayed = 0
    }
}
