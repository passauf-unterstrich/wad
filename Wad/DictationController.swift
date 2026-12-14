// DictationController.swift
// Der Zustandsautomat einer Aufnahme: bereit → nimmt auf → verarbeitet → bereit.
// Die einzige Stelle, die das Mikrofon starten darf, der Sitz aller Absicherungen gegen eine
// weiterlaufende Aufnahme (SPEC 2.2) und der Taktgeber des Live-Chunkings (SPEC 1.4).

import Foundation

/// Alles, was der Automat vom Mikrofon braucht. In Tests steht hier eine Attrappe.
protocol AudioCapture: AnyObject {
    /// Startet das Mikrofon und gibt den Puffer zurück, in den es schreibt. Er nimmt höchstens `maxDuration`
    /// an und hält höchstens `window` auf einmal im Speicher (`nil`: alles).
    /// `onAudio` meldet von einem beliebigen Thread, dass neue Samples angekommen sind.
    func start(maxDuration: TimeInterval, window: TimeInterval?, onAudio: @escaping () -> Void) throws -> AudioBuffer
    /// Schaltet das Mikrofon vollständig ab.
    func stop()
}

final class DictationController {
    enum State: Equatable {
        case idle, recording, processing
    }

    enum Mode: Equatable {
        /// Stücke werden an Sprechpausen eingefügt, während man weiterspricht.
        case live
        /// Alles wird erst nach dem Loslassen umgewandelt und als Ganzes eingefügt.
        case atEnd
    }

    /// Harte Obergrenze einer Aufnahme. Bewusst eine feste Konstante, keine Einstellung.
    static let maxDuration: TimeInterval = 10 * 60
    /// Ein Meeting hat keine feste Obergrenze: Wer eines startet, wählt jedes Mal selbst, wie lange es höchstens
    /// läuft. So nimmt Wad nie von sich aus Stunden auf, nur nach dieser ausdrücklichen Wahl.
    static let shortestMeeting: TimeInterval = 30 * 60
    /// So lange vor dem Ende eines Meetings warnt Wad: bei noch zehn Minuten und in der letzten Minute.
    static let meetingWarnings: [TimeInterval] = [10 * 60, 60]
    /// So viel Ton hält ein Meeting höchstens im Speicher. Umgewandeltes wird laufend freigegeben, also liegt
    /// normalerweise weniger als eine Minute darin. Erst wenn die Umwandlung 20 Minuten hinterherhinkt, ist es voll.
    static let meetingWindow: TimeInterval = 20 * 60
    /// Kürzere Tipper gelten als versehentlich: nichts wird umgewandelt, nichts eingefügt.
    static let minDuration: TimeInterval = 0.3
    /// Takt der Gegenprüfung, ob die Taste wirklich noch gehalten wird: fünfmal pro Sekunde.
    static let safetyCheckInterval: TimeInterval = 0.2
    /// Doppeltipp: Der zweite Druck muss so kurz nach dem Loslassen des ersten Tipps kommen.
    static let doubleTapWindow: TimeInterval = 0.4
    /// Ein Tipp beendet freies Diktieren erst, wenn es so lange läuft. Sonst stoppte ein dritter Tipp gleich wieder.
    static let minHandsFreeBeforeStop: TimeInterval = 0.5
    /// Länger gehalten ist es kein Tipp mehr, sondern ein Versehen oder ein Kürzel: Das freie Diktat läuft weiter.
    static let stopTapMax: TimeInterval = 0.6
    /// Freies Diktieren läuft, bis man es beendet. Jede Stunde fragt Wad einmal nach, ob es weitergehen soll.
    static let checkInInterval: TimeInterval = 60 * 60
    /// Letzte Absicherung, falls niemand je reagiert: Nach acht Stunden endet jedes freie Diktat. Bewusst eine feste
    /// Konstante, wie die zehn Minuten einer gehaltenen Aufnahme (SPEC 2.2).
    static let maxHandsFreeDuration: TimeInterval = 8 * 60 * 60
    /// So lange nach dem Ende eines freien Diktats startet ein Doppeltipp kein neues.
    static let doubleTapPause: TimeInterval = 1

