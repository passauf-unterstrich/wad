// ChunkPlannerTests.swift
// Prüft, wo das Live-Chunking schneidet: nur in Pausen, nie zu früh, spätestens beim Notschnitt.

import XCTest

final class ChunkPlannerTests: XCTestCase {
    private func s(_ seconds: Double) -> Int { Int(seconds * AudioBuffer.sampleRate) }

    func testNoCutBeforeMinimumLength() {
        let speech = [s(0)..<s(4), s(5)..<s(8)]
        XCTAssertNil(ChunkPlanner.cutPoint(speech: speech, length: s(9)))
    }

    func testCutsInTheMiddleOfAPauseAfterMinimum() {
        let speech = [s(0)..<s(11), s(12)..<s(14)]
        XCTAssertEqual(ChunkPlanner.cutPoint(speech: speech, length: s(14)), s(11.5))
    }

    func testIgnoresShortBreathingGaps() {
        let speech = [s(0)..<s(11), s(11.3)..<s(14)]
        XCTAssertNil(ChunkPlanner.cutPoint(speech: speech, length: s(14)))
    }

    func testCutsInTrailingSilenceWhenSpeakerPauses() {
        let speech = [s(0)..<s(12)]
        XCTAssertEqual(ChunkPlanner.cutPoint(speech: speech, length: s(13)), s(12.5))
    }

    func testEmergencyCutWithoutAnyPause() {
        let speech = [s(0)..<s(31)]
        XCTAssertEqual(ChunkPlanner.cutPoint(speech: speech, length: s(31)), ChunkPlanner.maxChunk)
    }

    func testEmergencyCutPrefersLongestShortGap() {
        let speech = [s(0)..<s(15), s(15.4)..<s(20), s(20.2)..<s(31)]
        XCTAssertEqual(ChunkPlanner.cutPoint(speech: speech, length: s(31)), s(15.2))
    }

    func testSilenceIsNotSpeech() {
        XCTAssertFalse(ChunkPlanner.containsSpeech([]))
        XCTAssertFalse(ChunkPlanner.containsSpeech([s(1)..<s(1.1)]))
        XCTAssertTrue(ChunkPlanner.containsSpeech([s(1)..<s(2)]))
    }

    // MARK: Meeting

    func testMeetingWaitsForALongPauseBeforeItsPatienceRunsOut() {
        let speech = [s(0)..<s(13), s(13.8)..<s(20)]
        XCTAssertNil(ChunkPlanner.cutPoint(speech: speech, length: s(20), profile: .meeting),
                     "Eine kurze Pause nach 13 Sekunden reicht im Meeting noch nicht")
        XCTAssertEqual(ChunkPlanner.cutPoint(speech: speech, length: s(20)), s(13.4), "Beim Diktat schon")
    }

    func testMeetingCutsAtALongPauseEarly() {
        let speech = [s(0)..<s(14), s(15.5)..<s(18)]
        XCTAssertEqual(ChunkPlanner.cutPoint(speech: speech, length: s(18), profile: .meeting), s(14.75))
    }

    func testMeetingPrefersTheLongestPauseOnceItHasWaited() {
        let speech = [s(0)..<s(13), s(14)..<s(20), s(20.7)..<s(24.5)]
        XCTAssertEqual(ChunkPlanner.cutPoint(speech: speech, length: s(24.5), profile: .meeting), s(13.5),
                       "Die längere Pause bei 13 Sekunden schlägt die spätere, kürzere")
    }

    func testMeetingNeverCutsBeforeItsMinimumAndAlwaysByThirtySeconds() {
        XCTAssertNil(ChunkPlanner.cutPoint(speech: [s(0)..<s(5)], length: s(11), profile: .meeting))
        XCTAssertEqual(ChunkPlanner.cutPoint(speech: [s(0)..<s(31)], length: s(31), profile: .meeting), s(30))
    }

    func testMeetingListensMoreSensitively() {
        XCTAssertNil(ChunkPlanner.Profile.dictation.speechThreshold, "Diktat bleibt beim Standard")
        XCTAssertLessThan(ChunkPlanner.Profile.meeting.speechThreshold ?? 1, 0.5)
    }
}

/// Der Ton-Speicher: Meetings halten nur ein Fenster, das Umgewandelte wird freigegeben und überschrieben.
final class AudioBufferTests: XCTestCase {
    private func append(_ buffer: AudioBuffer, _ values: [Float]) {
        values.withUnsafeBufferPointer { buffer.append($0) }
    }

    private func read(_ buffer: AudioBuffer, from start: Int) -> [Float] {
        buffer.withSamples(from: start) { Array($0) }
    }

    func testReleaseKeepsTheOpenPartAndCountsFromTheStart() {
        let buffer = AudioBuffer(maxDuration: 1, window: 0.0005)   // 8 Samples Fenster, 16 000 insgesamt
        append(buffer, [1, 2, 3, 4, 5, 6])
        buffer.release(upTo: 4)
        XCTAssertEqual(buffer.count, 6, "Gezählt wird ab Beginn der Aufnahme")
        XCTAssertEqual(read(buffer, from: 4), [5, 6])
        append(buffer, [7, 8, 9, 10, 11, 12])
        XCTAssertEqual(read(buffer, from: 4), [5, 6, 7, 8, 9, 10, 11, 12], "Nach dem Freigeben passt wieder etwas hinein")
        XCTAssertFalse(buffer.hasDroppedSamples)
    }

    func testReleasedSamplesAreOverwritten() {
        let buffer = AudioBuffer(maxDuration: 1, window: 0.0005)
        append(buffer, [1, 2, 3, 4, 5, 6, 7, 8])
        buffer.release(upTo: 6)
        // Hinter dem Rest steht nur noch Null, auch dort, wo die verschobenen Samples vorher lagen.
        buffer.withSamples(from: 6) { open in
            let whole = UnsafeBufferPointer(start: open.baseAddress, count: 8)
            XCTAssertEqual(Array(whole), [7, 8, 0, 0, 0, 0, 0, 0])
        }
    }

    func testAFullWindowDropsAndSaysSo() {
        let buffer = AudioBuffer(maxDuration: 1, window: 0.00025)   // 4 Samples
        append(buffer, [1, 2, 3, 4, 5])
        XCTAssertEqual(buffer.count, 4)
        XCTAssertTrue(buffer.hasDroppedSamples, "Die Umwandlung kam nicht hinterher")
    }

    func testNeverTakesMoreThanTheMaximumDuration() {
        let buffer = AudioBuffer(maxDuration: 0.0005, window: 0.00025)   // 8 insgesamt, 4 auf einmal
        append(buffer, [1, 2, 3, 4])
        buffer.release(upTo: 4)
        append(buffer, [5, 6, 7, 8])
        buffer.release(upTo: 8)
        append(buffer, [9, 10])
        XCTAssertEqual(buffer.count, 8, "Nach der Höchstdauer ist Schluss, auch mit freiem Platz")
        XCTAssertFalse(buffer.hasDroppedSamples, "Das Ende der Höchstdauer ist kein Zurückfallen")
    }

    func testWithoutWindowItHoldsTheWholeDuration() {
        let buffer = AudioBuffer(maxDuration: 600)
        XCTAssertEqual(buffer.capacity, buffer.limit)
    }
}
