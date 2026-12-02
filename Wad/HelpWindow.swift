// HelpWindow.swift
// Das Fenster „Wad prüfen“ (Menü „Hilfe …“): vier Zeilen, je ✓ oder ein gelber Punkt mit genau einem Knopf,
// der das Problem behebt. Dazu der kleine Hinweis, wenn vom Mikrofon nur Stille kommt (SilenceWatch).
// Das Fenster nimmt nur auf, wenn man „Testen“ drückt oder ein anderes Mikrofon wählt, und hält keinen
// Takt am Laufen, sobald es zu ist.

import CoreAudio
import SwiftUI

/// Was das Fenster von Wad braucht. AppModel liefert es.
struct HelpActions {
    var testMicrophone: (_ duration: TimeInterval, _ completion: @escaping (_ peak: Float?) -> Void) -> Void
    var cancelTest: () -> Void
    var microphoneLevel: () -> Float
    var hasMicrophonePermission: () -> Bool
    var hasAccessibility: () -> Bool
    /// Steht Wad in den Systemeinstellungen auf „an“, ohne dass es wirkt?
    var isAccessibilityStale: () -> Bool
    var isModelReady: () -> Bool?
    var isMicrophoneSilent: () -> Bool
    /// Setzt Wads eigenes Recht zurück und fragt neu. `false`: Das ging nicht, nur die Systemeinstellungen sind offen.
    var resetPermission: (_ service: Permissions.Service) -> Bool
}

final class HelpWindow {
    private var window: NSWindow?
    private var check: HelpCheck?
    private var delegate: WindowDelegate?
    private var alert: NSPanel?

    /// Die Menüsprache hat gewechselt. Den Inhalt zeichnet SwiftUI von selbst neu, nur den Titel nicht.
    func refreshTitle() {
        window?.title = L10n.t("help.window")
        alert?.title = L10n.t("silence.window")
    }

    /// - Parameter test: gleich nach dem Öffnen das Mikrofon testen, etwa nach einem Neustart für ein neues Recht.
    func show(actions: HelpActions, test: Bool = false) {
        alert?.close()
        NSApp.activate(ignoringOtherApps: true)
        if let window, let check {
            check.refresh()
            window.makeKeyAndOrderFront(nil)
            if test { check.test() }
            return
        }
        let check = HelpCheck(actions: actions)
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = L10n.t("help.window")
        window.isReleasedWhenClosed = false
        let delegate = WindowDelegate(
            onKey: { [weak check] in check?.refresh() },
            onClose: { [weak self] in
                // Kein Test, kein Pegel, kein Takt läuft weiter, wenn das Fenster zu ist.
                self?.check?.stop()
                self?.check = nil
                self?.window = nil
                self?.delegate = nil
            })
        window.delegate = delegate
        let hosting = NSHostingController(rootView: HelpView(check: check))
        hosting.sizingOptions = .preferredContentSize
        window.contentViewController = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        self.check = check
        self.delegate = delegate
        if test { check.test() }
    }

    /// Der kleine Hinweis nach drei stummen Aufnahmen, oder wenn der Mac gar kein Mikrofon hat. Er nimmt der App,
    /// in der man gerade schreibt, nicht den Fokus.
    /// - Parameter onFix: `nil` heißt: Es gibt nichts zu beheben, nur „OK“.
    /// - Parameter fixTitle: Aufschrift des Knopfs, der behebt. Ab Werk „Beheben …“.
    func showAlert(_ text: String, fixTitle: String = L10n.t("silence.fix"), onFix: (() -> Void)?) {
        alert?.close()
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = L10n.t("silence.window")
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        let close: () -> Void = { [weak panel] in panel?.close() }
        let hosting = NSHostingController(rootView: AlertView(text: text, fixTitle: fixTitle,
                                                              fix: onFix.map { fix in { close(); fix() } }, close: close))
        hosting.sizingOptions = .preferredContentSize
        panel.contentViewController = hosting
        panel.center()
        panel.orderFrontRegardless()
        alert = panel
    }
}

/// Meldet Fokus und Schließen des Fensters, egal ob per Knopf oder über das rote X.
private final class WindowDelegate: NSObject, NSWindowDelegate {
    private let onKey: () -> Void
    private var onClose: (() -> Void)?

    init(onKey: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.onKey = onKey
        self.onClose = onClose
    }

