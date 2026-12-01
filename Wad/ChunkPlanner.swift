// ChunkPlanner.swift
// Entscheidet beim Live-Chunking, wo die Aufnahme geschnitten wird (SPEC 1.4): immer mitten in
// einer Sprechpause, damit kein Wort zerteilt wird. Reine Rechenlogik, deshalb vollständig getestet.
// Erfahrungswerte aus Linus' alter Version: Schnitt an Pausen, Notschnitt bei zu langem Stück.

enum ChunkPlanner {
    /// Wie geschnitten wird. Ein Diktat will Text schnell sehen, ein Meeting will möglichst guten Text.
    struct Profile: Equatable {
        /// Frühestens nach so viel Audio wird geschnitten. Kürzere Stücke geben dem Modell zu wenig Zusammenhang.
        let minChunk: Int
        /// Spätestens hier wird geschnitten, auch ohne Pause: Whisper verarbeitet 30-Sekunden-Fenster.
        let maxChunk: Int
        /// Bis hierhin schneidet nur eine lange Pause, danach jede Pause ab `minPause`.
        let patience: Int
        /// Eine Pause, die vor `patience` schneidet: Satzende, Gedankenwechsel, Sprecherwechsel.
        let longPause: Int
        /// Unter mehreren Pausen die längste nehmen statt der letzten.
        let prefersLongestPause: Bool
        /// Wie sicher sich die Spracherkennung sein muss, dass gesprochen wird, von 0 bis 1. `nil`: der Standard
        /// von whisper.cpp (0,5).
        let speechThreshold: Float?

        /// Diktat: schneidet an der ersten passenden Pause nach zehn Sekunden, damit der Text schnell da ist.
        static let dictation = Profile(minChunk: seconds(10), maxChunk: seconds(30), patience: seconds(10),
                                       longPause: minPause, prefersLongestPause: false, speechThreshold: nil)
        /// Meeting: längere Stücke für mehr Zusammenhang. Bis 24 Sekunden nur an einer langen Pause, wo meist ein
        /// Satz oder ein Sprecher endet, danach an der längsten Pause im Stück. Leise und entfernte Stimmen
        /// zählen eher als Sprache, sonst gingen sie als „Stille“ ganz verloren.
        static let meeting = Profile(minChunk: seconds(12), maxChunk: seconds(30), patience: seconds(24),
                                     longPause: seconds(1.2), prefersLongestPause: true, speechThreshold: 0.35)
    }

    /// Frühestens nach so viel Audio wird geschnitten (Diktat).
    static let minChunk = Profile.dictation.minChunk
    /// Spätestens hier wird geschnitten, auch ohne Pause.
    static let maxChunk = Profile.dictation.maxChunk
    /// So lange muss eine Stille mindestens dauern, um als Satz- oder Gedankenpause zu gelten.
    static let minPause = seconds(0.6)
    /// Weniger erkannte Sprache als das gilt als Stille. Solche Stücke gehen gar nicht erst an das
    /// Modell, so entstehen keine Halluzinationen wie „Untertitel im Auftrag des ZDF“.
    static let minSpeech = seconds(0.3)

    /// Wo das nächste Stück enden soll, gemessen ab Beginn des offenen Bereichs. `nil` heißt: noch warten.
    /// - Parameters:
    ///   - speech: erkannte Sprachabschnitte im offenen Bereich, aufsteigend.
    ///   - length: Länge des offenen Bereichs in Samples.
    static func cutPoint(speech: [Range<Int>], length: Int, profile: Profile = .dictation) -> Int? {
        guard length >= profile.minChunk else { return nil }

        // Pausen zwischen zwei Abschnitten und die Stille nach dem letzten, jeweils als Bereich.
        var pauses = zip(speech, speech.dropFirst()).map { $0.upperBound..<$1.lowerBound }
        if let last = speech.last { pauses.append(last.upperBound..<length) }

        let candidates = pauses.filter { $0.count >= minPause }
            .filter { (profile.minChunk...profile.maxChunk).contains(middle($0)) }
            .filter { length >= profile.patience || $0.count >= profile.longPause }
        // Bei gleich langen Pausen gewinnt die spätere: längeres Stück, mehr Zusammenhang.
        let chosen = profile.prefersLongestPause
            ? candidates.max { ($0.count, $0.lowerBound) < ($1.count, $1.lowerBound) }
            : candidates.last
        if let chosen { return middle(chosen) }

        // Notschnitt ohne lange Pause: in der längsten Lücke, die es gibt, sonst hart bei der Obergrenze.
        guard length >= profile.maxChunk else { return nil }
        let gap = pauses.filter { $0.lowerBound >= profile.minChunk && $0.upperBound <= profile.maxChunk }
            .max { $0.count < $1.count }
        return gap.map(middle) ?? profile.maxChunk
    }

    /// Ob in einem Stück genug Sprache steckt, um es umzuwandeln.
    static func containsSpeech(_ speech: [Range<Int>]) -> Bool {
        speech.reduce(0) { $0 + $1.count } >= minSpeech
    }

    private static func middle(_ pause: Range<Int>) -> Int {
        pause.lowerBound + pause.count / 2
    }

    private static func seconds(_ value: Double) -> Int {
        Int(value * AudioBuffer.sampleRate)
    }
}
