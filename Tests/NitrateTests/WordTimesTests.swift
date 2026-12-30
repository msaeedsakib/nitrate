import Testing

@testable import Nitrate

struct WordTimesTests {
    /// Sound for 3.8 seconds, silence until 4 seconds, and sound again until 5 seconds.
    private let sound = (0..<120_000).map { index -> Float in
        (91_200..<96_000).contains(index) ? 0 : index % 2 == 0 ? 0.5 : -0.5
    }

    private func corrected(_ words: [Word]) -> [Word] { WordTimes.correct(words, sound: sound, rate: 24000) }

    @Test func aWordAfterAPauseStartsWhereTheSoundBeginsAgain() {
        #expect(corrected([Word(text: "But", start: 3.64, end: 4.3)]) == [Word(text: "But", start: 4, end: 4.3)])
    }

    @Test func aShortWordBeforeThePauseKeepsItsStart() {
        let word = Word(text: "it.", start: 3.55, end: 3.8)
        #expect(corrected([word]) == [word])
    }

    @Test func aWordInRunningSpeechKeepsItsStart() {
        let word = Word(text: "vending", start: 1.2, end: 1.7)
        #expect(corrected([word]) == [word])
    }
}
