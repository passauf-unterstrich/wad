// LanguageGuessTests.swift
// Sprachoffen: Welche Sprache Wad für ein Stück nimmt. Die Zahlen stammen aus echten Messungen mit Wads Modell,
// etwa „Ja, prima.“ auf Niederländisch, das Whisper allein für Indonesisch hält.

import XCTest

final class LanguageGuessTests: XCTestCase {
    private let guess = LanguageGuess(familiar: ["de", "en", "fr", "es", "nl", "ja", "fi", "zh", "sw"])
    private let second = Int(AudioBuffer.sampleRate)

    // MARK: Entscheidung

    func testClearSpeechWinsRightAway() {
        XCTAssertEqual(guess.choose(probabilities: ["nl": 0.999, "en": 0.001], speech: 5 * second, current: nil), "nl")
        XCTAssertEqual(guess.choose(probabilities: ["fr": 0.999], speech: second, current: "de"), "fr")
    }

    func testShortUnclearPieceKeepsTheLastLanguage() {
        // „Ja, prima.“, 1,2 Sekunden: Indonesisch 0,6, Niederländisch nur 0,006.
        let jaPrima: [String: Float] = ["id": 0.6, "ru": 0.09, "it": 0.049, "en": 0.042, "es": 0.032, "nl": 0.006]
        XCTAssertEqual(guess.choose(probabilities: jaPrima, speech: Int(1.2 * Double(second)), current: "nl"), "nl")
        XCTAssertEqual(guess.choose(probabilities: jaPrima, speech: Int(1.2 * Double(second)), current: "de"), "de")
    }

    func testUnfamiliarLanguageNeedsMoreThanAHunch() {
        // „对“, 0,4 Sekunden: Vietnamesisch 0,78. Nach Chinesisch bleibt es Chinesisch.
        let dui: [String: Float] = ["vi": 0.78, "en": 0.027, "zh": 0.023, "ja": 0.003]
        XCTAssertEqual(guess.choose(probabilities: dui, speech: Int(0.4 * Double(second)), current: "zh"), "zh")
    }

    func testClearlySpokenUnfamiliarLanguageStillWins() {
        // Italienisch bietet Wad nicht an, klar gesprochen erkennt es Wad trotzdem.
        XCTAssertEqual(guess.choose(probabilities: ["it": 0.999, "en": 0.001], speech: 5 * second, current: "de"), "it")
    }

    func testFamiliarLanguagesOutweighUnfamiliarOnes() {
        XCTAssertEqual(guess.choose(probabilities: ["id": 0.4, "nl": 0.3], speech: 2 * second, current: nil), "nl")
    }

    func testCloseCallKeepsTheCurrentLanguage() {
        // Englisch mit deutschem Akzent: Deutsch 0,52, Englisch 0,45.
        XCTAssertEqual(guess.choose(probabilities: ["de": 0.52, "en": 0.45], speech: 6 * second, current: "en"), "en")
    }

    func testShortPieceSwitchesOnlyWhenVerySure() {
        XCTAssertEqual(guess.choose(probabilities: ["fi": 0.85, "en": 0.15], speech: second / 2, current: "de"), "de")
        XCTAssertEqual(guess.choose(probabilities: ["fi": 0.97, "en": 0.03], speech: second / 2, current: "de"), "fi")
        XCTAssertEqual(guess.choose(probabilities: ["fi": 0.85, "en": 0.15], speech: 2 * second, current: "de"), "fi")
    }

    func testWithoutAnEstimateWhisperOrTheLastLanguageDecides() {
        XCTAssertNil(guess.choose(probabilities: [:], speech: second, current: nil))
        XCTAssertEqual(guess.choose(probabilities: [:], speech: second, current: "ja"), "ja")
    }

    func testStartLanguageIsTheFirstMacLanguageWadOffers() {
        XCTAssertEqual(LanguageGuess.startLanguage(["nl-NL", "de-DE"]), "nl")
        XCTAssertEqual(LanguageGuess.startLanguage(["it-IT", "de-DE"]), "de")
        XCTAssertNil(LanguageGuess.startLanguage(["it-IT"]))
    }