    /// Gilt ab der nächsten Aufnahme, eine laufende behält ihren Modus.
    var mode = Mode.live
    /// Sprache fürs Modell, z. B. „de“. `nil` heißt sprachoffen: Wad erkennt sie für jedes Stück selbst (SPEC 1.5).
    /// Gilt wie `mode` ab der nächsten Aufnahme.
    var language: String?
    /// Sprachoffen: die zuletzt erkannte Sprache, damit auch ein kurzes Diktat in der richtigen landet.
    let languageMemory = LanguageMemory()
    /// Absätze automatisch: Leerzeilen an langen Sprechpausen. Gilt wie `language` ab der nächsten Aufnahme.
    var autoParagraphs = false
    /// „Satzzeichen ansagen“: Ein angesagtes „Punkt“ an einer Stückgrenze setzt den Punkt, nicht Whisper.
    var spokenPunctuation = false
    /// Liefert im Live-Modus zusätzlich vorläufigen Text fürs Vorschau-Fenster (SPEC 1.10).
    /// Gilt ab der nächsten Aufnahme.
    var deliversDrafts = false
    /// Abstand der Probeläufe für den vorläufigen Text, in Sekunden neuen Tons.
    static let draftInterval = 1.5
    /// Im Meeting seltener: Niemand wartet dort auf jedes Wort, und über Stunden schont das Akku und Lüfter.
    /// Die Rechenzeit gehört dem gründlicheren fertigen Text.
    static let meetingDraftInterval = 5.0
    /// Zählt die Aufnahmen. Jede Rückmeldung nennt die Nummer ihres Diktats, denn das vorige kann
    /// noch fertig werden, während schon das nächste aufgenommen wird.
    private(set) var dictationNumber = 0
    /// Notbremse des freien Diktierens. Nur Tests setzen sie kürzer.
    var handsFreeLimit = DictationController.maxHandsFreeDuration
    /// Abstand der Nachfrage im freien Diktat. Nur Tests und die Testversion setzen ihn kürzer.
    var checkInInterval = DictationController.checkInInterval
    /// Freies Diktat seit einer vollen Stunde (oder mehreren) ohne Bestätigung: Wad fragt nach. Gemeldet wird,
    /// wie lange es schon läuft, abgerundet auf volle Abstände. Die Aufnahme läuft dabei weiter.
    var onCheckIn: ((_ elapsed: TimeInterval) -> Void)?    /// Läuft gerade eine frei gestartete Aufnahme, die nicht an der gehaltenen Taste hängt? Auch ein Meeting ist eine.
    private(set) var isHandsFree = false
    /// Läuft gerade ein Meeting? Ein Meeting ist freies Diktieren mit gewählter Höchstdauer, Warnungen und
    /// einer Umwandlung, die auf Qualität statt Tempo achtet. Die Taste beendet es nicht.
    private(set) var isMeeting = false
    /// Die gewählte Höchstdauer des laufenden Meetings.
    private var meetingLimit: TimeInterval = 0
    /// Meeting zu zweit: Hier merkt sich Wad, wann die Taste gehalten wird. `nil` bei einem einzigen Sprecher.
    private var speakers: SpeakerTrack?
    /// Zu zweit: Die Taste ist gerade gedrückt (`true`) oder losgelassen. Fürs Vorschau-Fenster.
    var onSpeakerKey: ((_ isDown: Bool) -> Void)?
    var isTwoPersonMeeting: Bool { speakers != nil }
    /// Wann die laufende Aufnahme begann und wann sie spätestens endet. Für die Uhr im Vorschau-Fenster.
    private(set) var deadline: (start: Date, end: Date)?
    /// Liefert zu Beginn jedes Diktats den Vokabel-Hinweis fürs Modell.
    var vocabularyHint: () -> String? = { nil }
    private(set) var state: State = .idle {
        didSet { if state != oldValue { onStateChange?(state) } }
    }
    var onStateChange: ((State) -> Void)?
    /// Text zum Einfügen: im Live-Modus Stück für Stück, sonst einmal am Ende.
    var onText: ((_ text: String, _ dictation: Int) -> Void)?
    /// Vorläufiger Text des noch offenen Teils. Wird vom nächsten fertigen Stück abgelöst.
    var onDraft: ((_ draft: String, _ dictation: Int) -> Void)?
    /// Der vollständige Text, sobald ein Diktat fertig ist. `isDelivered` ist falsch, wenn das
    /// Diktat nicht weitergegeben werden soll, etwa weil der Bildschirm gesperrt wurde.
    var onDictationFinished: ((_ text: String, _ isDelivered: Bool, _ dictation: Int) -> Void)?
    /// Ein kurzer, verständlicher Hinweis, wenn eine Aufnahme anders endete als gewollt.
    var onNotice: ((String) -> Void)?
    /// Ein Meeting oder freies Diktat endet bald. Gemeldet wird die Restzeit in ganzen Minuten, aufgerundet.
    var onTimeWarning: ((_ minutesLeft: Int) -> Void)?
    /// Ein freies Diktat oder Meeting endete, ohne dass der Nutzer es wollte: Mikrofon weg, Sperre, Ruhezustand,
    /// Umwandlung kam nicht hinterher, beim freien Diktat auch die Grenze von acht Stunden. Kommt zusätzlich zu
    /// `onNotice`, mit demselben Satz. Nie bei einer gehaltenen Aufnahme (die sieht man ja halten), nie bei einem
    /// Ende, das der Nutzer selbst ausgelöst oder für ein Meeting vorher gewählt hat.
    var onUnwantedStop: ((String) -> Void)?
    /// Nach einer Aufnahme, die für die Stille-Erkennung zählt. `warn`: Jetzt zum ersten Mal seit dem Start warnen.
    /// Ob gerade nichts ankommt, steht in `isMicrophoneSilent`.
    var onSilenceCheck: ((_ warn: Bool) -> Void)?
    /// Kam bei den letzten Aufnahmen nur Stille vom Mikrofon?
    var isMicrophoneSilent: Bool { silence.isSilent }
    /// Läuft gerade der Mikrofontest aus dem Fenster „Wad prüfen“? Er wandelt nichts um und fügt nichts ein.
    var isMicrophoneTest: Bool { testCompletion != nil }
    /// Pegel des zuletzt angekommenen Tons, 0 … 1, für die Anzeige während des Tests.
    var microphoneLevel: Float { session?.audio.recentPeak ?? 0 }
    /// Sagt im Hinweis, wo ein nicht eingefügtes Diktat geblieben ist. Ist „Letzte Diktate“ aus, bleibt es nirgends.
    var undeliveredNote: () -> String = { L10n.t("notice.undelivered.kept") }

