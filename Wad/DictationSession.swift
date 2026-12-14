// DictationSession.swift
// Ein einzelnes Diktat von der Aufnahme bis zum fertigen Text. Merkt sich, bis wohin schon
// umgewandelt wurde, welche Sprache erkannt ist und welcher Text schon eingefügt wurde.
// Jedes Audiostück wird direkt nach seiner Umwandlung mit Nullen überschrieben (SPEC 2.3).
//
// Alles außer `isCancelled` wird ausschließlich auf der Hintergrund-Warteschlange benutzt.

import Foundation

final class DictationSession {
    let audio: AudioBuffer
    /// Nur Hauptthread: Wurde das Diktat abgebrochen, wird nichts mehr eingefügt.
    var isCancelled = false

    private let transcriber: Transcriber
    /// Richtige Schreibweisen aus der Vokabelliste, die das Modell vorab als Hinweis bekommt.
    private let vocabularyHint: String?
    private var offset = 0
    /// Die Sprache fürs Modell. Fest gewählt oder, sprachoffen, die zuletzt erkannte.
    private var language: String?
    /// Sprachoffen: Wad bestimmt die Sprache jedes Stücks selbst (`LanguageGuess`).
    private let detectsLanguage: Bool
    private let guess: LanguageGuess
    /// Sprachoffen: die zuletzt erkannte Sprache über Diktate hinweg. Ein Diktat fängt mit ihr an.
    private let memory: LanguageMemory?
    /// In welcher Sprache das letzte Stück geschrieben ist. Wechselt die Sprache, bekommt das Modell das vorige
    /// Stück nicht als Zusammenhang mit, sonst übersetzt es gern in dessen Sprache.
    private var textLanguage: String?
    /// Für die Spracherkennung reicht so viel Sprache. Whisper schaut ohnehin nur auf 30 Sekunden.
    static let detectionWindow = Int(30 * AudioBuffer.sampleRate)
    /// Die fertigen Stücke, jedes mit seinem Trenner davor (nichts, Leerzeichen oder Leerzeile).
    private var texts: [String] = []
    /// Absätze automatisch: an langen Pausen eine Leerzeile, dazu Anrede und Grußformel auf eigene Zeilen.
    private let autoParagraphs: Bool
    private var paragraphs = ParagraphPlanner()
    /// Ist „Satzzeichen ansagen“ an, kommt ein Punkt an Sprechpausen und am Ende nur von der Ansage, nie von Whisper.
    private let spokenPunctuation: Bool
    /// Meeting: längere Stücke, empfindlichere Spracherkennung, gründlichere Umwandlung, Aufräumen von Hängern.
    let isMeeting: Bool
    private let profile: ChunkPlanner.Profile
    /// Meeting zu zweit: wer wann spricht, nach der rechten Option-Taste. `nil` heißt ein einziger Sprecher.
    let speakers: SpeakerTrack?
    /// Der Sprecher des letzten Stücks. Wechselt er, beginnt ein neuer Absatz.
    private var lastSpeaker: String?
    /// Zu zweit schneidet Wad nie in der letzten anderthalb Sekunden. So kommt ein Tastendruck immer an,
    /// bevor der Ton dahinter umgewandelt ist, auch wenn Wad ihn erst nach 0,7 Sekunden als Sprecherwechsel gelten lässt.
    static let speakerMargin = Int(1.5 * AudioBuffer.sampleRate)
    /// Whispers Punkt am Ende des letzten Stücks, noch nicht eingefügt. Ob er bleibt, zeigt erst das nächste Stück
    /// (`PausePunctuation`). Spätestens am Ende des Diktats kommt er dazu.
    private var heldPeriod = false
    /// Stille nach der letzten Sprache im schon Umgewandelten, in Samples. Mit ihr zählt auch eine Pause,
    /// die genau auf einen Schnitt fällt oder in einem Stück ganz ohne Sprache liegt.
    private var trailingSilence = 0
    /// Ab so viel Stille kann ein Absatz kommen.
    private static let paragraphPause = Int(ParagraphPlanner.pause * AudioBuffer.sampleRate)
    /// Sprachoffen: ein Beispielsatz, der mitten im Satz ins Englische wechselt. Ohne ihn lässt Whisper einen kurzen
    /// englischen Einschub in einem niederländischen, französischen oder japanischen Satz oft einfach weg, mit ihm
    /// schreibt es ihn mit. Gemessen: Einsprachiges bleibt damit so, wie es war. Englisch selbst braucht keinen,
    /// dort bleiben Einschübe ohnehin stehen. Chinesisch und Suaheli bekommen keinen, solange er dort nicht geprüft ist.
    static let codeSwitchHints: [String: String] = [
        "de": "Ich hab mit dem Team gesprochen, and they said it's fine, also passt das.",
        "nl": "Ik heb met het team gesproken, and they said it's fine, dus dat is prima.",
        "fr": "J'ai parlé avec l'équipe, and they said it's fine, donc c'est bon.",
        "es": "Hablé con el equipo, and they said it's fine, así que todo bien.",
        "fi": "Puhuin tiimin kanssa, and they said it's fine, joten kaikki hyvin.",
        "ja": "チームと話したら、they said it's fine、だから大丈夫です。",
    ]
    /// Whisper mischt im Chinesischen Kurz- und Langzeichen. Dieser Satz in Kurzzeichen lenkt es auf Kurzzeichen.
    private static let simplifiedChineseHint = "以下是普通话的句子。"
    /// Liegt mehr als das noch offen, kommt die Umwandlung nicht hinterher: Dann wandelt Wad wieder schnell statt
    /// gründlich um, bis es aufgeholt hat. So läuft auch auf einem langsamen Mac nie Ton über.
    static let thoroughBacklog = Int(45 * AudioBuffer.sampleRate)

