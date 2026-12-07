import Foundation
import Testing
import VCCore
@testable import VCSpeech

/// 語彙・置き換え（F84）：**利用者が書いた語を、読む・検査する・かける**。作り物の語だけ。
@Suite struct VocabularyTests {
    // MARK: 置き換え

    private func apply(_ lines: [String], _ text: String) -> String { WordReplacements.apply(WordReplacements.rules(setting: lines), to: text) }

    @Test func aJapaneseFormIsReplacedAnywhereAndTheRestStaysAsIs() {
        #expect(apply(["ギットバトラー → GitButler"], "来週ギットバトラーで、ギットバトラーの差分を見ます") == "来週GitButlerで、GitButlerの差分を見ます")
        #expect(apply(["ギットバトラー => GitButler", "クロードコード -> Claude Code"], "クロードコードとギットバトラー") == "Claude CodeとGitButler")   // 「=>」「->」も読む
        #expect(apply(["ギットバトラー → GitButler"], "今日は天気がいいですね") == "今日は天気がいいですね")
        #expect(apply([], "そのまま") == "そのまま")
    }

    /// 英数字の語は、単語全体（大文字小文字は、区別しない）。ほかの語の一部には、当たらない。日本語の中の英語には、当たる。
    @Test func anAsciiFormMatchesWholeWordsOnlyAndIgnoresCase() {
        #expect(apply(["ai → AI"], "said ai and Ai, then AIs") == "said AI and AI, then AIs")
        #expect(apply(["ai → AI"], "最近のaiの話") == "最近のAIの話")
    }

    /// 長い語を先に（短い語が、長い語の一部を、先に置き換えない）。1 回の走査：置き換えた結果に、もう一度、当てない。
    @Test func theLongestFormWinsAndReplacementsDoNotChain() {
        #expect(apply(["東京 → Tokyo", "東京タワー → Tokyo Tower"], "東京タワーと東京") == "Tokyo TowerとTokyo")
        #expect(apply(["甲乙 → 乙丙", "乙丙 → 丁戊"], "甲乙と乙丙") == "乙丙と丁戊")
    }

    @Test func invalidLinesAreReportedWhenSavingAndSkippedWhenReading() {
        #expect(WordReplacements.parse("矢印がない").isFailure(.noArrow))
        #expect(WordReplacements.parse("あ → ああ").isFailure(.tooShort))            // 1 文字は、ふつうの語を巻き込む
        #expect(WordReplacements.parse("ねこです → ").isFailure(.replacementEmpty))
        #expect(WordReplacements.parse("Same → Same").isFailure(.sameWord))
        #expect(WordReplacements.parse("<b>タグ</b> → 文字").isFailure(.notAWord))
        let checked = WordReplacements.validate(lines: ["ギットバトラー → GitButler", "矢印がない", "ほか → 他"])
        #expect(checked.rules.count == 1 && checked.problem?.line == "矢印がない")   // 最初の不正な行で止まる：保存しない
        #expect(WordReplacements.rules(setting: ["ギットバトラー → GitButler", "矢印がない", "ほか → 他"]).count == 2)   // 読むときは、飛ばす
    }

    // MARK: 語彙

    @Test func vocabularyIsNormalizedDeduplicatedAndBounded() {
        #expect(Vocabulary.words(setting: ["GitButler", "gitbutler", "  Claude   Code ", "あ", "<tag>", "", "ミカン"]) == ["GitButler", "Claude Code", "ミカン"])
        #expect(Vocabulary.words(setting: nil).isEmpty)
        #expect(Vocabulary.normalize(String(repeating: "あ", count: 41)).isFailure(.tooLong(Vocabulary.maxLength)))
        let many = (0..<250).map { "語彙\($0)" }
        #expect(Vocabulary.words(setting: many).count == Vocabulary.maxCount)
        #expect(Vocabulary.validate(lines: many).problem?.issue == .tooMany(Vocabulary.maxCount))
        #expect(Vocabulary.validate(lines: ["GitButler", "あ"]).problem?.line == "あ")
    }

    // MARK: 貼り付け方

    @Test func theSavedPasteModeFallsBackToTheDefaultForUnknownValues() {
        var settings = Settings()
        #expect(settings.pasteModeValue == .paste)
        settings.pasteMode = "keep"; #expect(settings.pasteModeValue == .keep)
        settings.pasteMode = "copy"; #expect(settings.pasteModeValue == .copy)
        settings.pasteMode = "なにか"; #expect(settings.pasteModeValue == .paste)
    }
}

private extension Result where Failure == WordListIssue {
    func isFailure(_ issue: WordListIssue) -> Bool { if case let .failure(found) = self { return found == issue }; return false }
}
