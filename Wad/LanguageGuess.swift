// LanguageGuess.swift
// Sprachoffen (SPEC 1.5): Welche Sprache hat dieses Stück? Whisper schätzt für jede seiner rund hundert Sprachen,
// wie wahrscheinlich sie ist. Bei ganzen Sätzen liegt es fast immer richtig. Bei kurzen Stücken wie „Ja, prima.“
// rät es aber gern etwas Exotisches (dort: Indonesisch) und schreibt dann in dieser Sprache weiter. Deshalb:
//
// 1. Sprachen, die Wad anbietet oder die auf dem Mac eingestellt sind, zählen voll, alle anderen nur ein Fünftel.
//    Eine klar gesprochene andere Sprache gewinnt trotzdem, ein knapper Zufallstreffer nicht mehr.
// 2. Die zuletzt erkannte Sprache bleibt, bis ein Stück eindeutig anders klingt. Bei kurzen Stücken muss es dafür
//    sehr eindeutig sein. So wechselt Wad mitten im Diktat die Sprache, wenn man es tut, aber nicht bei jedem „Ok“.
//
// Gemessen an 73 Sprachproben in 12 Sprachen (siehe Commit): kurze Antworten wie „Ja, prima.“ oder „对“
// landen nicht mehr in Indonesisch oder Vietnamesisch, lange Sätze bleiben so sicher wie vorher.
// Reine Rechenlogik, deshalb vollständig getestet.

import Foundation

struct LanguageGuess {
    /// So viel zählt eine Sprache, die weder Wad anbietet noch der Mac eingestellt hat.
    static let unfamiliarWeight: Float = 0.2
    /// So sicher muss ein Stück sein, damit Wad von der bisherigen Sprache wechselt.
    static let switchConfidence: Float = 0.75
    /// Unter einer Sekunde Sprache wechselt Wad nur, wenn es sich so sicher ist.
    static let shortSwitchConfidence: Float = 0.95
    static let shortSpeech = Int(1.0 * AudioBuffer.sampleRate)

    /// Sprachen, die voll zählen, als Kürzel wie „de“.
    let familiar: Set<String>

    /// Die Sprachen, die Wad anbietet, und die des Mac.
    static var standard: LanguageGuess {
        LanguageGuess(familiar: Set(MenuLanguage.inputLanguages + LanguageGuess.macLanguages()))
    }

    /// Die eingestellten Sprachen des Mac als Kürzel, die bevorzugte zuerst.
    static func macLanguages(_ preferred: [String] = Locale.preferredLanguages) -> [String] {
        preferred.compactMap { Locale(identifier: $0).language.languageCode?.identifier }
    }

    /// Womit Wad anfängt, bevor es etwas gehört hat: die erste Sprache des Mac, die Wad anbietet.
    static func startLanguage(_ preferred: [String] = Locale.preferredLanguages) -> String? {
        macLanguages(preferred).first { MenuLanguage.inputLanguages.contains($0) }
    }

    /// Die Sprache für ein Stück.
    /// - Parameters:
    ///   - probabilities: Whispers Schätzung je Sprachkürzel. Leer, wenn es keine gibt.
    ///   - speech: wie viel gesprochen wurde, in Samples.
    ///   - current: die bisher erkannte Sprache, `nil` am Anfang.
    /// - Returns: `nil`, wenn es gar keinen Anhaltspunkt gibt. Dann entscheidet Whisper selbst.
    func choose(probabilities: [String: Float], speech: Int, current: String?) -> String? {
        let weighted = probabilities.mapValues { max(0, $0) }
            .map { (code: $0.key, weight: familiar.contains($0.key) ? $0.value : $0.value * Self.unfamiliarWeight) }
        let total = weighted.reduce(0) { $0 + $1.weight }
        guard total > 0, let top = weighted.max(by: { $0.weight != $1.weight ? $0.weight < $1.weight : $0.code > $1.code }) else {
            return current
        }
        guard let current, current != top.code else { return top.code }
        let confidence = top.weight / total
        let needed = speech < Self.shortSpeech ? Self.shortSwitchConfidence : Self.switchConfidence
        return confidence >= needed ? top.code : current
    }
}

/// Die zuletzt erkannte Sprache, über Diktate hinweg, nur im Arbeitsspeicher. Ein neues Diktat fängt mit ihr an,
/// damit ein kurzes „Ja, prima.“ nach einem niederländischen Diktat auch niederländisch bleibt.
/// Gelesen und geschrieben wird von Wads Hintergrund-Warteschlange, gesetzt beim Start vom Hauptthread.
final class LanguageMemory {
    private let lock = NSLock()
    private var stored: String?

    init(_ language: String? = LanguageGuess.startLanguage()) {
        stored = language
    }

    var last: String? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); defer { lock.unlock() }; stored = newValue }
    }
}