    private let capture: AudioCapture
    private let transcriber: Transcriber
    private let isKeyPhysicallyDown: () -> Bool
    private let now: () -> Date
    private let background: (@escaping () -> Void) -> Void
    private let main: (@escaping () -> Void) -> Void

    private var session: DictationSession?
    private var isLive = true
    private var isDrafting = false
    private var nextDraft = 0
    private var startedAt: Date?
    private var safetyTimer: Timer?
    private var nextLiveCheck = 0
    private var isLiveCheckPending = false
    private var keyUpChecks = 0
    private var draftInterval = DictationController.draftInterval
    /// Die Warnungen dieser Aufnahme, die noch ausstehen, in Sekunden vor dem Ende.
    private var pendingWarnings: [TimeInterval] = []
    /// Wann zuletzt ein Tipp losgelassen wurde, der als erste Hälfte eines Doppeltipps zählen kann.
    private var lastTapEnd: Date?
    /// Wann zuletzt ein freies Diktat endete, egal wodurch.
    private var handsFreeEndedAt: Date?
    /// Ein gemeldetes Loslassen, während das System die Taste schon wieder unten sah. Kommt danach
    /// ein Drücken, war das Loslassen echt und nur sehr schnell: ein zackiger Doppeltipp.
    private var unconfirmedRelease: (at: Date, isAlone: Bool)?
    /// Freies Diktat: Wann die Taste gedrückt wurde, die es beim Loslassen beenden kann.
    private var stopTapStart: Date?
    /// Freies Diktat: wann Wad das nächste Mal nachfragt.
    private var nextCheckIn: Date?
    private var silence = SilenceWatch()
    /// Der laufende Mikrofontest: wie lange er dauert und wer das Ergebnis bekommt.
    private var testDuration: TimeInterval = 0
    private var testCompletion: ((_ peak: Float?) -> Void)?

