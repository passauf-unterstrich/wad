// TestDoubles.swift
// Attrappen für Mikrofon und Spracherkennung, damit die Tests ohne echte Hardware laufen.

import Foundation

final class FakeMicrophone: AudioCapture {
    struct StartFailure: Error {}

    var failsToStart = false
    /// Das Fenster nehmen, das Wad verlangt, statt höchstens einer Minute.
    var realWindow = false
    private(set) var isRunning = false
    private(set) var startCount = 0
    private(set) var buffer: AudioBuffer?
    private var onAudio: (() -> Void)?

    private(set) var lastMaxDuration: TimeInterval?

    func start(maxDuration: TimeInterval, window: TimeInterval?, onAudio: @escaping () -> Void) throws -> AudioBuffer {
        if failsToStart { throw StartFailure() }
        startCount += 1
        isRunning = true
        self.onAudio = onAudio
        lastMaxDuration = maxDuration
        // Klein halten: Tests liefern nur wenige Minuten Ton, auch im Meeting. Langzeittests nehmen das echte Fenster.
        let buffer = AudioBuffer(maxDuration: maxDuration, window: realWindow ? window : min(window ?? 60, 60))
        self.buffer = buffer
        return buffer
    }

    func stop() {
        isRunning = false
    }

    /// Simuliert Ton vom Mikrofon. Werte ungleich null zählen für die Attrappe als Sprache.
    func deliver(seconds: Double, speech: Bool) {
        let samples = [Float](repeating: speech ? 0.5 : 0, count: Int(seconds * AudioBuffer.sampleRate))
        deliver(samples)
    }

    /// Simuliert Rauschen: zufällige Werte bis `amplitude`, wie ein echtes Mikrofon im stillen Raum.
    func deliverNoise(seconds: Double, amplitude: Float) {
        var generator = SystemRandomNumberGenerator()
        deliver((0..<Int(seconds * AudioBuffer.sampleRate)).map { _ in Float.random(in: -amplitude...amplitude, using: &generator) })
    }

    private func deliver(_ samples: [Float]) {
        samples.withUnsafeBufferPointer { buffer?.append($0) }
        onAudio?()
    }
}

/// Erkennt „Sprache“ an Samples ungleich null und liefert pro Stück einen nummerierten Text.
final class FakeTranscriber: Transcriber {
    private(set) var chunkLengths: [Int] = []
    private(set) var prompts: [String?] = []
    private(set) var languages: [String?] = []
    private(set) var thoroughFlags: [Bool] = []
    private(set) var thresholds: [Float?] = []
    /// Eigene Texte für die Stücke. Ohne sie gibt es nummerierte.
    var texts: [String] = []
    var detectedLanguage = "de"
    /// Sprachoffen: Whispers Schätzung für jedes Stück der Reihe nach. Fehlt eine, gibt es keine.
    var languageScores: [[String: Float]] = []
    /// Wie viele Samples die Spracherkennung jeweils bekam, und ob sie alle ungleich null waren (nur Sprache).
    private(set) var detectionLengths: [Int] = []
    private(set) var detectionHeardOnlySpeech: [Bool] = []

    func speechSegments(in samples: UnsafeBufferPointer<Float>, threshold: Float?) -> [Range<Int>] {
        thresholds.append(threshold)
        var segments: [Range<Int>] = []
        var start: Int?
        for (i, sample) in samples.enumerated() {
            if sample != 0, start == nil { start = i }
            if sample == 0, let s = start { segments.append(s..<i); start = nil }
        }
        if let s = start { segments.append(s..<samples.count) }
        return segments
    }

    func transcribe(_ samples: UnsafeBufferPointer<Float>, language: String?, prompt: String?,
                    thorough: Bool) throws -> Transcription {
        thoroughFlags.append(thorough)
        chunkLengths.append(samples.count)
        prompts.append(prompt)
        languages.append(language)
        let index = chunkLengths.count - 1
        return Transcription(text: index < texts.count ? texts[index] : "Stück \(chunkLengths.count)", language: detectedLanguage)
    }

    func languageProbabilities(in samples: UnsafeBufferPointer<Float>) -> [String: Float] {
        detectionLengths.append(samples.count)
        detectionHeardOnlySpeech.append(!samples.contains(0))
        let index = detectionLengths.count - 1
        return index < languageScores.count ? languageScores[index] : [:]
    }
}