    /// - Parameters:
    ///   - language: fest gewählte Sprache wie „de“. `nil` heißt sprachoffen: Wad erkennt sie für jedes Stück neu.
    ///   - memory: sprachoffen die zuletzt erkannte Sprache, mit der das Diktat anfängt und die es fortschreibt.
    init(audio: AudioBuffer, transcriber: Transcriber, language: String? = nil, vocabularyHint: String? = nil,
         autoParagraphs: Bool = false, spokenPunctuation: Bool = false, isMeeting: Bool = false,
         speakers: SpeakerTrack? = nil, memory: LanguageMemory? = nil, guess: LanguageGuess = .standard) {
        self.audio = audio
        self.transcriber = transcriber
        detectsLanguage = language == nil
        self.memory = language == nil ? memory : nil
        self.guess = guess
        self.language = language ?? memory?.last
        self.vocabularyHint = vocabularyHint
        // Ein Meeting bekommt immer Absätze, sonst wird aus drei Stunden ein einziger Block. Angesagt werden
        // Satzzeichen dort nie, also setzt Wad sie selbst.
        self.autoParagraphs = autoParagraphs || isMeeting
        self.spokenPunctuation = spokenPunctuation && !isMeeting
        self.isMeeting = isMeeting
        self.speakers = isMeeting ? speakers : nil
        profile = isMeeting ? .meeting : .dictation
    }

    /// Der ganze Text des Diktats, Stücke verbunden wie beim Einfügen.
    var fullText: String { texts.reduce("", TextSpacing.join) }