    /// - Parameters:
    ///   - isKeyPhysicallyDown: fragt direkt beim System nach, ob die Taste gerade unten ist.
    ///   - now: Uhr, in Tests ersetzbar, damit niemand zehn Minuten warten muss.
    ///   - background: führt Arbeit der Spracherkennung aus, nacheinander, nie gleichzeitig.
    ///   - main: kehrt auf den Hauptthread zurück.
    init(capture: AudioCapture, transcriber: Transcriber,
         isKeyPhysicallyDown: @escaping () -> Bool,
         now: @escaping () -> Date = Date.init,
         background: @escaping (@escaping () -> Void) -> Void,
         main: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.capture = capture
        self.transcriber = transcriber
        self.isKeyPhysicallyDown = isKeyPhysicallyDown
        self.now = now
        self.background = background
        self.main = main
    }

    /// - Parameter isAlone: Seit dem letzten Loslassen wurde keine andere Taste gedrückt und keine
    ///   andere Sondertaste gehalten. Nur dann kann dieser Druck die zweite Hälfte eines Doppeltipps sein.
    func keyPressed(isAlone: Bool = false) {
        // Der Mikrofontest hängt nicht an der Taste und endet immer nach seiner festen Dauer.
        if isMicrophoneTest { return }
        // Im Meeting tippt man nebenher Notizen, und auf deutschen Tastaturen braucht schon das @ die Option-Taste.
        // Ein Meeting endet deshalb nie über die Taste, nur über Menü, Fenster oder die Höchstdauer.
        // Zu zweit markiert die gehaltene Taste nur, wer spricht.
        if isMeeting {
            if let speakers, let session {
                speakers.pressed(at: session.audio.count)
                onSpeakerKey?(true)
            } else {
                log.notice("Taste im Meeting übergangen")
            }
            return
        }
        // Beim freien Diktieren beendet nur ein sauberer Tipp die Aufnahme, entschieden beim Loslassen: Erst dann
        // steht fest, ob dazwischen eine andere Taste kam, etwa das L in ⌥L fürs @. Und erst nach einer halben
        // Sekunde, damit ein dritter Tipp sie nicht gleich wieder stoppt.
        if isHandsFree {
            stopTapStart = nil
            guard let startedAt, now().timeIntervalSince(startedAt) >= Self.minHandsFreeBeforeStop else {
                log.notice("Tipp direkt nach dem Start des freien Diktierens übergangen")
                return
            }
            stopTapStart = now()
            return
        }
        // Sehr schnell getippt: Das Loslassen des ersten Tipps kam an, als die Taste schon wieder unten war,
        // und wurde deshalb erst einmal nicht geglaubt. Dieses Drücken beweist, dass es echt war.
        if let release = unconfirmedRelease, state == .recording {
            unconfirmedRelease = nil
            endHold(at: release.at, isAlone: release.isAlone)
        }
        // Doppeltipp: Der erste Tipp hat eine zu kurze Aufnahme gestartet, die schon still verworfen ist.
        // Der zweite Druck startet freies Diktieren, sein Loslassen beendet es nicht.
        let tapEnd = lastTapEnd
        lastTapEnd = nil
        if isAlone, state != .recording, let tapEnd, now().timeIntervalSince(tapEnd) < Self.doubleTapWindow,
           handsFreeEndedAt.map({ now().timeIntervalSince($0) >= Self.doubleTapPause }) ?? true {
            log.notice("Doppeltipp: freies Diktieren")
            startRecording(handsFree: true)
            return
        }
        startRecording(handsFree: false)
    }