    /// Zurück aus den Systemeinstellungen: Die Zeilen zeigen gleich den neuen Stand.
    func windowDidBecomeKey(_ notification: Notification) { onKey() }

    func windowWillClose(_ notification: Notification) {
        onClose?()
        onClose = nil
    }
}

/// Der Stand der vier Prüfungen.
final class HelpCheck: ObservableObject {
    enum MicrophoneResult: Equatable {
        case untested, testing, sound, quiet, silent
    }

    /// So lange nimmt „Testen“ auf, dann ist sicher Schluss.
    static let testDuration: TimeInterval = 5
    /// Darunter gilt Ton als sehr leise: etwa −40 dB. Sprache am eingebauten Mikrofon liegt deutlich darüber.
    static let quietPeak: Float = 0.01

    @Published private(set) var device = AudioDevices.defaultInput
    @Published private(set) var microphone = MicrophoneResult.untested
    @Published private(set) var level: Float = 0
    @Published private(set) var hasMicrophonePermission = false
    @Published private(set) var hasAccessibility = false
    @Published private(set) var isAccessibilityStale = false
    @Published private(set) var isModelReady: Bool?
    /// Lässt sich die Lautstärke des Mikrofons hochdrehen, weil sie auf null steht oder stummgeschaltet ist?
    @Published private(set) var isTurnedDown = false
    /// Der ehrliche nächste Schritt, wenn eine Behebung nicht gereicht hat.
    @Published private(set) var microphoneNote: String?
    @Published private(set) var permissionNote: String?
    @Published private(set) var accessibilityNote: String?
    @Published var showsDevices = false

    private let actions: HelpActions
    private var meter: Timer?
    /// Läuft gerade eine Behebung, deren Test zeigen soll, ob sie gewirkt hat?
    private var isRetest = false

    init(actions: HelpActions) {
        self.actions = actions
        // Kam zuletzt nur Stille, zeigt die Zeile das gleich, mit dem passenden Knopf.
        if actions.isMicrophoneSilent() { microphone = .silent }
        refresh()
    }

    func refresh() {
        if microphone != .testing { device = AudioDevices.defaultInput }
        isTurnedDown = device.map(AudioDevices.isTurnedDown) ?? false
        hasMicrophonePermission = actions.hasMicrophonePermission()
        hasAccessibility = actions.hasAccessibility()
        isAccessibilityStale = actions.isAccessibilityStale()
        isModelReady = actions.isModelReady()
    }

    // MARK: Zeilen

    var microphoneIsOK: Bool { device != nil && (microphone == .sound || microphone == .untested || microphone == .testing) }
    /// Das Recht ist erteilt, aber vom Mikrofon kommt genau nichts, obwohl die Lautstärke stimmt: Dann hängt es wohl.
    var permissionIsStale: Bool { hasMicrophonePermission && microphone == .silent && !isTurnedDown }
    var permissionIsOK: Bool { hasMicrophonePermission && !permissionIsStale }

    // MARK: Behebungen