    /// Der Zusammenhang fürs Modell: sprachoffen der Beispielsatz mit Sprachwechsel, Vokabeln, bei Chinesisch der
    /// Hinweis auf Kurzzeichen, das vorige Stück, dieses nur in derselben Sprache. Ein zurückgehaltener Punkt fehlt darin, so schreibt Whisper einen
    /// angefangenen Satz eher weiter.
    private func prompt(for language: String?) -> String? {
        let sameLanguage = textLanguage == nil || textLanguage == language
        let previous = sameLanguage ? texts.last?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let codeSwitch = detectsLanguage ? language.flatMap { Self.codeSwitchHints[$0] } : nil
        let parts = [codeSwitch, vocabularyHint, language == "zh" ? Self.simplifiedChineseHint : nil, previous]
            .compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Live: sucht im noch offenen Teil eine passende Pause und wandelt das Stück davor um.
    /// Rückgabe ist der einzufügende Text, sonst `nil`.
    func transcribeReadyChunk() -> String? {
        let (cut, text) = audio.withSamples(from: offset) { open -> (Int?, String?) in
            // Zu zweit: Ein Sprecherwechsel schneidet immer, auch nach einem kurzen „Ja“. Sonst wie gewohnt an
            // Pausen, aber nur in dem Teil, in dem kein Tastendruck mehr nachkommen kann.
            let usable = speakers == nil ? open.count : open.count - Self.speakerMargin
            if let change = speakers?.nextChange(after: offset).map({ $0 - offset }), change <= usable {
                return (change, transcribe(open, upTo: change, speech: speechSegments(in: open)))
            }
            guard usable >= profile.minChunk else { return (nil, nil) }
            let speech = speechSegments(in: open)
            let settled = speech.filter { $0.lowerBound < usable }.map { $0.clamped(to: 0..<usable) }
            guard let cut = ChunkPlanner.cutPoint(speech: settled, length: usable, profile: profile) else {
                return (nil, nil)
            }
            return (cut, transcribe(open, upTo: cut, speech: speech))
        }
        if let cut { advance(by: cut) }
        return text
    }

    /// Nach dem Loslassen: wandelt alles um, was noch offen ist. Ein zurückgehaltener Punkt kommt jetzt dazu,
    /// direkt ans letzte Wort, aber nicht mit „Satzzeichen ansagen“: Dann setzt nur die Ansage den Schlusspunkt.
    func transcribeRemainder() -> String? {
        var text: String?
        // Zu zweit: erst jeder Redebeitrag einzeln, damit jeder seinen Sprecher behält.
        while let change = speakers?.nextChange(after: offset), change < audio.count {
            let part = audio.withSamples(from: offset) { open in
                transcribe(open, upTo: change - offset, speech: speechSegments(in: open))
            }
            if let part { text = (text ?? "") + part }
            advance(by: change - offset)
        }
        let (length, rest) = audio.withSamples(from: offset) { open -> (Int, String?) in
            (open.count, transcribe(open, upTo: open.count, speech: speechSegments(in: open)))
        }
        if let rest { text = (text ?? "") + rest }
        advance(by: length)
        guard heldPeriod, !texts.isEmpty else { return text }
        heldPeriod = false
        if spokenPunctuation { return text }
        texts[texts.count - 1] += "."
        return (text ?? "") + "."
    }

    /// Vorschau: wandelt den noch offenen Teil probeweise um, ohne ihn als fertig abzuhaken.
    /// Das Ergebnis ist nur ein vorläufiger Text fürs Vorschau-Fenster und wird nirgends gespeichert.
    func transcribeDraft() -> String? {
        audio.withSamples(from: offset) { open -> String? in
            let speech = speechSegments(in: open)
            guard ChunkPlanner.containsSpeech(speech) else { return nil }
            return (try? transcriber.transcribe(open, language: language, prompt: prompt(for: language)).text)
                .map(tidied)
        }
    }

    /// Löscht Audio und Zwischenstände. Danach existiert von diesem Diktat nur noch, was eingefügt wurde.
    func discard() {
        audio.wipe()
        texts.removeAll()
        heldPeriod = false
    }

    /// Wandelt das Stück bis `cut` um. Mit „Absätze automatisch“ einzeln je Abschnitt zwischen langen Pausen,
    /// so kann der Absatz genau dort hin, auch bei „Nach dem Diktat“, wo alles in einem Stück kommt.
    private func transcribe(_ open: UnsafeBufferPointer<Float>, upTo cut: Int, speech: [Range<Int>]) -> String? {
        let speechInChunk = speech.filter { $0.lowerBound < cut }.map { $0.clamped(to: 0..<cut) }
        guard ChunkPlanner.containsSpeech(speechInChunk), let lastSpeech = speechInChunk.last else {
            trailingSilence += cut
            return nil
        }
        defer { trailingSilence = cut - lastSpeech.upperBound }

        let groups = autoParagraphs
            ? ParagraphPlanner.groups(speech: speechInChunk, length: cut, pause: Self.paragraphPause,
                                      minSpeech: ChunkPlanner.minSpeech)
            : [(range: 0..<cut, pauseBefore: speechInChunk[0].lowerBound)]
        var piece = ""
        for (index, group) in groups.enumerated() {
            let chunk = UnsafeBufferPointer(rebasing: open[group.range])
            let thorough = isMeeting && open.count - group.range.lowerBound <= Self.thoroughBacklog
            let chunkLanguage = detectsLanguage ? detectLanguage(in: open, range: group.range, speech: speechInChunk)
                                                : language
            guard let result = try? transcriber.transcribe(chunk, language: chunkLanguage,
                                                           prompt: prompt(for: chunkLanguage), thorough: thorough),
                  !result.text.isEmpty else { continue }

            let resolved = chunkLanguage ?? result.language
            language = resolved
            memory?.last = resolved
            let text = tidied(result.text)
            guard !text.isEmpty else { continue }
            defer { textLanguage = resolved }

            // Erst entscheiden, ob der Punkt vom letzten Stück bleibt. Wenn ja, klebt er am letzten Wort und kommt
            // vor dieses Stück. Wenn nein, zählt er auch nicht als Satz für die Absätze.
            // Zu zweit: Wechselt der Sprecher, endet der Beitrag davor mit seinem Punkt, und ein neuer Absatz beginnt.
            let speaker = speakers?.label(at: offset + group.range.lowerBound)
            let speakerChanged = speaker != nil && !texts.isEmpty && speaker != lastSpeaker
            lastSpeaker = speaker
            var period = ""
            if heldPeriod, let previous = texts.last {
                heldPeriod = false
                if speakerChanged || PausePunctuation.keepsHeldPeriod(after: previous, before: text,
                                                                       spokenPunctuation: spokenPunctuation) {
                    texts[texts.count - 1] += "."
                    period = "."
                } else if autoParagraphs {
                    paragraphs.retractSentence()
                }
            }
            if speakerChanged { paragraphs.startParagraph() }
            var laidOut: String
            if autoParagraphs {
                let pause = index == 0 ? trailingSilence + group.pauseBefore : group.pauseBefore
                laidOut = paragraphs.layout(text, after: texts.last, pause: Double(pause) / AudioBuffer.sampleRate)
            } else {
                laidOut = TextSpacing.needsSpace(between: texts.last?.last, and: text.first) ? " " + text : text
            }
            if speakerChanged, !laidOut.hasPrefix(MeetingText.paragraphBreak) {
                laidOut = MeetingText.paragraphBreak + laidOut.drop { $0.isWhitespace }
            }
            // Meeting: Jeder Absatz beginnt mit der Zeit seit Beginn, damit man Stellen wiederfindet, zu zweit
            // auch mit dem Sprecher.
            if isMeeting {
                let speechStart = speechInChunk.first { $0.upperBound > group.range.lowerBound }
                    .map { max($0.lowerBound, group.range.lowerBound) } ?? group.range.lowerBound
                laidOut = MeetingText.stamped(laidOut, at: Double(offset + speechStart) / AudioBuffer.sampleRate,
                                              isFirst: texts.isEmpty, speaker: speaker)
            }
            // Den eigenen Schlusspunkt erst einmal zurückhalten. Erst nach dem Anordnen: Eine Grußformel mit Namen
            // hat ihren Punkt dort schon verloren und bekommt so auch keinen zurück.
            (laidOut, heldPeriod) = PausePunctuation.splittingTrailingPeriod(laidOut)
            texts.append(laidOut)
            piece += period + laidOut
        }
        return piece.isEmpty ? nil : piece
    }

    /// Whispers Text, bereinigt: ohne „…“, mit Leerzeichen zwischen Sätzen, im Meeting ohne Abspann und Hänger.
    private func tidied(_ text: String) -> String {
        let text = isMeeting ? MeetingCleanup.cleaned(text) : text
        return TextSpacing.separatingSentences(PausePunctuation.removingEllipses(text))
    }

    /// Sprachoffen: die Sprache eines Stücks. Whisper hört dafür nur das Gesprochene darin, ohne die Pausen, die
    /// seine Schätzung sonst verwässern. Die Kopie wird danach sofort mit Nullen überschrieben (SPEC 2.3).
    private func detectLanguage(in open: UnsafeBufferPointer<Float>, range: Range<Int>, speech: [Range<Int>]) -> String? {
        let parts = speech.map { $0.clamped(to: range) }.filter { !$0.isEmpty }
        let spoken = parts.reduce(0) { $0 + $1.count }
        guard spoken > 0 else { return language }
        var samples = [Float]()
        samples.reserveCapacity(min(spoken, Self.detectionWindow))
        for part in parts where samples.count < Self.detectionWindow {
            samples.append(contentsOf: open[part].prefix(Self.detectionWindow - samples.count))
        }
        defer {
            samples.withUnsafeMutableBytes { bytes in
                guard let base = bytes.baseAddress else { return }
                _ = memset_s(base, bytes.count, 0, bytes.count)
            }
        }
        let probabilities = samples.withUnsafeBufferPointer { transcriber.languageProbabilities(in: $0) }
        return guess.choose(probabilities: probabilities, speech: spoken, current: language)
    }

    private func speechSegments(in samples: UnsafeBufferPointer<Float>) -> [Range<Int>] {
        transcriber.speechSegments(in: samples, threshold: profile.speechThreshold)
    }

    /// Hakt ein Stück als fertig ab: Sein Ton wird überschrieben und freigegeben.
    private func advance(by length: Int) {
        audio.wipe(range: offset..<(offset + length))
        offset += length
        audio.release(upTo: offset)
    }
}

/// Meeting zu zweit: Solange man die rechte Option-Taste hält, spricht man selbst („User“), sonst das Gegenüber
/// („Partner“). Gemerkt werden nur die Stellen im Ton, an denen der Sprecher wechselt, nie welche Taste sonst
/// gedrückt wurde. Die Taste kommt vom Hauptthread, gelesen wird auf der Hintergrund-Warteschlange, daher die Sperre.
///
/// Tippen: Wer ⌥ für ein Zeichen wie @ braucht, drückt kurz zusammen mit einer anderen Taste. Ein Druck gilt erst
/// nach 0,7 Sekunden als Sprecherwechsel. Kürzer zählt er nur, wenn die Taste allein getippt wurde, etwa für ein „Ja“.
/// Kam eine andere Taste dazu, zählt er erst ab anderthalb Sekunden.
final class SpeakerTrack {
    static let user = "User"
    static let partner = "Partner"
    static let confirmAfter = Int(0.7 * AudioBuffer.sampleRate)
    static let typingHold = Int(1.5 * AudioBuffer.sampleRate)

