// WadMain.swift
// Startpunkt von Wad. Die App enthält Code für Apple-Chips und für Intel („Universal“). Der
// Intel-Teil macht nur eines: einen verständlichen Hinweis zeigen und sich beenden. Mikrofon,
// Taste und Modell werden dort nie angefasst (SPEC 2.8).

import AppKit

@main
enum WadMain {
    static func main() {
        _ = L10n.shared     // zuerst: Die Menüsprache entscheidet sich, bevor Wad irgendeine Einstellung anlegt
        #if arch(x86_64)
        showIntelNotice()
        #else
        if MoveToApplications.offerIfNeeded() { return }
        // whisper.cpp hält den Grafikspeicher des Modells sonst mit einem eigenen Faden „wach“, der alle 5 ms aufwacht,
        // auch wenn Wad stundenlang nichts tut: gemessen 0,6 % Rechenzeit und rund 180 Aufwecker pro Sekunde im Leerlauf.
        // Ohne ihn sind es 0,005 % und einer pro Sekunde, dafür dauert ein Stück Umwandlung etwa 20 ms länger.
        // Muss vor dem Laden des Modells stehen und vor dem ersten weiteren Faden, deshalb hier.
        setenv("GGML_METAL_NO_RESIDENCY", "1", 1)
        WadApp.main()
        #endif
    }
}

#if arch(x86_64)
private func showIntelNotice() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let alert = NSAlert()
    alert.messageText = L10n.t("intel.title")
    // Auch ein M-Mac landet hier, wenn Wad über Rosetta geöffnet wurde. Dann hilft ein Haken.
    if isRunningUnderRosetta {
        alert.informativeText = L10n.t("intel.rosetta")
    } else {
        alert.informativeText = L10n.t("intel.unsupported")
    }
    alert.addButton(withTitle: L10n.t("common.ok"))
    app.activate(ignoringOtherApps: true)
    alert.runModal()
}

private var isRunningUnderRosetta: Bool {
    var translated: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0) == 0 && translated == 1
}
#endif