    /// Freies Diktieren über das Menü: nimmt auf, bis „Freies Diktieren stoppen“, die Taste oder die Höchstdauer es beendet.
    func startHandsFree() {
        startRecording(handsFree: true)
    }

    /// Meeting: wie freies Diktieren, aber auf Qualität getrimmt und höchstens so lange, wie beim Start gewählt.
    /// - Parameter twoPeople: Zu zweit: Die gehaltene rechte Option-Taste markiert, wann man selbst spricht.
    func startMeeting(duration: TimeInterval, twoPeople: Bool = false) {
        guard state != .recording else { return }
        meetingLimit = max(duration, Self.shortestMeeting)
        speakers = twoPeople ? SpeakerTrack() : nil
        startRecording(handsFree: true, meeting: true)
    }

    /// Mikrofontest: nimmt `duration` Sekunden auf, mit allen Absicherungen einer Aufnahme, auch dem orangen Punkt
    /// und dem harten Ende. Umgewandelt und gespeichert wird nichts. `completion` bekommt nur den lautesten Wert,
    /// danach wird der Ton sofort mit Nullen überschrieben. `nil` heißt: Der Test lief nicht oder wurde abgebrochen.
    func testMicrophone(duration: TimeInterval, completion: @escaping (_ peak: Float?) -> Void) {
        guard state != .recording else { return completion(nil) }
        testDuration = duration
        testCompletion = completion
        startRecording(handsFree: true)
        // Ließ sich das Mikrofon nicht starten, steht der Grund schon im Hinweis.
        if state != .recording, let completion = testCompletion {
            testCompletion = nil
            completion(nil)
        }
    }

    /// Beendet jede laufende Aufnahme, gehalten oder frei, wie ein gewolltes Ende: Der Rest wird umgewandelt.
    func stopRecording(reason: String) {
        guard state == .recording else { return }
        finish(reason: reason)
    }

    /// „Weiter“ in der Stundenfrage: die nächste Stunde ab jetzt.
    func continueHandsFree() {
        guard isHandsFree, !isMeeting, nextCheckIn != nil else { return }
        nextCheckIn = now().addingTimeInterval(checkInInterval)
    }

    func stopHandsFree() {
        guard isHandsFree else { return }
        finish(reason: "Freies Diktieren beendet")
    }

    /// Eine neue Aufnahme darf auch starten, während die vorige noch umgewandelt wird. Die
    /// Warteschlange arbeitet der Reihe nach, also kommt der ältere Text immer zuerst an.
    private func startRecording(handsFree: Bool, meeting: Bool = false) {
        guard state != .recording else { return }
        let audio: AudioBuffer
        do {
            // Freies Diktat und Meeting halten nur ein Fenster im Speicher: Eine Stunde am Stück wären sonst 230 MB.
            // Umgewandeltes wird laufend freigegeben, normalerweise liegt weniger als eine Minute darin.
            let maxDuration = meeting ? meetingLimit : handsFree && !isMicrophoneTest ? handsFreeLimit : Self.maxDuration
            audio = try capture.start(maxDuration: maxDuration,
                                      window: handsFree && !isMicrophoneTest ? Self.meetingWindow : nil) { [weak self] in
                self?.main { self?.audioArrived() }
            }
        } catch {
            log.error("Mikrofon ließ sich nicht starten: \(error.localizedDescription, privacy: .public)")
            onNotice?(error.localizedDescription)
            return
        }
        session = DictationSession(audio: audio, transcriber: transcriber, language: language,
                                   vocabularyHint: vocabularyHint(), autoParagraphs: autoParagraphs,
                                   spokenPunctuation: spokenPunctuation, isMeeting: meeting,
                                   speakers: meeting ? speakers : nil, memory: languageMemory)
        if !meeting { speakers = nil }
        // Freies Diktieren läuft immer wie „Zwischenablage mit Vorschau“: live und mit grauem Entwurf,
        // egal welcher Modus eingestellt ist. Die Einstellung selbst bleibt dabei unverändert.
        isLive = !isMicrophoneTest && (handsFree || mode == .live)
        isDrafting = isLive && (deliversDrafts || handsFree)
        draftInterval = meeting ? Self.meetingDraftInterval : Self.draftInterval
        nextDraft = Int(draftInterval * AudioBuffer.sampleRate)
        dictationNumber += 1
        nextLiveCheck = (meeting ? ChunkPlanner.Profile.meeting : .dictation).minChunk
        let start = now()
        startedAt = start
        keyUpChecks = 0
        unconfirmedRelease = nil
        stopTapStart = nil
        isHandsFree = handsFree
        isMeeting = meeting
        pendingWarnings = meeting ? Self.meetingWarnings : []
        nextCheckIn = handsFree && !meeting && !isMicrophoneTest ? start.addingTimeInterval(checkInInterval) : nil
        deadline = (start, start.addingTimeInterval(limit))
        state = .recording
        startSafetyTimer()
    }