    private let lock = NSLock()
    /// Stellen im Ton, gezählt ab Beginn, ab denen jemand anderes spricht. Am Anfang spricht das Gegenüber.
    private var changes: [(at: Int, isUser: Bool)] = []
    private var pressedAt: Int?
    private var isConfirmed = false

    func pressed(at position: Int) {
        lock.lock(); defer { lock.unlock() }
        guard pressedAt == nil else { return }
        pressedAt = position
        isConfirmed = false
    }

    /// Wird laufend mit dem aktuellen Ende der Aufnahme aufgerufen. Lange genug gehalten, gilt der Druck.
    func update(position: Int) {
        lock.lock(); defer { lock.unlock() }
        guard let start = pressedAt, !isConfirmed, position - start >= Self.confirmAfter else { return }
        add(at: start, isUser: true)
        isConfirmed = true
    }

    /// - Parameter isAlone: Während des Drucks kam keine andere Taste dazu.
    func released(at position: Int, isAlone: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard let start = pressedAt else { return }
        pressedAt = nil
        if !isConfirmed {
            guard isAlone || position - start >= Self.typingHold else { return }
            add(at: start, isUser: true)
        }
        add(at: position, isUser: false)
    }

    func label(at position: Int) -> String {
        lock.lock(); defer { lock.unlock() }
        let isUser = changes.last { $0.at <= position }?.isUser ?? false
        return isUser ? Self.user : Self.partner
    }

    func nextChange(after position: Int) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return changes.first { $0.at > position }?.at
    }

    private func add(at position: Int, isUser: Bool) {
        if let last = changes.last {
            guard last.isUser != isUser else { return }
            // Ein Wechsel kann nie vor dem vorigen liegen.
            if position <= last.at { changes.removeLast(); return }
        }
        guard !changes.isEmpty || isUser else { return }
        changes.append((position, isUser))
    }
}
