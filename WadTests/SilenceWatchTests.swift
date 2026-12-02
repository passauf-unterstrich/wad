// SilenceWatchTests.swift
// Prüft die Stille-Erkennung: Ein Mikrofon, das genau nichts liefert, meldet Wad erst nach der dritten
// stummen Aufnahme hintereinander. Rauschen, Sprache und kurze Tipper lösen nie etwas aus.

import XCTest

final class SilenceWatchTests: XCTestCase {
    private var microphone: FakeMicrophone!
    private var clock = Date(timeIntervalSince1970: 0)
    private var controller: DictationController!
    private var warnings = 0

    override func setUp() {
        microphone = FakeMicrophone()
        clock = Date(timeIntervalSince1970: 0)
        warnings = 0
        controller = DictationController(
            capture: microphone,
            transcriber: FakeTranscriber(),
            isKeyPhysicallyDown: { true },
            now: { [unowned self] in clock },
            background: { $0() },
            main: { $0() }
        )
        controller.onSilenceCheck = { [unowned self] warn in if warn { warnings += 1 } }
    }

    /// Eine gehaltene Aufnahme mit dem gegebenen Ton. Losgelassen wird über die Gegenprüfung,
    /// so wie bei einem verpassten Loslassen, damit die Attrappe keine Taste braucht.
    private func record(seconds: Double, noise: Float? = nil, speech: Bool = false) {
        controller.keyPressed()
        if let noise {
            microphone.deliverNoise(seconds: seconds, amplitude: noise)
        } else {
            microphone.deliver(seconds: seconds, speech: speech)
        }
        clock += seconds
        controller.stopRecording(reason: "Test")
    }

    func testOnlyTheThirdSilentRecordingInARowWarns() {
        record(seconds: 2)
        record(seconds: 2)
        XCTAssertEqual(warnings, 0, "Zwei stumme Aufnahmen können Zufall sein")
        XCTAssertFalse(controller.isMicrophoneSilent)
        record(seconds: 2)
        XCTAssertEqual(warnings, 1)
        XCTAssertTrue(controller.isMicrophoneSilent)
    }

    func testWarnsOnlyOncePerLaunch() {
        for _ in 0..<6 { record(seconds: 2) }
        XCTAssertEqual(warnings, 1)
        XCTAssertTrue(controller.isMicrophoneSilent, "Das „!“ bleibt, solange nichts ankommt")
    }

    func testQuietRoomNoiseNeverWarns() {
        // Leiser als das Rauschen des eingebauten Mikrofons im stillsten Raum.
        for _ in 0..<5 { record(seconds: 3, noise: 2e-4) }
        XCTAssertEqual(warnings, 0)
        XCTAssertFalse(controller.isMicrophoneSilent)
    }

    func testSpeechNeverWarns() {
        for _ in 0..<5 { record(seconds: 3, speech: true) }
        XCTAssertEqual(warnings, 0)
    }

    func testRecordingWithSoundResetsTheCount() {
        record(seconds: 2)
        record(seconds: 2)
        record(seconds: 2, speech: true)
        record(seconds: 2)
        record(seconds: 2)
        XCTAssertEqual(warnings, 0)
        record(seconds: 2)
        XCTAssertEqual(warnings, 1)
    }

    func testSoundClearsTheSilentState() {
        for _ in 0..<3 { record(seconds: 2) }
        XCTAssertTrue(controller.isMicrophoneSilent)
        record(seconds: 2, noise: 1e-3)
        XCTAssertFalse(controller.isMicrophoneSilent, "Kommt wieder Ton, ist das „!“ weg")
    }

    func testShortRecordingsDoNotCount() {
        for _ in 0..<5 { record(seconds: 1) }
        XCTAssertEqual(warnings, 0, "Unter anderthalb Sekunden sagt man vielleicht gar nichts")
        record(seconds: 2)
        record(seconds: 1)
        record(seconds: 2)
        XCTAssertEqual(warnings, 0, "Kurze zählen nicht mit, unterbrechen die Folge aber auch nicht")
        record(seconds: 2)
        XCTAssertEqual(warnings, 1)
    }

    func testLongSilentHandsFreeRecordingWarnsWhileRunning() {
        controller.startHandsFree()
        for _ in 0..<Int(SilenceWatch.ongoingAfter) + 1 {
            microphone.deliver(seconds: 1, speech: false)
            clock += 1
            controller.checkSafeguards()
        }
        XCTAssertEqual(controller.state, .recording, "Die Aufnahme läuft weiter")
        XCTAssertEqual(warnings, 1)
        XCTAssertTrue(controller.isMicrophoneSilent)
    }

    // MARK: Mikrofontest

    func testMicrophoneTestStopsAfterItsDurationAndReportsThePeak() {
        var result: Float??
        controller.testMicrophone(duration: 5) { result = $0 }
        XCTAssertTrue(microphone.isRunning)
        XCTAssertTrue(controller.isMicrophoneTest)
        microphone.deliver(seconds: 5, speech: true)
        clock += 5
        controller.checkSafeguards()
        XCTAssertFalse(microphone.isRunning, "Nach fünf Sekunden ist sicher Schluss")
        XCTAssertEqual(controller.state, .idle)
        XCTAssertEqual(result, 0.5)
        XCTAssertEqual(microphone.buffer?.count, 0, "Der Ton ist danach gelöscht")
    }

    func testMicrophoneTestIgnoresTheKey() {
        controller.testMicrophone(duration: 5) { _ in }
        controller.keyReleased()
        controller.keyPressed()
        XCTAssertTrue(controller.isMicrophoneTest)
        XCTAssertTrue(microphone.isRunning)
    }

    func testCancelledMicrophoneTestReportsNothing() {
        var result: Float?? = .none
        controller.testMicrophone(duration: 5) { result = $0 }
        controller.cancel(reason: "Fenster zu")
        XCTAssertEqual(result, .some(nil))
        XCTAssertFalse(microphone.isRunning)
    }

    func testMicrophoneTestWithSoundClearsTheSilentState() {
        for _ in 0..<3 { record(seconds: 2) }
        controller.testMicrophone(duration: 5) { _ in }
        microphone.deliver(seconds: 5, speech: true)
        clock += 5
        controller.checkSafeguards()
        XCTAssertFalse(controller.isMicrophoneSilent)
    }
}
