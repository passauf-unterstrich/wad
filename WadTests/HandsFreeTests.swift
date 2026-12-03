// HandsFreeTests.swift
// Freies Diktieren seit 1.5.0: läuft, bis man es beendet. Nur ein sauberer Tipp auf die rechte ⌥ beendet es,
// nie ⌥ zusammen mit einer anderen Taste. Jede volle Stunde fragt Wad einmal nach, nach acht Stunden ist Schluss.
// Und ein Hinweis oben rechts kommt nur, wenn es wirklich zählt.

import XCTest

final class HandsFreeTests: XCTestCase {
    private var microphone: FakeMicrophone!
    private var keyIsDown = false
    private var clock = Date(timeIntervalSince1970: 0)
    private var controller: DictationController!
    private var banners: [String] = []
    private var checkIns: [TimeInterval] = []
    private var finished = 0

    override func setUp() {
        L10n.shared.language = .de
        microphone = FakeMicrophone()
        keyIsDown = false
        clock = Date(timeIntervalSince1970: 0)
        banners = []
        checkIns = []
        finished = 0
        controller = DictationController(
            capture: microphone, transcriber: FakeTranscriber(),
            isKeyPhysicallyDown: { [unowned self] in keyIsDown },
            now: { [unowned self] in clock },
            background: { $0() }, main: { $0() })
        controller.onUnwantedStop = { [unowned self] in banners.append($0) }
        controller.onCheckIn = { [unowned self] in checkIns.append($0) }
        controller.onDictationFinished = { [unowned self] _, _, _ in finished += 1 }
    }

    /// Lässt die Zeit in Schritten der Gegenprüfung laufen, wie der echte Takt.
    private func run(_ seconds: TimeInterval, step: TimeInterval = 60) {
        var left = seconds
        while left > 0 {
            let delta = min(step, left)
            microphone.deliver(seconds: 0.01, speech: true)
            clock += delta
            left -= delta
            controller.checkSafeguards()
        }
    }

    private func startHandsFree() {
        controller.startHandsFree()
        microphone.deliver(seconds: 2, speech: true)
        clock += 2
    }

    /// Rechte ⌥ drücken und loslassen. `typed`: dazwischen kam eine andere Taste, etwa das L in ⌥L fürs @.
    private func press(typed: Bool = false, holding: TimeInterval = 0.1) {
        keyIsDown = true
        controller.keyPressed(isAlone: true)
        clock += holding
        keyIsDown = false
        controller.keyReleased(isAlone: !typed)
    }

    // MARK: Taste

    func testOptionWithAnotherKeyKeepsHandsFreeRunning() {
        startHandsFree()
        press(typed: true)
        XCTAssertTrue(controller.isHandsFree, "Wer beim freien Diktieren ein @ tippt (⌥L), beendet es nicht")
        XCTAssertEqual(controller.state, .recording)
    }

    func testLongHeldOptionKeepsHandsFreeRunning() {
        startHandsFree()
        press(holding: 1)
        XCTAssertTrue(controller.isHandsFree, "Lang gehalten ist kein Tipp")
    }

    func testCleanTapStopsHandsFreeWithoutBanner() {
        startHandsFree()
        press()
        XCTAssertFalse(controller.isHandsFree)
        XCTAssertEqual(finished, 1, "Der Text bleibt")
        XCTAssertEqual(banners, [], "Selbst beendet: kein Hinweis")
    }

    // MARK: Kein Banner bei gewollten Enden

    func testUserStopsShowNoBanner() {
        startHandsFree()
        controller.stopHandsFree()                               // Menü
        startHandsFree()
        controller.stopRecording(reason: "Im Vorschau-Fenster")  // Knopf im Fenster
        startHandsFree()
        controller.cancel(reason: "Wad wird beendet")            // Beenden, Diktieren aus
        startHandsFree()
        run(DictationController.checkInInterval)
        controller.stopHandsFree()                               // „Beenden“ in der Stundenfrage
        XCTAssertEqual(banners, [])
    }

    func testHeldDictationNeverShowsABanner() {
        keyIsDown = true
        controller.keyPressed()
        microphone.deliver(seconds: 3, speech: true)
        clock += 3
        controller.stopUnexpectedly(reason: "weil der Bildschirm gesperrt wurde", insert: false)
        controller.keyPressed()
        run(DictationController.maxDuration, step: 0.2 * 300)
        XCTAssertEqual(controller.state, .idle, "Nach zehn Minuten ist Schluss")
        XCTAssertEqual(banners, [], "Gehalten sieht man die Aufnahme ja, kein Hinweis oben rechts")
        XCTAssertEqual(checkIns, [])
    }