    /// Ein Loslassen zählt nur, wenn das System die Taste auch wirklich oben sieht. Andere Programme
    /// können Sondertasten-Signale senden; ein solches falsches „losgelassen“ beendet nichts mehr.
    /// War es echt, beendet spätestens die Gegenprüfung die Aufnahme kurz danach.
    /// - Parameter isAlone: Zwischen Drücken und Loslassen kam keine andere Taste oder Sondertaste dazu.
    ///   Nur dann kann ein zu kurzer Druck die erste Hälfte eines Doppeltipps sein.
    func keyReleased(isAlone: Bool = false) {
        if isMicrophoneTest { return }
        if isMeeting, let speakers, let session {
            speakers.released(at: session.audio.count, isAlone: isAlone)
            onSpeakerKey?(false)
            return
        }
        if isHandsFree, !isMeeting {
            if let tap = stopTapStart, isAlone, now().timeIntervalSince(tap) < Self.stopTapMax {
                finish(reason: "Freies Diktieren beendet")
            } else if stopTapStart != nil {
                log.notice("⌥ mit anderer Taste oder lang gehalten: freies Diktieren läuft weiter")
            }
            stopTapStart = nil
            return
        }
        guard !isHandsFree, state == .recording else { return }
        guard !isKeyPhysicallyDown() else {
            log.notice("Loslassen gemeldet, Taste aber noch unten: Aufnahme läuft weiter")
            unconfirmedRelease = (now(), isAlone)
            return
        }
        endHold(at: now(), isAlone: isAlone)
    }

    /// Beendet eine gehaltene Aufnahme zum Zeitpunkt des Loslassens. Zu kurz zum Diktieren:
    /// `finish` verwirft sie still, ohne Hinweis und ohne Ton.
    private func endHold(at releasedAt: Date, isAlone: Bool) {
        guard let startedAt else { return }
        let isTap = isAlone && releasedAt.timeIntervalSince(startedAt) < Self.minDuration
        finish(reason: "Taste losgelassen", endedAt: releasedAt)
        lastTapEnd = isTap ? releasedAt : nil
    }

    /// Beendet die Aufnahme, obwohl der Nutzer weiterreden wollte, etwa weil das Mikrofon wegfiel
    /// oder der Bildschirm gesperrt wurde. Nichts Gesagtes geht verloren: Mit `insert` wird der Rest
    /// eingefügt. Ohne, etwa auf dem Sperrbildschirm, wo Einfügen nichts Gutes bewirkt, landet das
    /// ganze Diktat nur unter „Letzte Diktate“. Der Nutzer erfährt in jedem Fall, warum es endete.
    /// - Parameter reason: Satzteil, z. B. „weil der Bildschirm gesperrt wurde“.
    func stopUnexpectedly(reason: String, insert: Bool = true) {
        guard state == .recording, let session else { return }
        if !insert { session.isCancelled = true }
        let wasHandsFree = isHandsFree
        finish(reason: reason)
        reportUnwantedStop(!insert ? L10n.t("notice.stoppedUndelivered", reason, undeliveredNote())
                           : wasHandsFree ? L10n.t("notice.stoppedClipboard", reason) : L10n.t("notice.stopped", reason),
                           banner: wasHandsFree)
    }

