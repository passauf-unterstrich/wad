// AppModel.swift
// Verbindet Wads Teile: Taste, Aufnahme-Automat, Spracherkennung, Einfügen, Berechtigungen
// und Systemereignisse. Menü und Symbol lesen ihren Zustand nur von hier.

import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

/// Die vier Einfügemodi im Menü (SPEC 1.3). Der Rohwert ist, was Wad sich merkt.
enum InsertMode: String {
    /// Stücke werden an Sprechpausen eingefügt, während man weiterspricht.
    case whileDictating
    /// Alles wird nach dem Loslassen als Ganzes eingefügt.
    case afterDictating
    /// Nichts wird eingefügt, der Text bleibt in der Zwischenablage.
    case clipboard
    /// Wie `clipboard`, dazu eine Vorschau, die live mitläuft.
    case clipboardPreview

    var pastes: Bool { self == .whileDictating || self == .afterDictating }
    var isLive: Bool { self == .whileDictating || self == .clipboardPreview }
}

final class AppModel: ObservableObject {
    @Published var isEnabled = true {
        didSet {
            guard !isEnabled else { return }
            // Freies Diktieren und Meeting schreiben ins Fenster: Das Schließen beendet sie sauber, und ihr Text
            // bleibt erhalten. Nur eine gehaltene Aufnahme wird verworfen, wie bisher.
            if !dictation.isHandsFree { dictation.cancel(reason: "Diktieren ausgeschaltet") }
            preview.close()
        }
    }
    /// Wohin der Text geht (SPEC 1.3). Gemerkt pro macOS-Benutzer, gilt ab dem nächsten Diktat.
    @Published var insertMode = UserDefaults.standard.string(forKey: AppModel.insertModeKey)
        .flatMap(InsertMode.init) ?? .whileDictating {
        didSet {
            UserDefaults.standard.set(insertMode.rawValue, forKey: Self.insertModeKey)
            applyInsertMode()
            // Ein laufendes Diktat im Fenster bricht ein Wechsel nicht ab.
            if insertMode != .clipboardPreview, dictationState == .idle { preview.close() }
        }
    }
    private static let insertModeKey = "Einfügen"
    /// Eingabesprache fürs Modell (SPEC 1.5), als Kürzel wie „de“. „auto“ heißt sprachoffen.
    /// Gemerkt pro macOS-Benutzer, gilt ab dem nächsten Diktat.
    @Published var language = UserDefaults.standard.string(forKey: AppModel.languageKey)
        .flatMap { code in AppModel.languages.contains(code) || code == "auto" ? code : nil } ?? "de" {
        didSet {
            UserDefaults.standard.set(language, forKey: Self.languageKey)
            dictation.language = language == "auto" ? nil : language
        }
    }
    private static let languageKey = MenuLanguage.inputLanguageKey
    static let languages = MenuLanguage.inputLanguages
    /// Schreibt alles klein. Die einzige Einstellung, die Wad sich über einen Neustart hinweg merkt:
    /// ein einzelner Ja/Nein-Wert in macOS' Einstellungsablage, nie ein Text.
    @Published var isLowercase = UserDefaults.standard.bool(forKey: AppModel.lowercaseKey) {
        didSet { UserDefaults.standard.set(isLowercase, forKey: Self.lowercaseKey) }
    }
    private static let lowercaseKey = "Kleinschreibung"
    /// Wandelt angesagte Satzzeichen wie „Komma“ oder „neue Zeile“ in Zeichen um. Standard aus,
    /// denn Wad setzt Satzzeichen auch von selbst.
    @Published var convertsSpokenPunctuation = UserDefaults.standard.bool(forKey: AppModel.spokenPunctuationKey) {
        didSet {
            UserDefaults.standard.set(convertsSpokenPunctuation, forKey: Self.spokenPunctuationKey)
            dictation.spokenPunctuation = convertsSpokenPunctuation
        }
    }
    private static let spokenPunctuationKey = "Satzzeichen ansagen"
    /// Leerzeilen an langen Sprechpausen, Anrede und Grußformel auf eigenen Zeilen. Standard an,
    /// gilt ab dem nächsten Diktat.
    @Published var autoParagraphs = UserDefaults.standard.object(forKey: AppModel.autoParagraphsKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoParagraphs, forKey: Self.autoParagraphsKey)
            dictation.autoParagraphs = autoParagraphs
        }
    }
    private static let autoParagraphsKey = "Absätze automatisch"
    /// Fenstermanager an oder aus. Gemerkt wird das vom Fenstermanager selbst.
    @Published var isWindowManagerEnabled = false {
        didSet { windowManager.isEnabled = isWindowManagerEnabled }
    }
    /// Startet Wad bei der Anmeldung, über Apples eigene Anmeldeobjekte (Systemeinstellungen → Allgemein).
    @Published var launchesAtLogin = SMAppService.mainApp.status == .enabled {
        didSet { updateLoginItem() }
    }
    /// Bis 1.4.0 wählbar: Höchstdauer fürs freie Diktieren. Seit 1.5.0 läuft es bis zum Beenden, mit fester Notbremse.
    private static let handsFreeKey = "Höchstdauer freies Diktieren"
    #if DEBUG
    /// Nur in der Testversion: Abstand der Stundenfrage in Sekunden, zum schnellen Ausprobieren.
    private static let debugCheckInKey = "Stundenfrage freies Diktieren (Sekunden)"
    #endif
    /// Ob die beiden Verläufe mitschreiben (SPEC 1.6). Ausschalten leert den Verlauf sofort.
    /// Gemerkt wie die anderen Schalter, Standard an.
    @Published var keepsDictations = UserDefaults.standard.object(forKey: AppModel.keepsDictationsKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(keepsDictations, forKey: Self.keepsDictationsKey)
            applyHistorySettings()
        }
    }
    private static let keepsDictationsKey = "Letzte Diktate mitschreiben"
    @Published var keepsClipboard = UserDefaults.standard.object(forKey: AppModel.keepsClipboardKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(keepsClipboard, forKey: Self.keepsClipboardKey)
            applyHistorySettings()
        }
    }
    private static let keepsClipboardKey = "Zwischenablage mitschreiben"
    @Published private(set) var dictationState = DictationController.State.idle
    @Published private(set) var isHandsFreeRecording = false
    @Published private(set) var isMeetingRecording = false
    @Published private(set) var hasMicrophone = Permissions.hasMicrophone
    @Published private(set) var hasAccessibility = Permissions.hasAccessibility
    /// Die Bedienungshilfen waren schon einmal erteilt und wirken jetzt nicht: Das Recht hängt.
    @Published private(set) var isAccessibilityStale = false
    /// Ob das Sprachmodell bereitsteht. `nil`, solange es noch lädt.
    @Published private(set) var isTranscriberReady: Bool?
    /// Kam bei den letzten Aufnahmen nur Stille vom Mikrofon (SilenceWatch)? Dann zeigt das Symbol „!“, bis wieder Ton kommt.
    @Published private(set) var isMicrophoneSilent = false
    /// Kurzer Hinweis oben im Menü, wenn etwas schiefging. Verschwindet nach einigen Sekunden.
    @Published private(set) var notice: String?
    /// Die beiden Verläufe, nur im Arbeitsspeicher (SPEC 2.4).
    @Published private(set) var dictations = History() {
        didSet { preview.history = keepsDictations ? dictations.entries : [] }
    }
    @Published private(set) var clipboard = History()
    /// Automatisch nach Updates suchen (SPEC 1.9). Standard aus, Wad weist einmal darauf hin.
    @Published var checksForUpdates = false {
        didSet { updates.isEnabled = checksForUpdates }
    }
    /// Eine neuere Version, oben im Menü angeboten. Nicht gemerkt, die nächste Prüfung findet sie wieder.
    @Published private(set) var availableUpdate: Release?

    private let hotkey = HotkeyMonitor()
    private let recorder = MicrophoneRecorder()
    private let transcriber: WhisperTranscriber
    private let inserter = TextInserter()
    /// Das Diktat, dessen erstes Stück schon eingefügt ist. Nur vor dem ersten Stück schaut Wad, was vor dem Cursor steht.
    private var lastPastedDictation: Int?
    /// Das zuletzt eingefügte Zeichen, in welche App und wann. Ersatz, wenn eine App nicht verrät, was vor dem Cursor steht.
    private var lastPaste: PasteMark?
    private let clipboardWatcher = ClipboardWatcher()
    private let vocabulary = VocabularyStore()
    private let correctionPanel = CorrectionPanel()
    private let vocabularyWindow = VocabularyWindow()
    private let hotKeys = HotKeyCenter()
    let windowManager: WindowManager
    private let shortcutsPanel = ShortcutsPanel()
    private let preview = PreviewPanel()
    private let updates = UpdateChecker()
    private let updateWindows = UpdateWindows()
    private let helpWindow = HelpWindow()
    /// Hat Wad seit dem Start schon gesagt, dass der Mac kein Mikrofon hat? Das Fenster kommt nur einmal.
    private var hasToldNoMicrophone = false
    /// Nach dem Neustart für ein neu eingerichtetes Recht öffnet Wad „Wad prüfen“ wieder. Der Wert ist das Recht.
    private static let helpAfterRelaunchKey = "Wad prüfen nach Neustart"
    /// Ob nach diesem Start „Was ist neu“ kommt. Entschieden ganz am Anfang, bevor Wad Einstellungen anlegt.
    private let showsWhatsNew: Bool
    private static let lastSeenKey = "Zuletzt gestartete Version"
    /// Einstellungen, die nur eine frühere Version angelegt haben kann. Version 1.0.x merkte sich noch keine Versionsnummer.
    private static let earlierVersionKeys = ["Alte Version geprüft", "Anmeldeobjekt eingerichtet",
                                             "Kleinschreibung", "Höchstdauer freies Diktieren"]
    private let dictation: DictationController
    /// Die eine Warteschlange für alles, was die Spracherkennung tut: laden, prüfen, umwandeln.
    private let worker: DispatchQueue
    private var observers: [NSObjectProtocol] = []
    private var accessibilityTimer: Timer?
    private var noticeTimer: Timer?
    private var menuObserver: NSObjectProtocol?
    /// Wad's Hinweis oben rechts, etwa nach einem ungewollten Ende.
    private let banner = Banner()
    /// Hält Bildschirm und Mac wach, solange aufgenommen wird (siehe `keepAwake`).
    private var awakeActivity: NSObjectProtocol?
    /// Der Einfügemodus der laufenden oder zuletzt begonnenen Aufnahme. Ein Wechsel im Menü
    /// während eines Diktats ändert so nicht mittendrin, wohin dessen Text geht.
    private var deliveryMode = InsertMode.whileDictating
    /// Die Nummer des laufenden oder zuletzt begonnenen Meetings. Sein Text wird anders aufbereitet, auch wenn
    /// sein Rest noch umgewandelt wird, während schon das nächste Diktat läuft.
    private var meetingDictation: Int?
    /// Beginn und Ende des Meetings für seine Kopfzeile, und die Kopfzeile, wie sie zu Beginn auf den Zettel kam.
    /// Am Ende bekommt sie Endzeit und Dauer dazu.
    private var meetingStart: Date?
    private var meetingEnd: Date?
    private var meetingHeader: String?
    /// „Wad beenden“ während eines Meetings: erst das Meeting sauber beenden, dann Wad.
    private var quitsWhenIdle = false

    init() {
        let lastSeen = UserDefaults.standard.string(forKey: Self.lastSeenKey).flatMap(AppVersion.init)
        let hadEarlierVersion = Self.earlierVersionKeys.contains { UserDefaults.standard.object(forKey: $0) != nil }
        showsWhatsNew = UpdateRules.showsWhatsNew(current: UpdateChecker.current, lastSeen: lastSeen,
                                                  hadEarlierVersion: hadEarlierVersion)
        // Nach einem Update merkt Wad sich die Version erst, wenn „Was ist neu“ wirklich zu sehen war.
        if !showsWhatsNew { UserDefaults.standard.set(UpdateChecker.current.description, forKey: Self.lastSeenKey) }
        transcriber = WhisperTranscriber()
        windowManager = WindowManager(hotKeys: hotKeys)
        let worker = DispatchQueue(label: "com.linushundt.Wad.transcription", qos: .userInitiated)
        self.worker = worker
        dictation = DictationController(capture: recorder, transcriber: transcriber,
                                        isKeyPhysicallyDown: HotkeyMonitor.isRightOptionDown,
                                        background: { worker.async(execute: $0) })
        dictation.onStateChange = { [weak self] state in
            guard let self else { return }
            // Der Mikrofontest schreibt nirgends hin und lässt den Weg des vorigen Diktats, wie er ist.
            // Das nächste Diktat beginnt, oder das freie Diktat mit offener Stundenfrage endete: Der Hinweis hat sich erledigt.
            if state == .recording || banner.hasActions { banner.close() }
            if state == .recording, !dictation.isMicrophoneTest {
                // Freies Diktieren immer mit Vorschau, ohne die Einstellung zu ändern (SPEC 1.3).
                // `isHandsFree` steht schon fest, bevor der Zustand auf „Aufnahme“ wechselt.
                // Wer gerade im Vorschau-Fenster schreibt, diktiert auch dort hinein, nicht in eine andere App.
                deliveryMode = dictation.isHandsFree || preview.isFocused ? .clipboardPreview : insertMode
                if dictation.isMeeting {
                    meetingDictation = dictation.dictationNumber
                    meetingStart = Date()
                    meetingEnd = nil
                    meetingHeader = nil
                }
                if deliveryMode == .clipboardPreview {
                    preview.begin(dictation: dictation.dictationNumber,
                                  meeting: dictation.isMeeting ? dictation.deadline : nil,
                                  twoPeople: dictation.isTwoPersonMeeting)
                }
            }
            if state != .recording, isMeetingRecording { meetingEnd = Date() }
            preview.isRecording = state == .recording && deliveryMode == .clipboardPreview && !dictation.isMicrophoneTest
            if state == .idle { preview.settle() }
            dictationState = state
            isHandsFreeRecording = state == .recording && dictation.isHandsFree && !dictation.isMeeting
                && !dictation.isMicrophoneTest
            isMeetingRecording = state == .recording && dictation.isMeeting
            keepAwake(state == .recording)
            if state == .idle, quitsWhenIdle { NSApplication.shared.terminate(nil) }
        }
        // Die frühere Einstellung „Höchstdauer freies Diktieren“ gibt es nicht mehr. Wer „Meeting“ gewählt hatte,
        // startet per Doppeltipp jetzt freies Diktieren, ein Meeting gibt es im Menü.
        UserDefaults.standard.removeObject(forKey: Self.handsFreeKey)
        #if DEBUG
        let debugCheckIn = UserDefaults.standard.double(forKey: Self.debugCheckInKey)
        if debugCheckIn > 0 { dictation.checkInInterval = debugCheckIn }
        #endif
        dictation.onSpeakerKey = { [weak self] isDown in self?.preview.showSpeaker(isUser: isDown) }
        applyInsertMode()
        dictation.language = language == "auto" ? nil : language
        dictation.autoParagraphs = autoParagraphs
        dictation.spokenPunctuation = convertsSpokenPunctuation
        dictation.vocabularyHint = { [weak self] in self?.vocabulary.vocabulary.hint }
        dictation.undeliveredNote = { [weak self] in
            L10n.t(self?.keepsDictations == false ? "notice.undelivered.discarded" : "notice.undelivered.kept")
        }
        dictation.onText = { [weak self] text, number in
            guard let self else { return }
            if deliveryMode.pastes {
                var text = styled(text)
                // Ein neues Diktat direkt hinter „Gut.“ bekommt ein Leerzeichen davor, wie bei Apples Diktat.
                if lastPastedDictation != number {
                    lastPastedDictation = number
                    if TextSpacing.needsSpace(between: characterBeforeCursor(), and: text.first) {
                        text = " " + text
                    }
                } else {
                    // Endete das vorige Stück schon mit einem Umbruch, kommt keine zweite Leerzeile dazu.
                    text = TextSpacing.trimmingLeadingBreak(text, after: lastPaste?.character)
                }
                inserter.insert(text)
                lastPaste = text.last.map {
                    PasteMark(character: $0, app: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                              at: ProcessInfo.processInfo.systemUptime)
                }
            } else {
                preview.append(withMeetingHeader(styled(text, dictation: number), dictation: number), dictation: number)
            }
        }
        dictation.onDraft = { [weak self] draft, number in
            guard let self else { return }
            preview.showDraft(styled(draft, dictation: number), dictation: number)
        }
        dictation.onDictationFinished = { [weak self] text, isDelivered, number in
            guard let self else { return }
            var text = styled(text, dictation: number)
            if number == meetingDictation, let open = meetingHeader, let start = meetingStart {
                // Jetzt steht fest, wann das Meeting endete: Die Kopfzeile auf dem Zettel bekommt Endzeit und Dauer,
                // noch bevor der Zettel in die Zwischenablage kommt.
                let header = MeetingText.header(start: start, end: meetingEnd ?? Date(), locale: L10n.shared.locale)
                preview.replace(open, with: header)
                text = header + MeetingText.paragraphBreak + text
                meetingHeader = nil
            }
            guard deliveryMode == .clipboardPreview else {
                if keepsDictations { dictations.add(text) }
                if isDelivered && !deliveryMode.pastes { keepInClipboard(text) }
                return
            }
            // Vorschau-Fenster: Unter „Letzte Diktate“ kommt erst der fertige Zettel, beim Kopieren,
            // Einfügen oder Schließen. In der Zwischenablage liegt nach jedem Diktat der ganze Zettel.
            // Nur ein nicht zugestelltes Diktat (Sperrbildschirm) kommt gleich in den Verlauf, wie der Hinweis sagt.
            if isDelivered {
                if !preview.pageText.isEmpty { keepInClipboard(preview.pageText) }
            } else if keepsDictations {
                dictations.add(text)
            }
            preview.finish(isCopied: isDelivered, dictation: number)
        }
        preview.onCopy = { [weak self] text in self?.keepInClipboard(text) }
        preview.onStore = { [weak self] old, new in
            guard let self, keepsDictations else { return }
            dictations.replace(old, with: new)
        }
        // Nur eine Aufnahme, die in das Fenster schreibt. Ein Diktat in eine andere App bleibt unberührt.
        preview.onStopRequest = { [weak self] in
            guard let self, preview.isRecording else { return }
            dictation.stopRecording(reason: "Im Vorschau-Fenster beendet")
        }
        preview.onContinue = { [weak self] in self?.continueInPreview() }
        clipboardWatcher.onCopy = { [weak self] text in self?.clipboard.add(text) }
        applyHistorySettings()
        worker.async { [weak self, transcriber] in
            let ready = (try? transcriber.load()) != nil
            DispatchQueue.main.async {
                self?.isTranscriberReady = ready
                if !ready { log.error("Spracherkennung nicht verfügbar") }
            }
        }
        // Endet eine Aufnahme anders als gewollt, soll man es auch hören, nicht nur sehen.
        dictation.onNotice = { [weak self] text in
            self?.show(notice: text)
            NSSound(named: "Basso")?.play()
        }
        // Ein Meeting endet bald: ein heller Ton statt des Fehlertons, der Hinweis oben im Menü,
        // und das Vorschau-Fenster zeigt ab jetzt die Restzeit in Orange.
        dictation.onTimeWarning = { [weak self] minutes in
            self?.show(notice: L10n.t(minutes == 1 ? "notice.meetingLastMinute" : "notice.meetingMinutesLeft", minutes))
            NSSound(named: "Glass")?.play()
        }
        // Freies Diktat seit einer Stunde: ein leiser Ton und oben rechts die Frage, ob es weitergehen soll.
        // Bleibt sie offen, ersetzt nach jeder weiteren Stunde eine neue die alte, nie zwei auf einmal.
        dictation.onCheckIn = { [weak self] elapsed in
            guard let self else { return }
            NSSound(named: "Glass")?.play()
            let duration = MeetingText.duration(elapsed, locale: L10n.shared.locale, style: .full)
            banner.show(title: L10n.t("banner.checkIn", duration), text: L10n.t("banner.checkIn.text"),
                        actions: [(L10n.t("banner.stop"), { [weak self] in self?.dictation.stopHandsFree() }),
                                  (L10n.t("banner.continue"), { [weak self] in self?.dictation.continueHandsFree() })],
                        below: preview.visibleFrame)
        }
        // Endete eine Aufnahme ungewollt, darf man das nicht verpassen: zum Fehlerton (aus `onNotice`) und zur Zeile im Menü ein Hinweis
        // oben rechts, der stehen bleibt, und das „!“ am Symbol, bis das Menü aufgeht. Ein Klick zeigt den Text.
        dictation.onUnwantedStop = { [weak self] text in
            guard let self else { return }
            keepNotice()
            banner.show(title: L10n.t("banner.stopped"), text: text, onClick: { [weak self] in self?.preview.reveal() },
                        below: preview.visibleFrame)
        }
        // Drei stumme Aufnahmen hintereinander: Ton, „!“ am Symbol und ein kleiner Hinweis mit „Beheben …“.
        // Mitten in einem freien Diktat oder Meeting nimmt Wad niemandem den Fokus: Dann kommt der Hinweis oben rechts.
        dictation.onSilenceCheck = { [weak self] warn in
            guard let self else { return }
            isMicrophoneSilent = dictation.isMicrophoneSilent
            guard warn else { return }
            log.notice("Vom Mikrofon kommt nur Stille")
            NSSound(named: "Basso")?.play()
            guard !dictation.isHandsFree else {
                return banner.show(title: L10n.t("banner.silence"), text: silenceText,
                                   onClick: { [weak self] in self?.openHelp() }, below: preview.visibleFrame)
            }
            helpWindow.showAlert(silenceText) { [weak self] in self?.openHelp() }
        }
        recorder.onMicrophoneLost = { [weak self] in
            self?.dictation.stopUnexpectedly(reason: L10n.t("reason.microphoneLost"))
        }
        inserter.onRestored = { [weak self] in self?.clipboardWatcher.skipCurrentChange() }
        hotkey.onChange = { [weak self] isPressed, isAlone in self?.keyChanged(isPressed, isAlone: isAlone) }
        hotKeys.register(KeyCombo(keyCode: UInt32(kVK_ANSI_W), modifiers: UInt32(controlKey | optionKey))) { [weak self] in
            self?.openCorrection()
        }
        isWindowManagerEnabled = windowManager.isEnabled
        // Bevor das Vokabel-Fenster die Liste zum ersten Mal anfasst, eine Kopie, wie sie bisher war.
        vocabulary.backUpOnce()
        L10n.shared.onChange = { [weak self] in
            self?.correctionPanel.refreshTitle()
            self?.vocabularyWindow.refreshTitle()
            self?.shortcutsPanel.refreshTitle()
            self?.updateWindows.refreshTitle()
            self?.helpWindow.refreshTitle()
        }
        enableLoginItemOnFirstLaunch()
        // Erst nach dem Start, damit die Menüleiste schon steht, wenn ein Dialog erscheint.
        // Die Update-Fenster erst danach, damit nie zwei Dialoge übereinander liegen.
        DispatchQueue.main.async { [weak self] in
            OldVersionCleanup.runIfNeeded()
            self?.introduceUpdates()
        }
        InstallerVolumeEject.runSoon()
        checksForUpdates = updates.isEnabled
        updates.isBusy = { [weak self] in self?.dictationState != .idle }
        updates.onFound = { [weak self] release, announce in
            guard let self else { return }
            availableUpdate = release
            if announce { showUpdate(activate: false) }
        }
        updates.start()
        // ⌥⇧-Kürzel lösen auch mit der rechten Option-Taste aus. Eine dabei gestartete Aufnahme
        // ist ein Versehen und wird verworfen, ohne etwas einzufügen (SPEC 1.8).
        // Freies Diktieren und Meetings hängen nicht an der Taste und laufen deshalb weiter.
        windowManager.willPerform = { [weak self] in
            guard let self, !dictation.isHandsFree else { return }
            dictation.cancel(reason: "Fenster-Kürzel")
        }

        observers = SystemEvents.observeInterruptions { [weak self] reason in
            self?.dictation.stopUnexpectedly(reason: reason, insert: false)
        }
        observers.append(Permissions.observeAccessibilityChanges { [weak self] in
            self?.refreshAccessibility()
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            dictation.cancel(reason: "Wad wird beendet")
            // Wartet eine laufende Umwandlung ab und gibt die Modelle dann frei.
            worker.sync { self.transcriber.unload() }
        })

        isAccessibilityStale = Permissions.isAccessibilityStale(isTrusted: hasAccessibility)
        log.notice("Start, Mikrofon: \(self.hasMicrophone, privacy: .public), Bedienungshilfen: \(self.hasAccessibility, privacy: .public)")
        if hasAccessibility { hotkey.start() } else { waitForAccessibility() }
        askForMissingPermissions()
    }

    /// Was vor dem Cursor steht. Verrät die App es nicht, nimmt Wad das Ende seines letzten Diktats, aber nur,
    /// wenn seitdem in derselben App weder getippt noch geklickt wurde: Dann steht der Cursor noch genau dahinter.
    /// Wad fragt dafür nur ab, wie lange der letzte Tastendruck und Klick her sind, nie welche Taste (SPEC 2.1).
    private func characterBeforeCursor() -> Character? {
        let context = SelectedText.contextBeforeCursor()
        // Nur die Art, nie das Zeichen selbst.
        log.notice("Vor dem Cursor: \(context == .atStart ? "Anfang" : context == .unknown ? "unbekannt" : "Zeichen", privacy: .public)")
        switch context {
        case .atStart: return nil
        case .character(let character): return character
        case .unknown:
            guard let lastPaste, lastPaste.app == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
            let elapsed = ProcessInfo.processInfo.systemUptime - lastPaste.at
            // Kleiner Spielraum: Wads eigenes Cmd+V kurz vor dem Merken zählt nicht als Tippen.
            let untouched = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown].allSatisfy {
                CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) >= elapsed - 0.2
            }
            return untouched ? lastPaste.character : nil
        }
    }

    /// Das erste Stück eines Meetings bekommt die Kopfzeile davor. Auf einem Zettel, auf dem schon etwas steht,
    /// mit einer Leerzeile Abstand.
    private func withMeetingHeader(_ text: String, dictation number: Int) -> String {
        guard number == meetingDictation, meetingHeader == nil, let start = meetingStart else { return text }
        let header = MeetingText.header(start: start, locale: L10n.shared.locale)
        meetingHeader = header
        let gap = preview.pageText.isEmpty ? "" : MeetingText.paragraphBreak
        return gap + header + MeetingText.paragraphBreak + text
    }

    /// Erst die Vokabeln, dann angesagte Satzzeichen, dann die Kleinschreibung: So gewinnt die Kleinschreibung immer.
    /// Im Meeting sagt niemand Satzzeichen an. Ein „Komma“ im Gespräch bleibt dort ein Wort.
    private func styled(_ text: String, dictation number: Int? = nil) -> String {
        var corrected = vocabulary.vocabulary.apply(to: text)
        let isMeeting = number != nil && number == meetingDictation
        if convertsSpokenPunctuation, !isMeeting { corrected = SpokenPunctuation.apply(to: corrected) }
        return isLowercase ? TextSpacing.lowercased(corrected) : corrected
    }

    /// Öffnet das Korrektur-Fenster mit dem markierten Text der vorderen App.
    /// Nach dem Speichern ersetzt Wad auch gleich das markierte falsche Wort im Text, aber nur diese
    /// eine Stelle. Dafür geht der Fokus zurück an die App, in der markiert war, und Wad fügt die
    /// richtige Schreibweise über die Markierung ein, wie ein Diktat, mit Rückgabe der Zwischenablage.
    func openCorrection() {
        let selection = SelectedText.current()
        let sourceApp = NSWorkspace.shared.frontmostApplication
        clipboardWatcher.skipCurrentChange()   // Wads kurze Kopie gehört nicht in den Verlauf
        correctionPanel.show(wrong: selection ?? "") { [weak self] entry, permanently in
            guard let self else { return }
            vocabulary.add(entry, permanently: permanently)
            guard selection != nil, let sourceApp, sourceApp != .current else { return }
            sourceApp.activate()
            // Kurz warten, bis die App wieder vorne ist und ihre Markierung zurück hat.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, NSWorkspace.shared.frontmostApplication == sourceApp else { return }
                inserter.insert(isLowercase ? TextSpacing.lowercased(entry.right) : entry.right)
            }
        }
    }

    /// Nacheinander und nie über einer Berechtigungsfrage: erst „Was ist neu“, dann beim allerersten Mal
    /// der Hinweis, dass man die Update-Prüfung einschalten kann. Fehlt eine Berechtigung, fragt macOS gerade danach, dann wartet beides bis zum
    /// nächsten Start (nach der Freigabe startet Wad ohnehin neu).
    private func introduceUpdates() {
        guard Permissions.hasMicrophone, Permissions.hasAccessibility else { return }
        guard showsWhatsNew else { return showUpdateInfo() }
        UserDefaults.standard.set(UpdateChecker.current.description, forKey: Self.lastSeenKey)
        updateWindows.showWhatsNew(title: { L10n.t("whatsNew.updated", UpdateChecker.current.description) }) { [weak self] in
            self?.showUpdateInfo()
        }
    }

    private func showUpdateInfo() {
        guard updates.needsInfo else { return }
        updateWindows.showUpdateInfo { [weak self] turnOn in
            guard let self else { return }
            updates.needsInfo = false
            if turnOn { checksForUpdates = true }
        }
    }

    /// Menü „Updates → Was ist neu …“.
    func openWhatsNew() {
        updateWindows.showWhatsNew(title: { L10n.t("whatsNew.title", UpdateChecker.current.description) })
    }

    /// Der Hinweis auf die neue Version, aus dem Menü oder nach einer Prüfung.
    func showUpdate(activate: Bool = true) {
        guard let release = availableUpdate else { return }
        updateWindows.showUpdate(release, activate: activate) { [weak self] in
            self?.updates.skipped = release.version
            self?.availableUpdate = nil
        }
    }

    /// Menü „Updates → Jetzt suchen …“. Man wartet gerade auf das Ergebnis, also kommt es sichtbar als
    /// kleines Systemfenster, nicht nur als Zeile im geschlossenen Menü. Eine neue Version öffnet ihr Fenster.
    func checkForUpdatesNow() {
        updates.checkNow { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let release?):
                availableUpdate = release
                showUpdate()
            case .success(nil):
                Self.tell(L10n.t("update.none.title"), L10n.t("update.none.text", UpdateChecker.current.description))
            case .failure:
                Self.tell(L10n.t("update.noConnection.title"), L10n.t("update.noConnection.text"))
            }
        }
    }

    private static func tell(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: L10n.t("common.ok"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    func openShortcutsPanel() {
        shortcutsPanel.show(manager: windowManager)
    }

    /// Standard: Wad startet bei der Anmeldung (Linus' Entscheidung vom 19.10.2026). Eingerichtet wird
    /// das genau einmal, und nur, wenn Wad im Programme-Ordner liegt. Aus der DMG oder einem
    /// Testordner heraus würde macOS sich sonst den falschen Ort merken. Wer es abschaltet, bleibt dabei.
    private func enableLoginItemOnFirstLaunch() {
        let key = "Anmeldeobjekt eingerichtet"
        guard !UserDefaults.standard.bool(forKey: key),
              Bundle.main.bundlePath.hasPrefix("/Applications/") else { return }
        UserDefaults.standard.set(true, forKey: key)
        launchesAtLogin = true
    }

    /// Meldet Wad bei macOS als Anmeldeobjekt an oder ab. macOS startet Wad dann selbst nach der
    /// Anmeldung, genau einmal, wie jede andere App in dieser Liste. Kein eigener Hilfsprozess.
    private func updateLoginItem() {
        let service = SMAppService.mainApp
        do {
            if launchesAtLogin, service.status != .enabled {
                try service.register()
            } else if !launchesAtLogin, service.status == .enabled {
                try service.unregister()
            }
        } catch {
            log.error("Anmeldeobjekt: \(error.localizedDescription, privacy: .public)")
            show(notice: L10n.t("notice.loginItemFailed"))
        }
        if service.status == .requiresApproval {
            show(notice: L10n.t("notice.allowLoginItem"))
            SMAppService.openSystemSettingsLoginItems()
        }
        let enabled = service.status == .enabled
        if launchesAtLogin != enabled { launchesAtLogin = enabled }
    }

    /// Öffnet das Fenster „Vokabeln“.
    func openVocabulary() {
        vocabularyWindow.show(store: vocabulary) { [weak self] in self?.revealVocabularyFile() }
    }

    /// Zeigt die Vokabelliste im Finder, markiert, damit man sie sofort öffnen oder weitergeben kann.
    func revealVocabularyFile() {
        vocabulary.createFileIfNeeded()
        NSWorkspace.shared.activateFileViewerSelecting([vocabulary.fileURL])
    }

    /// Legt einen fertigen Auftrag für ChatGPT, Claude & Co. in die Zwischenablage.
    func copyVocabularyPrompt() {
        copyToClipboard(L10n.t("vocabulary.prompt"))
        show(notice: L10n.t("notice.templateCopied"))
    }

    /// Zeigt einen Hinweis oben im Menü und als Ausrufezeichen am Symbol, für acht Sekunden.
    private func show(notice text: String) {
        notice = text
        noticeTimer?.invalidate()
        noticeTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            self?.notice = nil
        }
    }

    /// Der Hinweis bleibt oben im Menü und als „!“ am Symbol, bis man das Menü öffnet.
    private func keepNotice() {
        noticeTimer?.invalidate()
        noticeTimer = nil
        guard menuObserver == nil else { return }
        menuObserver = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil,
                                                              queue: .main) { [weak self] _ in
            guard let self, let observer = menuObserver else { return }
            NotificationCenter.default.removeObserver(observer)
            menuObserver = nil
            // Erst nach dem Öffnen weg, damit man ihn im offenen Menü noch liest.
            show(notice: notice ?? "")
        }
    }

    /// Legt einen Eintrag aus einem Verlauf wieder in die Zwischenablage.
    func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func applyInsertMode() {
        dictation.mode = insertMode.isLive ? .live : .atEnd
        dictation.deliversDrafts = insertMode == .clipboardPreview
    }

    /// Modi „Nur in die Zwischenablage“ und „mit Vorschau“: Der Text bleibt dort, der alte Inhalt ist bewusst weg.
    /// Ein normaler Eintrag, nicht „vorübergehend“. In Wads eigenem Zwischenablage-Verlauf erscheint
    /// er nicht noch einmal, weil er schon unter „Letzte Diktate“ steht.
    private func keepInClipboard(_ text: String) {
        copyToClipboard(text)
        clipboardWatcher.skipCurrentChange()
    }

    /// Ein ausgeschalteter Verlauf wird geleert, und die Zwischenablage liest Wad dann gar nicht mehr.
    private func applyHistorySettings() {
        if !keepsDictations { dictations.clear() }
        preview.history = keepsDictations ? dictations.entries : []
        if keepsClipboard {
            clipboardWatcher.start()
        } else {
            clipboardWatcher.stop()
            clipboard.clear()
        }
    }

    func clearDictations() {
        dictations.clear()
    }

    func clearClipboardHistory() {
        clipboard.clear()
    }

    /// Fragt nacheinander statt gleichzeitig, damit nie zwei Systemdialoge übereinander liegen.
    /// War der Neustart für ein neu eingerichtetes Recht, kommt danach wieder „Wad prüfen“, beim Mikrofon gleich mit Test.
    private func askForMissingPermissions() {
        Permissions.requestMicrophone { [weak self] granted in
            guard let self else { return }
            hasMicrophone = granted
            // Hängt das Recht, hilft keine neue Frage, nur ein frischer Eintrag. Wad erklärt das und wartet auf den Knopf.
            if isAccessibilityStale {
                helpWindow.showAlert(L10n.t("accessibility.stale.text"), fixTitle: L10n.t("menu.renewAccessibility")) {
                    [weak self] in self?.renewAccessibility()
                }
            } else if !hasAccessibility {
                Permissions.requestAccessibility()
            }
            if let service = UserDefaults.standard.string(forKey: Self.helpAfterRelaunchKey) {
                UserDefaults.standard.removeObject(forKey: Self.helpAfterRelaunchKey)
                openHelp(test: granted && service == Permissions.Service.microphone.rawValue)
            }
        }
    }

    /// Menü „Hilfe …“: das Fenster „Wad prüfen“.
    func openHelp() {
        openHelp(test: false)
    }

    private func openHelp(test: Bool) {
        helpWindow.show(actions: helpActions, test: test)
    }

    /// „Vom Mikrofon „…“ kommt kein Ton.“
    var silenceText: String {
        AudioDevices.defaultInput.map { L10n.t("silence.text", $0.name) } ?? L10n.t("error.noMicrophone")
    }

    private var helpActions: HelpActions {
        HelpActions(
            testMicrophone: { [weak self] duration, completion in
                guard let self, Permissions.hasMicrophone else { return completion(nil) }
                dictation.testMicrophone(duration: duration) { [weak self] peak in
                    guard let self else { return }
                    isMicrophoneSilent = dictation.isMicrophoneSilent
                    completion(peak)
                }
            },
            cancelTest: { [weak self] in
                guard let self, dictation.isMicrophoneTest else { return }
                dictation.cancel(reason: "Mikrofontest abgebrochen")
            },
            microphoneLevel: { [weak self] in self?.dictation.microphoneLevel ?? 0 },
            hasMicrophonePermission: { Permissions.hasMicrophone },
            hasAccessibility: { Permissions.hasAccessibility },
            isAccessibilityStale: { [weak self] in self?.isAccessibilityStale ?? false },
            isModelReady: { [weak self] in self?.isTranscriberReady },
            isMicrophoneSilent: { [weak self] in self?.isMicrophoneSilent ?? false },
            resetPermission: { [weak self] service in self?.resetPermission(service) ?? false })
    }

    /// „Recht neu einrichten“: Wads eigenen Eintrag löschen und neu fragen. Beim Mikrofon fragt macOS erst einen
    /// neuen Prozess, deshalb startet Wad neu. Bei den Bedienungshilfen öffnet Wad die Systemeinstellungen,
    /// nach dem Einschalten startet es wie immer selbst neu. Klappt das Löschen nicht, bleiben die Systemeinstellungen.
    /// - Parameter reopenHelp: nach dem Neustart wieder „Wad prüfen“ zeigen, wenn es von dort kam.
    @discardableResult
    private func resetPermission(_ service: Permissions.Service, reopenHelp: Bool = true) -> Bool {
        let didReset = Permissions.reset(service)
        if reopenHelp, didReset || service == .accessibility {
            UserDefaults.standard.set(service.rawValue, forKey: Self.helpAfterRelaunchKey)
        }
        switch service {
        case .microphone where didReset: Permissions.relaunch()
        case .microphone: Permissions.openMicrophoneSettings()
        case .accessibility: Permissions.openAccessibilitySettings()
        }
        return didReset
    }

    /// „Bedienungshilfen neu einrichten …“ aus dem Menü oder dem Hinweis beim Start: derselbe Weg wie in „Wad prüfen“.
    /// Nach dem Einschalten startet Wad wie immer selbst neu.
    func renewAccessibility() {
        resetPermission(.accessibility, reopenHelp: false)
    }

    /// Ohne Mikrofon sagt Wad das ehrlich, einmal pro Start auch als kleines Fenster, sonst oben im Menü.
    private func tellNoMicrophone() {
        show(notice: L10n.t("error.noMicrophone"))
        NSSound(named: "Basso")?.play()
        guard !hasToldNoMicrophone else { return }
        hasToldNoMicrophone = true
        helpWindow.showAlert(L10n.t("error.noMicrophone"), onFix: nil)
    }

    private func keyChanged(_ isPressed: Bool, isAlone: Bool) {
        guard isPressed else {
            dictation.keyReleased(isAlone: isAlone)
            return
        }
        // Ein Druck beendet freies Diktieren immer, auch wenn sonst gerade nichts starten dürfte.
        guard isHandsFreeRecording || canStartRecording() else { return }
        dictation.keyPressed(isAlone: isAlone)
    }

    /// Knopf „Diktat fortsetzen“ im Vorschau-Fenster: freies Diktieren, das ans Ende des Zettels schreibt.
    /// Nach einem Meeting geht es als Meeting weiter.
    private func continueInPreview() {
        guard dictationState != .recording, canStartRecording() else { return }
        preview.appendsAtEnd = true
        if preview.isMeetingPage { requestMeeting(appendsAtEnd: true) } else { dictation.startHandsFree() }
        preview.appendsAtEnd = false
    }

    /// Menü: Meeting mitschreiben oder beenden.
    func toggleMeeting() {
        if isMeetingRecording {
            dictation.stopRecording(reason: "Meeting beendet")
        } else {
            requestMeeting()
        }
    }

    /// Fragt, wie lange das Meeting höchstens dauert, und startet es dann. Jedes Mal neu und ab Werk eine Stunde,
    /// nie ein gemerkter Wert: Stunden nimmt Wad nur auf, wenn man sie für genau dieses Meeting gewählt hat.
    /// Erst nachdem das Menü zu ist, damit die Frage nicht hinter ihm hängt.
    private func requestMeeting(appendsAtEnd: Bool = false) {
        guard dictationState != .recording, canStartRecording() else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let choice = MeetingDurationDialog.ask(), dictationState != .recording else { return }
            preview.appendsAtEnd = appendsAtEnd
            dictation.startMeeting(duration: choice.hours * 3600, twoPeople: choice.twoPeople)
            preview.appendsAtEnd = false
        }
    }

    /// Menü „Wad beenden“. Läuft ein Meeting, fragt Wad erst nach: Beenden würfe sonst alles weg, was noch
    /// nicht umgewandelt ist. Bestätigt, wird das Meeting zu Ende umgewandelt, der Text liegt in der
    /// Zwischenablage, und erst dann beendet sich Wad. Wird gerade noch ein Rest umgewandelt, wartet Wad
    /// darauf, aber höchstens eine Minute.
    func quit() {
        if dictationState == .processing { return quitWhenIdle() }
        guard isMeetingRecording else { return NSApplication.shared.terminate(nil) }
        let alert = NSAlert()
        alert.messageText = L10n.t("quit.meeting.title")
        alert.informativeText = L10n.t("quit.meeting.text")
        alert.addButton(withTitle: L10n.t("quit.meeting.confirm"))
        alert.addButton(withTitle: L10n.t("common.cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn, isMeetingRecording else { return }
        dictation.stopRecording(reason: "Wad wird beendet")
        quitWhenIdle()
    }

    private func quitWhenIdle() {
        quitsWhenIdle = true
        if dictationState == .idle { return NSApplication.shared.terminate(nil) }
        Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { _ in NSApplication.shared.terminate(nil) }
    }

    /// Menü: freies Diktieren starten oder beenden.
    func toggleHandsFree() {
        if isHandsFreeRecording {
            dictation.stopHandsFree()
        } else if dictationState != .recording, canStartRecording() {
            dictation.startHandsFree()
        }
    }

    /// Prüft alles, was vor einer Aufnahme stimmen muss, und sagt sonst klar, was fehlt.
    private func canStartRecording() -> Bool {
        guard isEnabled else { return false }
        // Das Mikrofon-Recht kann jederzeit in den Systemeinstellungen entzogen werden.
        hasMicrophone = Permissions.hasMicrophone
        guard hasMicrophone else {
            show(notice: L10n.t("notice.noMicrophone"))
            return false
        }
        guard AudioDevices.defaultInput != nil else {
            tellNoMicrophone()
            return false
        }
        // Lädt das Modell noch, darf trotzdem diktiert werden: Die Umwandlung wartet einfach dahinter.
        guard isTranscriberReady != false else {
            show(notice: L10n.t("menu.speechUnavailable"))
            return false
        }
        notice = nil
        return true
    }

    /// Hält während einer Aufnahme Bildschirm und Mac wach. Wer nur spricht und eine Sondertaste hält,
    /// tippt und klickt nicht. Ohne diese Anmeldung ging der Bildschirm bei langen Diktaten nach der
    /// eingestellten Ruhezeit aus, und das hat die Aufnahme abgebrochen.
    private func keepAwake(_ awake: Bool) {
        if awake, awakeActivity == nil {
            awakeActivity = ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Wad nimmt ein Diktat auf")
        } else if !awake, let activity = awakeActivity {
            ProcessInfo.processInfo.endActivity(activity)
            awakeActivity = nil
        }
    }

    /// Solange die Freigabe fehlt, prüft Wad jede Sekunde nach, weil macOS eine neue Freigabe
    /// nicht zuverlässig meldet. Die Abfrage endet, sobald die Freigabe da ist.
    private func waitForAccessibility() {
        accessibilityTimer?.invalidate()
        accessibilityTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.refreshAccessibility()
        }
        accessibilityTimer?.tolerance = 0.5
    }

    /// Reagiert nur, wenn sich die Freigabe gegenüber dem bekannten Stand geändert hat.
    private func refreshAccessibility() {
        let isTrusted = Permissions.hasAccessibility
        guard isTrusted != hasAccessibility else { return }
        log.notice("Bedienungshilfen geändert: \(isTrusted, privacy: .public)")
        hasAccessibility = isTrusted
        isAccessibilityStale = Permissions.isAccessibilityStale(isTrusted: isTrusted)
        if isTrusted {
            accessibilityTimer?.invalidate()
            // Beobachtet: Tasten-Beobachter liefern erst in einem Prozess Ereignisse, der beim Start
            // schon freigegeben war. Deshalb startet Wad nach der Freigabe einmal selbst neu.
            Permissions.relaunch()
        } else {
            hotkey.stop()
            dictation.stopUnexpectedly(reason: L10n.t("reason.accessibilityRevoked"), insert: false)
            waitForAccessibility()
        }
    }
}

