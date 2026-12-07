import Foundation
import Testing
import VCCore
@testable import VCSpeech

/// 語彙（F84）：**1 件＝正しい綴り＋任意の聞き間違い**。読む・検査する・かける。作り物の語だけ。
@Suite struct VocabularyTests {
    private func apply(_ entries: [VocabularyEntry], _ text: String) -> String { WordReplacements.apply(Vocabulary.rules(setting: entries), to: text) }

    // MARK: 置き換え（聞き間違い → 正しい綴り）

    @Test func aMishearingIsReplacedAnywhereAndTheRestStaysAsIs() {
        let entries = [VocabularyEntry(term: "GitButler", soundsLike: ["ギットバトラー", "ゲットバトラー"])]
        #expect(apply(entries, "来週ギットバトラーで、ゲットバトラーの差分を見ます") == "来週GitButlerで、GitButlerの差分を見ます")
        #expect(apply(entries, "今日は天気がいいですね") == "今日は天気がいいですね")
        #expect(apply([VocabularyEntry(term: "mikan")], "綴りだけの語は、置き換えない") == "綴りだけの語は、置き換えない")   // 聞き間違いがなければ、置き換えはない
        #expect(apply([], "そのまま") == "そのまま")
    }

    /// 英数字の語は、単語全体（大文字小文字は、区別しない）。ほかの語の一部には、当たらない。日本語の中の英語には、当たる。
    @Test func anAsciiFormMatchesWholeWordsOnlyAndIgnoresCase() {
        let entries = [VocabularyEntry(term: "AI", soundsLike: ["ai"])]
        #expect(apply(entries, "said ai and Ai, then AIs") == "said AI and AI, then AIs")
        #expect(apply(entries, "最近のaiの話") == "最近のAIの話")
    }

    /// 長い語を先に（短い語が、長い語の一部を、先に置き換えない）。1 回の走査：置き換えた結果に、もう一度、当てない。
    @Test func theLongestFormWinsAndReplacementsDoNotChain() {
        #expect(apply([VocabularyEntry(term: "Tokyo", soundsLike: ["東京"]), VocabularyEntry(term: "Tokyo Tower", soundsLike: ["東京タワー"])], "東京タワーと東京") == "Tokyo TowerとTokyo")
        #expect(apply([VocabularyEntry(term: "乙丙", soundsLike: ["甲乙"]), VocabularyEntry(term: "丁戊", soundsLike: ["乙丙"])], "甲乙と乙丙") == "乙丙と丁戊")
    }

    // MARK: 検査（保存のとき）と読み（使うとき）

    @Test func savingStopsAtTheFirstProblemWithItsReason() {
        func problem(_ rows: [VocabularyEntry]) -> WordListIssue? { Vocabulary.validate(rows).problem?.issue }
        #expect(problem([VocabularyEntry(term: "", soundsLike: ["ギット"])]) == .termMissing)               // 聞き間違いだけ
        #expect(problem([VocabularyEntry(term: "あ")]) == .tooShort)                                         // 1 文字は、ふつうの語を巻き込む
        #expect(problem([VocabularyEntry(term: "<b>タグ</b>")]) == .notAWord)
        #expect(problem([VocabularyEntry(term: "GitButler"), VocabularyEntry(term: "gitbutler")]) == .duplicateTerm)
        #expect(problem([VocabularyEntry(term: "GitButler", soundsLike: ["ギット"]), VocabularyEntry(term: "Git", soundsLike: ["ギット"])]) == .duplicateForm)   // 1 つの聞き間違いが、2 つの綴りに
        #expect(problem([VocabularyEntry(term: "GitButler", soundsLike: ["あ"])]) == .tooShort)
        #expect(problem([VocabularyEntry(term: "GitButler", soundsLike: (0..<17).map { "聞き間違い\($0)" })]) == .tooManyForms(Vocabulary.maxForms))
        // 何も書いていない行は、飛ばす・綴りと同じ聞き間違い・同じ行の重複は、黙って 1 つに
        let ok = Vocabulary.validate([VocabularyEntry(term: ""), VocabularyEntry(term: " Git  Butler ", soundsLike: ["Git Butler", "ギットバトラー", "ギットバトラー", " "])])
        #expect(ok.problem == nil && ok.entries == [VocabularyEntry(term: "Git Butler", soundsLike: ["ギットバトラー"])])
    }

    @Test func readingSkipsWhatCannotBeUsedAndKeepsTheRest() {
        let setting = [VocabularyEntry(term: "GitButler", soundsLike: ["ギットバトラー", "あ", "<x>"]), VocabularyEntry(term: "gitbutler"), VocabularyEntry(term: "<tag>"), VocabularyEntry(term: "ミカン")]
        #expect(Vocabulary.terms(setting: setting) == ["GitButler", "ミカン"])
        #expect(Vocabulary.rules(setting: setting) == [WordReplacements.Rule(from: "ギットバトラー", to: "GitButler")])
        #expect(Vocabulary.terms(setting: nil).isEmpty)
        let many = (0..<250).map { VocabularyEntry(term: "語彙\($0)") }
        #expect(Vocabulary.terms(setting: many).count == Vocabulary.maxCount)
        #expect(Vocabulary.validate(many).problem?.issue == .tooMany(Vocabulary.maxCount))
    }

    @Test func mishearingsAreTypedSeparatedByCommasOrJapaneseCommas() {
        #expect(Vocabulary.forms(from: "ギットバトラー、ゲットバトラー, git butler，  ,\n最後") == ["ギットバトラー", "ゲットバトラー", "git butler", "最後"])
    }

    @Test func aSavedVocabularyKeepsItsEntriesAndAnOldEntryWithoutMishearingsStillLoads() throws {
        var settings = Settings()
        settings.vocabulary = [VocabularyEntry(term: "GitButler", soundsLike: ["ギットバトラー"])]
        let back = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
        #expect(back.vocabulary == settings.vocabulary)
        let bare = try JSONDecoder().decode(Settings.self, from: Data(#"{"vocabulary":[{"term":"GitButler"}]}"#.utf8))
        #expect(bare.vocabulary == [VocabularyEntry(term: "GitButler")])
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
