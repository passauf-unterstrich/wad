// Transcriber.swift
// Die eine Schnittstelle zur Spracherkennung (SPEC 1.5). Der Rest von Wad kennt nur dieses
// Protokoll, so lässt sich das Modell später austauschen, ohne anderen Code anzufassen.
// Alle Aufrufe blockieren und passieren nacheinander auf Wads Hintergrund-Warteschlange.

struct Transcription {
    let text: String
    /// Sprachkürzel, z. B. „de“. Wird für die restlichen Stücke eines Diktats beibehalten.
    let language: String
}

protocol Transcriber: AnyObject {
    /// Abschnitte, in denen gesprochen wird, in Samples ab Beginn von `samples`, aufsteigend.
    /// - Parameter threshold: wie sicher die Erkennung sein muss, dass gesprochen wird. `nil`: Standard.
    func speechSegments(in samples: UnsafeBufferPointer<Float>, threshold: Float?) -> [Range<Int>]

    /// Wandelt Sprache in Text um.
    /// - Parameters:
    ///   - language: `nil` erkennt die Sprache selbst.
    ///   - prompt: vorheriger Text desselben Diktats. Gibt dem Modell Zusammenhang über die Schnittstelle hinweg.
    ///   - thorough: gründlicher und langsamer: Das Modell verfolgt mehrere Lesarten gleichzeitig (Meeting).
    func transcribe(_ samples: UnsafeBufferPointer<Float>, language: String?, prompt: String?,
                    thorough: Bool) throws -> Transcription

    /// Wie wahrscheinlich jede Sprache ist, nach Kürzel wie „de“, zusammen 1. Leer, wenn es nicht geht.
    /// Schaut höchstens auf die ersten 30 Sekunden.
    func languageProbabilities(in samples: UnsafeBufferPointer<Float>) -> [String: Float]
}

extension Transcriber {
    func speechSegments(in samples: UnsafeBufferPointer<Float>) -> [Range<Int>] {
        speechSegments(in: samples, threshold: nil)
    }

    func transcribe(_ samples: UnsafeBufferPointer<Float>, language: String?, prompt: String?) throws -> Transcription {
        try transcribe(samples, language: language, prompt: prompt, thorough: false)
    }
}