    func test() {
        guard microphone != .testing, device != nil else { return }
        microphone = .testing
        level = 0
        actions.testMicrophone(Self.testDuration) { [weak self] peak in self?.finishTest(peak) }
        guard microphone == .testing else { return }
        let meter = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            level = actions.microphoneLevel()
        }
        RunLoop.main.add(meter, forMode: .common)
        self.meter = meter
    }

    /// „Lauter stellen“: Lautstärke von null auf 75 %, Stummschaltung aus, dann gleich nachtesten.
    func turnUp() {
        guard let device else { return }
        AudioDevices.turnUp(device)
        retest()
    }

    /// „Anderes Mikrofon …“: macht das gewählte Gerät zum Standard von macOS und testet es gleich.
    func choose(_ chosen: InputDevice) {
        showsDevices = false
        guard AudioDevices.makeDefault(chosen) else {
            microphoneNote = L10n.t("help.microphone.notChanged")
            return
        }
        log.notice("Anderes Mikrofon gewählt")
        device = chosen
        retest()
    }

    func resetPermission(_ service: Permissions.Service) {
        let didReset = actions.resetPermission(service)
        let note = L10n.t(didReset ? "help.permission.resetDone" : "help.permission.openSettings")
        switch service {
        case .microphone: permissionNote = note
        case .accessibility: accessibilityNote = note
        }
    }

    func openDownloadPage() {
        NSWorkspace.shared.open(UpdateChecker.downloadPage)
    }

    /// Fenster zu: Test abbrechen, Pegel und Takt anhalten.
    func stop() {
        showsDevices = false
        stopMeter()
        if microphone == .testing { actions.cancelTest() }
    }

    /// Kurzer Text für jemanden, der hilft. Nie Diktate, Vokabeln, Verläufe oder Ton.
    var report: String {
        let lines = [
            "Wad \(UpdateChecker.current.description) (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Mac: \(Self.modelIdentifier)",
            "\(L10n.t("help.microphone")): \(device?.name ?? "–")",
            "\(L10n.t("help.microphone.test")): \(microphoneText)",
            "\(L10n.t("help.permission")): \(permissionIsOK ? "✓" : permissionText)",
            "\(L10n.t("help.accessibility")): \(hasAccessibility ? "✓" : accessibilityText)",
            "\(L10n.t("help.model")): \(isModelReady == true ? "✓" : modelText)",
        ]
        return lines.joined(separator: "\n")
    }

    func copyReport() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
    }

    // MARK: Texte

    var microphoneText: String {
        guard device != nil else { return L10n.t("error.noMicrophone") }
        switch microphone {
        case .untested: return L10n.t("help.microphone.untested")
        case .testing: return L10n.t("help.microphone.testing")
        case .sound: return L10n.t("help.microphone.sound")
        case .quiet: return L10n.t("help.microphone.quiet")
        case .silent: return L10n.t("help.microphone.silent")
        }
    }

    var permissionText: String {
        if !hasMicrophonePermission { return L10n.t("help.permission.missing") }
        return L10n.t(permissionIsStale ? "help.permission.stale" : "help.granted")
    }

    var accessibilityText: String {
        if hasAccessibility { return L10n.t("help.granted") }
        return L10n.t(isAccessibilityStale ? "help.accessibility.stale" : "help.accessibility.missing")
    }

    var modelText: String {
        switch isModelReady {
        case true?: L10n.t("help.model.ready")
        case false?: L10n.t("help.model.missing")
        case nil: L10n.t("help.model.loading")
        }
    }

    // MARK: Intern

    private func retest() {
        isRetest = true
        microphoneNote = nil
        microphone = .untested
        refresh()
        test()
    }

    private func finishTest(_ peak: Float?) {
        stopMeter()
        level = 0
        guard let peak else {
            microphone = .untested
            isRetest = false
            return
        }
        if peak < SilenceWatch.threshold {
            microphone = .silent
        } else if peak < Self.quietPeak {
            microphone = .quiet
        } else {
            microphone = .sound
        }
        // Hat die Behebung nicht gereicht, sagt die Zeile, was als Nächstes hilft.
        microphoneNote = isRetest && microphone != .sound ? L10n.t("help.microphone.stillSilent") : nil
        isRetest = false
        refresh()
    }

    private func stopMeter() {
        meter?.invalidate()
        meter = nil
    }

    private static var modelIdentifier: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var bytes = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &bytes, &size, nil, 0)
        return String(cString: bytes)
    }
}

// MARK: Ansicht

private struct HelpView: View {
    @ObservedObject var check: HelpCheck
    @ObservedObject private var l10n = L10n.shared
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            microphoneRow
            Divider()
            HelpRow(title: L10n.t("help.permission"), detail: check.permissionText, note: check.permissionNote,
                    isOK: check.permissionIsOK) {
                if !check.permissionIsOK {
                    Button(L10n.t("help.fix.permission")) { check.resetPermission(.microphone) }
                }
            }
            Divider()
            HelpRow(title: L10n.t("help.accessibility"), detail: check.accessibilityText, note: check.accessibilityNote,
                    isOK: check.hasAccessibility) {
                if !check.hasAccessibility {
                    Button(L10n.t("help.fix.permission")) { check.resetPermission(.accessibility) }
                }
            }
            Divider()
            HelpRow(title: L10n.t("help.model"), detail: check.modelText, note: nil, isOK: check.isModelReady ?? true,
                    isBusy: check.isModelReady == nil) {
                if check.isModelReady == false {
                    Button(L10n.t("help.fix.model"), action: check.openDownloadPage)
                }
            }
            HStack {
                Spacer()
                Button(L10n.t(isCopied ? "help.copied" : "help.copyReport")) {
                    check.copyReport()
                    isCopied = true
                }
            }
            .padding(.top, 16)
        }
        .padding(20)
        .frame(width: 460)
    }

    @ViewBuilder private var microphoneRow: some View {
        let isTesting = check.microphone == .testing
        HelpRow(title: L10n.t("help.microphone"),
                detail: check.device.map { "\($0.name) · \(check.microphoneText)" } ?? check.microphoneText,
                note: check.microphoneNote,
                isOK: check.microphoneIsOK, isBusy: isTesting, isUntested: check.microphone == .untested) {
            if check.device == nil {
                EmptyView()
            } else if isTesting {
                ProgressView(value: Double(LevelMeter.scale(check.level)))
                    .progressViewStyle(.linear)
                    .frame(width: 90)
            } else if check.microphoneIsOK {
                Button(L10n.t("help.microphone.testButton"), action: check.test)
            } else if check.isTurnedDown {
                Button(L10n.t("help.fix.louder"), action: check.turnUp)
            } else {
                Button(L10n.t("help.fix.otherMicrophone")) { check.showsDevices = true }
                    .popover(isPresented: $check.showsDevices, arrowEdge: .bottom) {
                        DeviceList(current: check.device, choose: check.choose)
                    }
            }
        }
    }
}