    func testMacLanguagesCountAsFamiliar() {
        XCTAssertTrue(LanguageGuess.macLanguages(["it-IT", "pt-BR"]).contains("it"))
    }

    // MARK: Im Diktat

    private func session(_ transcriber: FakeTranscriber, memory: LanguageMemory? = nil,
                         language: String? = nil) -> DictationSession {
        DictationSession(audio: AudioBuffer(maxDuration: 60), transcriber: transcriber, language: language,
                         memory: memory, guess: guess)
    }

    /// Hängt `seconds` Sekunden „Sprache“ an, davor eine halbe Sekunde Stille, und wandelt alles Offene um.
    private func speak(_ session: DictationSession, seconds: Double) -> String? {
        let silence = [Float](repeating: 0, count: Int(0.5 * AudioBuffer.sampleRate))
        let speech = [Float](repeating: 0.5, count: Int(seconds * AudioBuffer.sampleRate))
        (silence + speech).withUnsafeBufferPointer { session.audio.append($0) }
        return session.transcribeRemainder()
    }

    func testEachPieceGetsItsOwnLanguage() {
        let transcriber = FakeTranscriber()
        transcriber.languageScores = [["de": 0.99], ["nl": 0.99]]
        let session = session(transcriber)
        _ = speak(session, seconds: 3)
        _ = speak(session, seconds: 3)
        XCTAssertEqual(transcriber.languages, ["de", "nl"])
    }

    func testDetectionHearsOnlySpeech() {
        let transcriber = FakeTranscriber()
        transcriber.languageScores = [["de": 0.99]]
        _ = speak(session(transcriber), seconds: 2)
        XCTAssertEqual(transcriber.detectionLengths, [Int(2 * AudioBuffer.sampleRate)])
        XCTAssertEqual(transcriber.detectionHeardOnlySpeech, [true])
    }

    func testShortDictationKeepsTheLanguageOfTheLastOne() {
        let memory = LanguageMemory("de")
        let first = FakeTranscriber()
        first.languageScores = [["nl": 0.999]]
        _ = speak(session(first, memory: memory), seconds: 5)
        XCTAssertEqual(memory.last, "nl")

        let second = FakeTranscriber()
        second.languageScores = [["id": 0.6, "en": 0.04, "nl": 0.006]]
        _ = speak(session(second, memory: memory), seconds: 1.2)
        XCTAssertEqual(second.languages, ["nl"])
    }

    func testLanguageSwitchDropsThePreviousTextFromThePrompt() {
        let transcriber = FakeTranscriber()
        transcriber.languageScores = [["de": 0.99], ["de": 0.99], ["en": 0.99]]
        let session = session(transcriber)
        _ = speak(session, seconds: 3)
        _ = speak(session, seconds: 3)
        _ = speak(session, seconds: 3)
        let german = DictationSession.codeSwitchHints["de"]!
        XCTAssertEqual(transcriber.prompts, [german, german + " Stück 1", nil])
    }

    func testCodeSwitchHintOnlyWhenDetecting() {
        let detecting = FakeTranscriber()
        detecting.languageScores = [["nl": 0.99]]
        _ = speak(session(detecting), seconds: 3)
        XCTAssertEqual(detecting.prompts, [DictationSession.codeSwitchHints["nl"]])

        let fixed = FakeTranscriber()
        _ = speak(session(fixed, language: "nl"), seconds: 3)
        XCTAssertEqual(fixed.prompts, [nil])

        let english = FakeTranscriber()
        english.languageScores = [["en": 0.99]]
        _ = speak(session(english), seconds: 3)
        XCTAssertEqual(english.prompts, [nil])
    }

    func testFixedLanguageNeverDetects() {
        let transcriber = FakeTranscriber()
        transcriber.languageScores = [["en": 0.99]]
        let memory = LanguageMemory("nl")
        _ = speak(session(transcriber, memory: memory, language: "de"), seconds: 3)
        XCTAssertEqual(transcriber.languages, ["de"])
        XCTAssertTrue(transcriber.detectionLengths.isEmpty)
        XCTAssertEqual(memory.last, "nl")
    }
}