/// Das letzte Zeichen, das Wad eingefügt hat, in welche App und wann (Sekunden seit dem Systemstart).
struct PasteMark {
    let character: Character
    let app: pid_t?
    let at: TimeInterval
}

/// Die Frage vor jedem Meeting: Wie lange dauert es ungefähr? In halben Stunden, ab einer halben Stunde, nach oben
/// offen. Wer zehn Stunden wählt, bekommt zehn Stunden, aber eben nur für dieses eine Meeting.
enum MeetingDurationDialog {
    static let defaultHours = 1.0

    /// Die gewählte Dauer in Stunden und ob zu zweit, `nil` bei „Abbrechen“. Beides ist jedes Mal neu
    /// voreingestellt: eine Stunde, ein Sprecher.
    static func ask() -> (hours: Double, twoPeople: Bool)? {
        let alert = NSAlert()
        alert.messageText = L10n.t("meeting.duration.title")
        alert.informativeText = L10n.t("meeting.duration.text")
        alert.addButton(withTitle: L10n.t("meeting.duration.start"))
        alert.addButton(withTitle: L10n.t("common.cancel"))

        let formatter = NumberFormatter()
        formatter.locale = L10n.shared.locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 1
        formatter.minimum = NSNumber(value: DictationController.shortestMeeting / 3600)
        let field = NSTextField()
        field.formatter = formatter
        field.alignment = .right
        field.doubleValue = defaultHours
        field.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let unit = NSTextField(labelWithString: "")
        let stepper = HoursStepper(field: field, unit: unit)
        let row = NSStackView(views: [field, stepper, unit])
        row.spacing = 4

        // Wie in den Systemeinstellungen: Der Hinweis steht unter dem Titel des Kästchens, nicht unter dem Kästchen.
        let twoPeople = NSButton(checkboxWithTitle: L10n.t("meeting.twoPeople"), target: nil, action: nil)
        twoPeople.state = .off
        twoPeople.sizeToFit()
        let indent = (twoPeople.cell as? NSButtonCell)?.titleRect(forBounds: twoPeople.bounds).minX ?? 20
        let width: CGFloat = 260
        let hint = NSTextField(wrappingLabelWithString: L10n.t("meeting.twoPeople.hint"))
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        hint.preferredMaxLayoutWidth = width - indent
        let indented = NSStackView(views: [hint])
        indented.edgeInsets = NSEdgeInsets(top: 0, left: indent, bottom: 0, right: 0)

        let column = NSStackView(views: [row, twoPeople, indented])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 4
        column.setCustomSpacing(14, after: row)
        column.frame = NSRect(x: 0, y: 0, width: width, height: column.fittingSize.height)
        alert.accessoryView = column
        alert.window.initialFirstResponder = field

        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        // Unlesbare Eingabe: lieber die Voreinstellung als gar nichts oder etwas Unerwartetes.
        let hours = field.doubleValue
        return (hours > 0 ? max(hours, DictationController.shortestMeeting / 3600) : defaultHours, twoPeople.state == .on)
    }

    /// Pfeile neben dem Feld, in halben Stunden. Hält auch die Einheit dahinter passend: „1 Stunde“, „1,5 Stunden“.
    private final class HoursStepper: NSStepper {
        private weak var field: NSTextField?
        private weak var unit: NSTextField?

        init(field: NSTextField, unit: NSTextField) {
            self.field = field
            self.unit = unit
            super.init(frame: .zero)
            minValue = DictationController.shortestMeeting / 3600
            maxValue = 999
            increment = 0.5
            valueWraps = false
            doubleValue = field.doubleValue
            target = self
            action = #selector(stepped)
            NotificationCenter.default.addObserver(self, selector: #selector(typed),
                                                   name: NSControl.textDidChangeNotification, object: field)
            updateUnit()
        }

        required init?(coder: NSCoder) { nil }

        @objc private func stepped() {
            field?.doubleValue = doubleValue
            updateUnit()
        }

        @objc private func typed() {
            if let field, field.doubleValue > 0 { doubleValue = field.doubleValue }
            updateUnit()
        }

        private func updateUnit() {
            unit?.stringValue = L10n.t(doubleValue == 1 ? "meeting.duration.hour" : "meeting.duration.hours")
        }
    }
}