    /// Bricht ein laufendes Diktat ab und verwirft es. Nur für Fälle, die der Nutzer selbst
    /// ausgelöst hat: Diktieren ausgeschaltet, Fenster-Kürzel, Wad beendet.
    func cancel(reason: String) {
        guard state == .recording, let session else { return }
        session.isCancelled = true
        let test = testCompletion
        stopMicrophone()
        test?(nil)
        background { session.discard() }
        log.notice("Aufnahme abgebrochen: \(reason, privacy: .public)")
        state = .idle
    }

    /// Die Gegenprüfung. Läuft während der Aufnahme im Takt, in Tests wird sie direkt aufgerufen.
    func checkSafeguards() {
        guard state == .recording, let startedAt else { return }
        // Erst wenn die Taste zweimal hintereinander oben ist, gilt das Loslassen als verpasst.
        // So beendet ein kurzer Aussetzer (etwa während Wad einfügt) nie ein laufendes Diktat,
        // und eine hängende Aufnahme endet trotzdem nach spätestens 0,4 Sekunden.
        // Beim freien Diktieren hängt nichts an der Taste, dort zählt nur die Höchstdauer.
        keyUpChecks = isHandsFree || isKeyPhysicallyDown() ? 0 : keyUpChecks + 1
        if let speakers, let session { speakers.update(position: session.audio.count) }
        let limit = self.limit
        let elapsed = now().timeIntervalSince(startedAt)
        let remaining = limit - elapsed
        // Freies Diktat seit einer Stunde: einmal nachfragen. Bleibt die Frage offen, läuft es weiter, und nach jeder
        // weiteren vollen Stunde kommt sie einmal neu.
        if let next = nextCheckIn, now() >= next, remaining > 0 {
            nextCheckIn = next.addingTimeInterval(checkInInterval)
            onCheckIn?((elapsed / checkInInterval).rounded(.down) * checkInInterval)
        }
        // Ein langes freies Diktat oder Meeting, das nur Stille aufnimmt, meldet sich schon unterwegs.
        if isHandsFree, !isMicrophoneTest, let session,
           silence.recordOngoing(elapsed: elapsed, peak: session.audio.peak) {
            onSilenceCheck?(true)
        }
        if keyUpChecks >= 2 {
            finish(reason: "Loslassen verpasst, Gegenprüfung")
        } else if remaining <= 0 {
            let (wasMeeting, wasHandsFree) = (isMeeting, isHandsFree)
            // Der Mikrofontest endet immer so, das ist kein Hinweis wert.
            guard !isMicrophoneTest else { return finish(reason: "Mikrofontest beendet") }
            finish(reason: "Zeitlimit erreicht")
            let locale = L10n.shared.locale
            // Ein Meeting endet zur gewählten Zeit, angekündigt: kein Banner. Freies Diktat nach acht Stunden: Da lief
            // vermutlich etwas schief, das soll man sehen.
            reportUnwantedStop(wasMeeting ? L10n.t("notice.meetingTimeLimit", MeetingText.duration(limit, locale: locale))
                               : wasHandsFree ? L10n.t("notice.handsFreeTimeLimit", MeetingText.duration(limit, locale: locale, style: .full))
                               : L10n.t("notice.timeLimit", Int(limit / 60)),
                               banner: wasHandsFree && !wasMeeting)
        } else if session?.audio.hasDroppedSamples == true {
            // Die Umwandlung hinkt 20 Minuten hinterher. Weiter aufzunehmen hieße, Gesagtes zu verlieren.
            stopUnexpectedly(reason: L10n.t("reason.fallingBehind"))
        } else if pendingWarnings.contains(where: { remaining <= $0 }) {
            // Nach einem Hänger, etwa einem langsamen Mac, kommt nur die aktuelle Warnung, nicht beide auf einmal.
            pendingWarnings.removeAll { remaining <= $0 }
            onTimeWarning?(Int((remaining / 60).rounded(.up)))
        }
    }

    /// Die Höchstdauer der laufenden Aufnahme.
    private var limit: TimeInterval {
        if isMicrophoneTest { return testDuration }
        if isMeeting { return meetingLimit }
        return isHandsFree ? handsFreeLimit : Self.maxDuration
    }

