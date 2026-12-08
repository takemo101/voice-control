import AppKit
import AVFoundation
import Foundation
import VCCore
import VCSpeech

/// 読み上げの種類。**会話のウィンドウは、会話の答えの読み上げだけに反応する**（スキルの結果・確認の問いかけの読み上げでは、「読み上げ中」を出さない）。
enum SpeechChannel: Sendable {
    /// 確認の問いかけ・スキルの結果・声の見本。
    case notice
    /// 会話の答え。
    case conversation
}

/// 読み上げ（確認の問いかけ・結果・会話の答え）。**入っている日本語の声のうち、品質がいちばん高いもの**を使う（`SpeechVoice`。利用者が決めた声があれば、それ）。
/// `AVSpeechSynthesizer` は、メインスレッドで使う（アプリは、メインのイベントのループが回っている）。取りやめたときは、止める。
/// **読んでいる間は、いつでも止められる**：Esc（読んでいる間だけ、キーを見張る。**Esc を、横取りしない**：ほかのアプリにも届く。アクセシビリティの許可があるとき。自分のウィンドウが前なら、そこでも）・ウィンドウの「読み上げを止める」・メニュー・トリガーを押す（録音が始まるとき）。
/// 読んでいる発話は、**種類（`SpeechChannel`）つきで覚える**：種類ごとに、「読んでいるか」を知らせる（`observe`）。止めたあとに、すぐ読み始めても、止めた発話の「終わり」の知らせが、新しい発話を、巻き込まない（発話ごとに覚える）。
/// `@unchecked Sendable` の理由：`synthesizer`・`pending`・監視は、メインスレッドだけで触る。`preferred`・`speakingFlags` は、`lock` で守る。
final class SaySpeaker: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    static let shared = SaySpeaker()
    private let lock = NSLock()
    private var preferredVoice: String?
    private var synth: (model: SynthModel, voice: Int)?   // 取り込んだ読み上げのモデル（F86。選ばれていて、取得済みのときだけ）。lock で守る
    private var lastSynthFailure: String?                 // lock
    private var voiceLanguage = SpeechLanguage.ja
    private var speakingFlags: [SpeechChannel: Bool] = [:]
    private var synthesizer: AVSpeechSynthesizer?                  // メインスレッドだけ
    private var pending: [ObjectIdentifier: SpeechChannel] = [:]   // メインスレッドだけ：読む予定・読み中の発話
    private var globalMonitor: Any?                                // メインスレッドだけ
    private var localMonitor: Any?
    private struct Observer { let channel: SpeechChannel?; let handler: @MainActor (Bool) -> Void; var last: Bool }
    private var observers: [Observer] = []                         // メインスレッドだけ

    /// 使う声（識別子か名前。なければ、自動）。聞き始める前に、決める。
    func prefer(_ voice: String?) { lock.lock(); preferredVoice = voice; lock.unlock() }

    /// 設定から、読み上げの声を決める：Mac の声（`voice`）と、取り込んだモデル（`ttsModel`・`ttsVoice`。取得済みのときだけ）。聞き始める前と、設定を変えたとき（「試しに読む」の前）に呼ぶ。
    func configure(settings: Settings) {
        let chosen = settings.selectedSynthModel.map { (model: $0, voice: settings.synthVoice(in: $0)) }
        lock.lock(); preferredVoice = settings.voice; synth = chosen; lock.unlock()
    }

    /// 取り込んだモデルで読めなかった、直近の理由（読めたら、nil）。設定ウィンドウが、見せる。
    var synthFailure: String? { lock.withLock { lastSynthFailure } }

    /// 声の言語（認識する言語：設定 `sttLanguage`）。聞き始める前に、決める。
    func use(language: SpeechLanguage) { lock.lock(); voiceLanguage = language; lock.unlock() }

    /// 読む言語：固定ならそれ。**自動**は、読む文字の言語（決められなければ、Mac の言語）。
    static func language(_ setting: SpeechLanguage, reading text: String?) -> AppLanguage {
        guard setting == .auto, let text else { return setting.resolved }
        return SpeechVoice.language(of: text, fallback: setting.resolved)
    }

    /// いま使う声。
    func currentVoice(reading text: String? = nil) -> SpeechVoice.Info? {
        lock.lock(); let preferred = preferredVoice, setting = voiceLanguage; lock.unlock()
        let language = Self.language(setting, reading: text)
        return SpeechVoice.resolve(preferred: preferred, voices: SpeechVoice.installed(language: language), language: language)
    }

    /// いま、読んでいるか（どのスレッドからでも）。`channel` を渡すと、その種類だけ。
    func isSpeaking(_ channel: SpeechChannel? = nil) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let channel else { return speakingFlags.values.contains(true) }
        return speakingFlags[channel] == true
    }

    /// 読み始め・読み終わり（止めたときも）で呼ぶ（メインスレッド）。`channel` を渡すと、その種類だけ見る（なければ、すべて）。
    @MainActor func observe(_ channel: SpeechChannel? = nil, _ handler: @escaping @MainActor (Bool) -> Void) {
        observers.append(Observer(channel: channel, handler: handler, last: isSpeaking(channel)))
    }

    func say(_ text: String, channel: SpeechChannel = .notice) { say(chunks: [text], channel: channel) }

    /// 塊ごとに、続けて読む（止めたら、残りも、読まない）。**取り込んだモデルが選ばれていれば、それで**（読めなければ、Mac の声で読み直す）。
    func say(chunks: [String], channel: SpeechChannel = .notice) {
        guard !chunks.isEmpty else { return }
        let joined = chunks.joined(separator: " ")
        let language = Self.language(lock.withLock { voiceLanguage }, reading: joined)
        if let synth = lock.withLock({ self.synth }) {
            sayWithModel(chunks, channel: channel, model: synth.model, voice: synth.voice, language: language)
        } else {
            sayWithMac(chunks, channel: channel, language: language)
        }
    }

    private final class Token {}

    /// 取り込んだモデルで読む（F86）。読み途中の目印（`pending`）は、Mac の声と同じ（読んでいるか・Esc・種類ごとの知らせが、同じに動く）。
    private func sayWithModel(_ chunks: [String], channel: SpeechChannel, model: SynthModel, voice: Int, language: AppLanguage) {
        DispatchQueue.main.async { [self] in
            let jobs = chunks.map { NeuralSpeaker.Job(token: Token(), text: $0) }
            for job in jobs { pending[ObjectIdentifier(job.token)] = channel }
            updateSpeaking()
            NeuralSpeaker.shared.speak(jobs, model: model, voice: voice, language: language.rawValue,
                onFinish: { [weak self] token in DispatchQueue.main.async { self?.finished(ObjectIdentifier(token)) } },
                onFailure: { [weak self] reason, rest in DispatchQueue.main.async { self?.fallBack(rest, reason: reason, channel: channel, language: language) } })
        }
    }

    /// 取り込んだモデルで読めなかった：**まだ止められていなければ**、読めなかった文を、Mac の声で読み直す。理由は、記録して（設定ウィンドウに出る）、画面に出す。
    private func fallBack(_ rest: [NeuralSpeaker.Job], reason: String, channel: SpeechChannel, language: AppLanguage) {
        let live = rest.filter { pending.removeValue(forKey: ObjectIdentifier($0.token)) != nil }   // 止められたものは、読み直さない
        lock.withLock { lastSynthFailure = reason }
        notice(tr("取り込んだ声で読めなかったので、Mac の声で読みます：\(reason)"))
        guard !live.isEmpty else { updateSpeaking(); return }
        sayWithMac(live.map(\.text), channel: channel, language: language)
    }

    /// Mac の声で読む（`AVSpeechSynthesizer`）。
    private func sayWithMac(_ chunks: [String], channel: SpeechChannel, language: AppLanguage) {
        let voice = currentVoice(reading: chunks.joined(separator: " "))
        DispatchQueue.main.async { [self] in
            let synthesizer = self.synthesizer ?? AVSpeechSynthesizer()
            synthesizer.delegate = self
            self.synthesizer = synthesizer
            let resolved = voice.flatMap { AVSpeechSynthesisVoice(identifier: $0.identifier) } ?? AVSpeechSynthesisVoice(language: language.bcp47)
            for chunk in chunks {
                let utterance = AVSpeechUtterance(string: chunk)
                utterance.voice = resolved
                pending[ObjectIdentifier(utterance)] = channel
                synthesizer.speak(utterance)   // 続けて呼ばれたら、順に読む
            }
            updateSpeaking()
        }
    }

    func stop() {
        DispatchQueue.main.async { [self] in
            pending.removeAll()   // 先に忘れる（止めたあとの「終わり」の知らせが、あとから読み始めた発話を、巻き込まない）
            NeuralSpeaker.shared.stop()
            _ = synthesizer?.stopSpeaking(at: .immediate)
            updateSpeaking()
        }
    }

    // MARK: AVSpeechSynthesizerDelegate（メインスレッド）

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { finished(utterance) }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { finished(utterance) }

    private func finished(_ utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [self] in finished(id) }
    }

    /// 読み終わり・止めた：読み途中の目印を外す（メインスレッド）。止めたあとの知らせは、目印がないので、何もしない。
    private func finished(_ id: ObjectIdentifier) {
        guard pending.removeValue(forKey: id) != nil else { return }
        updateSpeaking()
    }

    /// 状態が変わった種類だけ、知らせる。読んでいる間だけ、Esc を見張る。
    private func updateSpeaking() {
        let channels = Set(pending.values)
        lock.lock()
        let wasAny = speakingFlags.values.contains(true)
        for channel in [SpeechChannel.notice, .conversation] { speakingFlags[channel] = channels.contains(channel) }
        lock.unlock()
        let anyNow = !channels.isEmpty
        if anyNow != wasAny { anyNow ? startWatchingEscape() : stopWatchingEscape() }
        for index in observers.indices {
            let speaking = observers[index].channel.map(channels.contains) ?? anyNow
            guard speaking != observers[index].last else { continue }
            observers[index].last = speaking
            let handler = observers[index].handler
            MainActor.assumeIsolated { handler(speaking) }
        }
    }

    private func startWatchingEscape() {
        // 他のアプリが前のとき（グローバル。Esc を、横取りしない）と、自分のウィンドウが前のとき（ローカル）。止めた Esc は、ウィンドウを閉じない（もう一度で、閉じる）
        if AXIsProcessTrusted() {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53 { self?.stop() }
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, let self, self.isSpeaking() else { return event }
            self.stop()
            return nil
        }
    }

    private func stopWatchingEscape() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil; localMonitor = nil
    }
}

/// 読み上げる（確認の問いかけ・結果）。終わるまで待たない。取りやめたときは、止める（`SaySpeaker`）。
func say(_ text: String) { SaySpeaker.shared.say(text) }