/// Eine Zeile: Zeichen, Titel, Stand darunter und rechts der eine Knopf.
private struct HelpRow<Accessory: View>: View {
    let title: String
    let detail: String
    let note: String?
    let isOK: Bool
    var isBusy = false
    var isUntested = false
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            symbol.frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                Text(verbatim: detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let note {
                    Text(verbatim: note)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            accessory()
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder private var symbol: some View {
        if isBusy {
            ProgressView().controlSize(.small)
        } else if isUntested {
            Image(systemName: "circle").foregroundStyle(.tertiary)
        } else if isOK {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            Image(systemName: "circle.fill").font(.system(size: 9)).foregroundStyle(.yellow)
        }
    }
}

/// Pegel in einer Anzeige, die dem Ohr folgt: −60 dB und leiser ganz links, 0 dB ganz rechts.
private enum LevelMeter {
    static func scale(_ peak: Float) -> Float {
        let decibels = 20 * log10(max(peak, 1e-6))
        return min(1, max(0, (decibels + 60) / 60))
    }
}

/// „Anderes Mikrofon …“: alle Eingänge mit ihrem Pegel. Gemessen wird nur, solange die Liste offen ist.
private struct DeviceList: View {
    let current: InputDevice?
    let choose: (InputDevice) -> Void
    @StateObject private var model = DeviceListModel()
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.t("help.devices.hint"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)
            ForEach(model.devices) { device in
                Button { choose(device) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark").opacity(device == current ? 1 : 0)
                        Text(verbatim: device.name)
                        Spacer(minLength: 12)
                        ProgressView(value: Double(LevelMeter.scale(model.levels[device.id] ?? 0)))
                            .progressViewStyle(.linear)
                            .frame(width: 80)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, 3)
            }
        }
        .padding(14)
        .frame(width: 340)
        .onAppear(perform: model.start)
        .onDisappear(perform: model.stop)
    }
}

private final class DeviceListModel: ObservableObject {
    @Published private(set) var devices: [InputDevice] = []
    @Published private(set) var levels: [AudioDeviceID: Float] = [:]
    private let meters = DeviceLevels()
    private var timer: Timer?

    func start() {
        devices = AudioDevices.inputs
        meters.start(devices)
        let started = Date()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            // Harte Grenze wie bei jeder Aufnahme: Danach ist das Mikrofon aus, die Liste bleibt wählbar.
            guard Date().timeIntervalSince(started) < DeviceLevels.maxDuration else { return stop() }
            levels = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, self.meters.takeLevel(of: $0)) })
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        meters.stop()
        levels = [:]
    }

    deinit { stop() }
}

/// Der kleine Hinweis: ein Satz, „Später“ und „Beheben …“, oder nur „OK“.
private struct AlertView: View {
    let text: String
    let fixTitle: String
    let fix: (() -> Void)?
    let close: () -> Void
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: text)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                if let fix {
                    Button(L10n.t("common.later"), action: close).keyboardShortcut(.cancelAction)
                    Button(fixTitle, action: fix).keyboardShortcut(.defaultAction)
                } else {
                    Button(L10n.t("common.ok"), action: close).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}