    private func reportUnwantedStop(_ text: String, banner: Bool) {
        onNotice?(text)
        if banner { onUnwantedStop?(text) }
    }
}
private extension DictationController {
    /// Live-Modus: höchstens einmal pro Sekunde neuen Tons nach einer passenden Pause suchen,
    /// mit Vorschau zusätzlich alle 1,5 Sekunden einen Probelauf für den vorläufigen Text.
    /// Ausgelöst vom Eintreffen neuer Samples, nicht von einem eigenen Takt. Ist die Spracherkennung
    /// noch beschäftigt, fällt die Runde aus, damit fertiger Text nie auf einen Probelauf wartet.
    func audioArrived() {
        guard state == .recording, isLive, !isLiveCheckPending, let session else { return }
        let count = session.audio.count
        let wantsChunk = count >= nextLiveCheck
        let wantsDraft = isDrafting && count >= nextDraft
        guard wantsChunk || wantsDraft else { return }
        if wantsChunk { nextLiveCheck = count + Int(AudioBuffer.sampleRate) }
        if wantsDraft { nextDraft = count + Int(draftInterval * AudioBuffer.sampleRate) }
        isLiveCheckPending = true
        let number = dictationNumber
        background { [weak self] in
            let text = wantsChunk ? session.transcribeReadyChunk() : nil
            // Gerade wurde ein Stück fertig: Der offene Rest ist frisch, ein Probelauf lohnt erst später.
            let draft = wantsDraft && text == nil ? session.transcribeDraft() : nil
            self?.main {
                self?.isLiveCheckPending = false
                guard !session.isCancelled else { return }
                if let text { self?.onText?(text, number) }
                if let draft { self?.onDraft?(draft, number) }
            }
        }
    }

    /// - Parameter endedAt: wann die Aufnahme eigentlich endete, falls das schon etwas her ist.
    func finish(reason: String, endedAt: Date? = nil) {
        guard state == .recording, let session, let startedAt else { return }
        let duration = (endedAt ?? now()).timeIntervalSince(startedAt)
        let peak = session.audio.peak
        let test = testCompletion
        stopMicrophone()
        log.notice("Aufnahme beendet: \(reason, privacy: .public)")
        if let test {
            if peak >= SilenceWatch.threshold { silence.heardSound() }
            background { session.discard() }
            state = .idle
            return test(peak)
        }
        if duration >= SilenceWatch.minDuration {
            onSilenceCheck?(silence.record(duration: duration, peak: peak))
        }
        guard duration >= Self.minDuration else {
            background { session.discard() }
            state = .idle
            return
        }
        state = .processing
        let number = dictationNumber
        // Die Warteschlange arbeitet der Reihe nach: Ein noch laufendes Live-Stück ist vorher fertig.
        background { [weak self] in
            let text = session.transcribeRemainder()
            let fullText = session.fullText
            session.discard()
            self?.main {
                if let text, !session.isCancelled { self?.onText?(text, number) }
                if !fullText.isEmpty { self?.onDictationFinished?(fullText, !session.isCancelled, number) }
                // Läuft inzwischen schon die nächste Aufnahme, bleibt es bei „nimmt auf“.
                if self?.state == .processing { self?.state = .idle }
            }
        }
    }

    func stopMicrophone() {
        testCompletion = nil
        safetyTimer?.invalidate()
        safetyTimer = nil
        startedAt = nil
        deadline = nil
        pendingWarnings = []
        nextCheckIn = nil
        if isHandsFree { handsFreeEndedAt = now() }
        isHandsFree = false
        isMeeting = false
        speakers = nil
        session = nil
        capture.stop()
    }

    /// Der Takt läuft in allen Run-Loop-Modi, also auch, während ein Menü offen ist.
    func startSafetyTimer() {
        let timer = Timer(timeInterval: Self.safetyCheckInterval, repeats: true) { [weak self] _ in
            self?.checkSafeguards()
        }
        RunLoop.main.add(timer, forMode: .common)
        safetyTimer = timer
    }
}
