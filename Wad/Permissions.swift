// Permissions.swift
// Prüft und erfragt Wads zwei Berechtigungen, Mikrofon und Bedienungshilfen (SPEC 2.7),
// und öffnet die jeweils passende Systemeinstellung.

import AppKit
import ApplicationServices
import AVFoundation

enum Permissions {
    static var hasMicrophone: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    /// Fragt einmalig nach dem Mikrofon. Hat der Nutzer schon entschieden, kommt sofort die Antwort.
    static func requestMicrophone(completion: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async { completion(granted) }
        }
    }

    static func openMicrophoneSettings() {
        // Hat der Nutzer noch nie entschieden, steht Wad gar nicht in der Liste: dann erst fragen.
        guard AVCaptureDevice.authorizationStatus(for: .audio) != .notDetermined else {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            return
        }
        let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Microphone")!
        NSWorkspace.shared.open(url)
    }

    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    /// Merkt sich, dass Wad die Bedienungshilfen schon einmal hatte. Ein einzelner Ja-Wert, nie mehr.
    static let wasTrustedKey = "Bedienungshilfen einmal erteilt"

    /// Hängt das Recht? macOS bindet es an Wads Signatur. Passt die nicht mehr zum Eintrag, etwa nach einem Wechsel
    /// zwischen Test- und fertiger Version, steht Wad in den Systemeinstellungen weiter auf „an“, aber es wirkt nicht.
    /// Daran erkennbar: Wad war schon einmal freigegeben und ist es jetzt nicht. Test- und fertige Version haben
    /// eigene Bundle-IDs und damit eigene Einstellungen, sie verwechseln sich hier also nicht.
    static func isAccessibilityStale(isTrusted: Bool, defaults: UserDefaults = .standard) -> Bool {
        if isTrusted { defaults.set(true, forKey: wasTrustedKey) }
        return !isTrusted && defaults.bool(forKey: wasTrustedKey)
    }

    /// Zeigt den Systemdialog, der zur Freigabe in den Bedienungshilfen führt. Macht nichts, wenn sie schon erteilt ist.
    static func requestAccessibility() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        // Die Anfrage trägt Wad in die Liste ein, sonst gäbe es dort nichts einzuschalten.
        requestAccessibility()
        let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    /// Die zwei Rechte, wie Apples `tccutil` sie nennt.
    enum Service: String {
        case microphone = "Microphone"
        case accessibility = "Accessibility"
    }

    /// Löscht Wads eigenen Eintrag für dieses Recht, damit macOS neu fragt. Hilft, wenn das Recht zwar erteilt
    /// aussieht, aber nicht mehr wirkt, etwa nach einem Update. Nur für Wad selbst, nie für andere Apps, und ohne
    /// Administrator-Passwort. Der einzige fremde Prozess, den Wad je startet, und nur auf Knopfdruck.
    /// - Returns: `false`, wenn macOS es ablehnte.
    static func reset(_ service: Service) -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let tccutil = Process()
        tccutil.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        tccutil.arguments = ["reset", service.rawValue, bundleID]
        tccutil.standardOutput = FileHandle.nullDevice
        tccutil.standardError = FileHandle.nullDevice
        do {
            try tccutil.run()
        } catch {
            log.error("tccutil ließ sich nicht starten: \(error.localizedDescription, privacy: .public)")
            return false
        }
        tccutil.waitUntilExit()
        log.notice("Recht \(service.rawValue, privacy: .public) zurückgesetzt: \(tccutil.terminationStatus == 0, privacy: .public)")
        return tccutil.terminationStatus == 0
    }

    /// Startet Wad als neuen Prozess und beendet den alten, sobald der neue läuft.
    /// Schlägt der Start fehl, bleibt der alte Prozess bestehen.
    static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            guard error == nil else {
                log.error("Neustart fehlgeschlagen: \(error!.localizedDescription, privacy: .public)")
                return
            }
            DispatchQueue.main.async { NSApplication.shared.terminate(nil) }
        }
    }

    /// Ruft `handler` auf, sobald sich Bedienungshilfen-Rechte im System ändern.
    /// macOS meldet das über eine systemweite, nicht offiziell dokumentierte Mitteilung. Der neue Wert
    /// steht erst kurz danach fest, deshalb wird mit einer halben Sekunde Verzögerung nachgeprüft.
    static func observeAccessibilityChanges(_ handler: @escaping () -> Void) -> NSObjectProtocol {
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: handler)
        }
    }
}