    func testMeetingEndingAtItsChosenTimeShowsNoBanner() {
        controller.startMeeting(duration: 3600)
        run(3600)
        XCTAssertEqual(controller.state, .idle)
        XCTAssertEqual(banners, [], "Ein Meeting endet angekündigt zur gewählten Zeit")
        XCTAssertEqual(checkIns, [], "Die Stundenfrage gibt es nur beim freien Diktat")
    }

    // MARK: Banner, wenn es zählt

    func testUnwantedStopOfHandsFreeShowsOneBanner() {
        startHandsFree()
        controller.stopUnexpectedly(reason: "weil kein Mikrofon mehr verfügbar ist")
        XCTAssertEqual(banners, ["Aufnahme gestoppt, weil kein Mikrofon mehr verfügbar ist. Dein Text ist in der Zwischenablage."])
        controller.stopUnexpectedly(reason: "weil der Bildschirm gesperrt wurde")
        XCTAssertEqual(banners.count, 1, "Schon beendet: kein zweiter Hinweis")
    }

    func testLockedMeetingShowsABanner() {
        controller.startMeeting(duration: 3600)
        clock += 60
        controller.stopUnexpectedly(reason: "weil der Bildschirm gesperrt wurde", insert: false)
        XCTAssertEqual(banners.count, 1)
    }

    // MARK: Stundenfrage

    func testAsksOnceAfterAFullHourAndKeepsRecording() {
        startHandsFree()
        run(DictationController.checkInInterval - 120)
        XCTAssertEqual(checkIns, [], "Vor der vollen Stunde nicht")
        run(120)
        XCTAssertEqual(checkIns, [3600])
        run(30 * 60)
        XCTAssertEqual(checkIns.count, 1, "Genau eine Frage pro Stunde")
        XCTAssertEqual(controller.state, .recording, "Niemand reagiert: Die Aufnahme läuft weiter")
    }

    func testUnansweredQuestionComesAgainEachFullHour() {
        startHandsFree()
        run(3 * 3600)
        XCTAssertEqual(checkIns, [3600, 7200, 10800])
        XCTAssertEqual(banners, [])
    }

    func testContinueRestartsTheHourFromTheClick() {
        startHandsFree()
        run(3600 + 300)
        controller.continueHandsFree()
        run(3600 - 60)
        XCTAssertEqual(checkIns.count, 1, "Die nächste Stunde zählt ab „Weiter“")
        run(60)
        XCTAssertEqual(checkIns.count, 2)
    }

    func testEightHoursIsTheLastResortWithOneBanner() {
        startHandsFree()
        run(DictationController.maxHandsFreeDuration)
        XCTAssertEqual(controller.state, .idle)
        XCTAssertFalse(microphone.isRunning)
        XCTAssertEqual(finished, 1, "Der Text bleibt")
        XCTAssertEqual(banners, ["Wad hat die Aufnahme nach 8 Stunden sicherheitshalber gestoppt. Da ist vermutlich etwas schiefgelaufen. Dein Text ist in der Zwischenablage."])
        XCTAssertEqual(checkIns.count, 7, "Bis dahin jede Stunde einmal gefragt")
    }

    func testHandsFreeUsesARollingWindowForUpToEightHours() {
        startHandsFree()
        XCTAssertEqual(microphone.lastMaxDuration, DictationController.maxHandsFreeDuration)
    }

    // MARK: Langzeit

    /// Zwei Stunden freies Diktat mit echtem Puffer-Fenster: Der Speicher bleibt flach, weil Umgewandeltes laufend
    /// freigegeben wird. Misst Arbeitsspeicher und Rechenzeit von Wads eigenem Teil (ohne Modell).
    func testTwoHoursOfHandsFreeStayFlat() {
        microphone.realWindow = true
        controller.startHandsFree()
        let before = residentMegabytes()
        let cpuBefore = ProcessInfo.processInfo.systemUptime
        var peak = before
        for second in 0..<(2 * 3600) {
            // 8 Sekunden Sprache, 2 Sekunden Pause, wie ein ruhiges Diktat.
            microphone.deliver(seconds: 1, speech: second % 10 < 8)
            clock += 1
            if second % 5 == 0 { controller.checkSafeguards() }
            if second % 600 == 0 { peak = max(peak, residentMegabytes()) }
        }
        let seconds = ProcessInfo.processInfo.systemUptime - cpuBefore
        peak = max(peak, residentMegabytes())
        print("2 h freies Diktat: Speicher vorher \(before) MB, höchstens \(peak) MB, Rechenzeit \(String(format: "%.1f", seconds)) s")
        XCTAssertEqual(controller.state, .recording)
        XCTAssertLessThan(peak - before, 40, "Der Speicher wächst nicht mit der Länge der Aufnahme")
        controller.stopHandsFree()
    }

    private func residentMegabytes() -> Int {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return Int(info.resident_size / 1_048_576)
    }
}
