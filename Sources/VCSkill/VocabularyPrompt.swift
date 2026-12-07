import Foundation

/// 語彙（SPEC F84）を、プロンプトの終わりに足す。**語彙が空なら、プロンプトは、そのまま**（これまでと同じ）。
/// 語は、利用者が書いた名前・用語（`<` `>` と制御文字は、保存のときに断る）。**入力の長さの上限**（Apple のモデルは約 4000 トークン）のため、先頭の `maxWords` 語・`maxCharacters` 文字までを渡す。
enum VocabularyPrompt {
    static let maxWords = 40
    static let maxCharacters = 600

    static func appended(to system: String, words: [String]) -> String {
        var chosen: [String] = [], size = 0
        for word in words.prefix(maxWords) {
            if size + word.count > maxCharacters { break }
            chosen.append(word); size += word.count + 3
        }
        guard !chosen.isEmpty else { return system }
        // l10n-skip：モデルに渡す指示（画面の文言ではない）
        return system + "\n\nVocabulary: the speech recognizer often writes names and English terms by sound (katakana or wrong spellings). When a word in the text sounds like one of the terms below, write that term exactly as listed (for example, if the list has Kubernetes and the text says クバネティス, write Kubernetes). Never add a term that was not said.\n" + chosen.map { "- \($0)" }.joined(separator: "\n")
    }
}
