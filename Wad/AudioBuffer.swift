// AudioBuffer.swift
// Hält eine Aufnahme als 16-kHz-Mono-Samples ausschließlich im Arbeitsspeicher (SPEC 2.3).
// Der Speicher wird einmal reserviert und nie vergrößert. So entstehen keine verstreuten Kopien,
// und wipe() erwischt wirklich jedes Sample. Über den Ton selbst merkt sich der Puffer nur zwei Zahlen: den
// lautesten Wert der Aufnahme und den des letzten Stücks. Daran erkennt Wad ein stummes Mikrofon (SilenceWatch).
//
// Gezählt wird immer ab Beginn der Aufnahme. Bei einem normalen Diktat reicht der Speicher für die ganze
// Höchstdauer. Ein Meeting kann Stunden dauern, drei Stunden wären rund 700 MB. Dort hält der Speicher nur ein
// Fenster: Was umgewandelt ist, gibt `release(upTo:)` frei, der noch offene Rest rückt nach vorn, der
// frei gewordene Platz wird mit Nullen überschrieben. So bleibt ein Meeting bei wenigen Megabyte.
//
// Gleichzeitigkeit: Das Mikrofon hängt hinten an, während vorne schon umgewandelt wird.
// Einmal geschriebene Samples ändern sich nie mehr, deshalb schützt die Sperre nur die Zähler und die zwei Pegel,
// und Lesen blockiert die Aufnahme nie, auch nicht während einer langen Umwandlung. Lesen und
// `release(upTo:)` passieren nur auf Wads Hintergrund-Warteschlange, also nie gleichzeitig.

import Foundation

final class AudioBuffer {
    /// Whisper erwartet 16 000 Samples pro Sekunde, einkanalig.
    static let sampleRate: Double = 16_000

    /// So viele Samples passen in den Speicher.
    let capacity: Int
    /// So viele Samples nimmt der Puffer insgesamt an, egal wie viel schon freigegeben ist.
    let limit: Int
    private let storage: UnsafeMutablePointer<Float>
    private let lock = NSLock()
    /// Gezählt ab Beginn der Aufnahme: bis hierhin ist alles angekommen.
    private var storedCount = 0
    /// Gezählt ab Beginn der Aufnahme: was davor liegt, ist freigegeben. `storage[0]` ist dieses Sample.
    private var base = 0
    private var droppedSamples = false
    /// Der lauteste Wert der ganzen Aufnahme und der des zuletzt angekommenen Stücks, als Betrag.
    /// Mehr merkt sich der Puffer über den Ton nicht. Daran erkennt Wad ein Mikrofon, das nur Stille liefert.
    private var loudest: Float = 0
    private var latest: Float = 0

    /// macOS stellt so große Bereiche erst bereit, wenn hineingeschrieben wird. Die Reserve kostet also
    /// nur so viel Arbeitsspeicher, wie tatsächlich gebraucht wird.
    /// - Parameters:
    ///   - maxDuration: Höchstdauer der Aufnahme. Mehr nimmt der Puffer nie an.
    ///   - window: so viel Ton hält der Speicher höchstens auf einmal. `nil`: die ganze Höchstdauer.
    init(maxDuration: TimeInterval, window: TimeInterval? = nil) {
        limit = Int(maxDuration * Self.sampleRate)
        capacity = min(limit, Int((window ?? maxDuration) * Self.sampleRate))
        storage = .allocate(capacity: max(capacity, 1))
    }

    deinit {
        wipe()
        storage.deallocate()
    }

    /// Alle angekommenen Samples, gezählt ab Beginn der Aufnahme, auch die schon freigegebenen.
    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storedCount
    }

    /// Ging Ton verloren, weil das Fenster voll war? Das heißt, die Umwandlung kommt nicht hinterher.
    var hasDroppedSamples: Bool {
        lock.lock()
        defer { lock.unlock() }
        return droppedSamples
    }

    /// Lautester Wert der ganzen Aufnahme (0 … 1). Echte Mikrofone rauschen immer ein wenig, genau 0 heißt: Es kommt nichts an.
    var peak: Float {
        lock.lock()
        defer { lock.unlock() }
        return loudest
    }

    /// Lautester Wert des zuletzt angekommenen Stücks, für die Pegelanzeige im Fenster „Wad prüfen“.
    var recentPeak: Float {
        lock.lock()
        defer { lock.unlock() }
        return latest
    }

    /// Hängt Samples an. Was über die Höchstdauer oder das Fenster hinausgeht, wird verworfen: Der Puffer
    /// kann physisch nicht mehr fassen. Wird vom Audio-Thread aufgerufen.
    func append(_ samples: UnsafeBufferPointer<Float>) {
        guard let source = samples.baseAddress else { return }
        // Vor der Sperre: Das Mikrofon wartet nie auf einen Leser.
        var block: Float = 0
        for sample in samples { block = max(block, abs(sample)) }
        lock.lock()
        defer { lock.unlock() }
        let n = max(0, min(samples.count, limit - storedCount, capacity - (storedCount - base)))
        if n < samples.count, storedCount < limit { droppedSamples = true }
        (storage + (storedCount - base)).update(from: source, count: n)
        storedCount += n
        latest = block
        loudest = max(loudest, block)
    }

    /// Gibt die Samples ab `start` bis zum aktuellen Ende zum Lesen frei, ohne sie zu kopieren.
    /// Schon freigegebene Samples gibt es nicht mehr, gelesen wird dann ab dem ältesten vorhandenen.
    func withSamples<T>(from start: Int = 0, _ body: (UnsafeBufferPointer<Float>) -> T) -> T {
        let (end, base) = counters
        let start = min(max(start, base), end)
        return body(UnsafeBufferPointer(start: storage + (start - base), count: end - start))
    }

    /// Überschreibt einen bereits umgewandelten Bereich mit Nullen.
    func wipe(range: Range<Int>) {
        let (end, base) = counters
        let range = range.clamped(to: base..<max(base, end))
        let bytes = range.count * MemoryLayout<Float>.stride
        _ = memset_s(storage + (range.lowerBound - base), bytes, 0, bytes)
    }

    /// Gibt alles vor `position` frei: Der Rest rückt an den Anfang des Speichers, dahinter wird alles
    /// mit Nullen überschrieben, auch die alten Stellen der verschobenen Samples. Nur von der Hintergrund-Warteschlange.
    func release(upTo position: Int) {
        lock.lock()
        defer { lock.unlock() }
        let drop = min(position, storedCount) - base
        guard drop > 0 else { return }
        let keep = storedCount - base - drop
        if keep > 0 { memmove(storage, storage + drop, keep * MemoryLayout<Float>.stride) }
        let bytes = drop * MemoryLayout<Float>.stride
        _ = memset_s(storage + keep, bytes, 0, bytes)
        base += drop
    }

    /// Überschreibt alle Samples mit Nullen. `memset_s` darf der Compiler im Gegensatz zu einer
    /// normalen Schleife nicht wegoptimieren. Grenze: Kopien, die Apples Audio-System intern
    /// kurzzeitig hält, liegen außerhalb von Wads Reichweite.
    func wipe() {
        lock.lock()
        defer { lock.unlock() }
        let bytes = (storedCount - base) * MemoryLayout<Float>.stride
        _ = memset_s(storage, bytes, 0, bytes)
        storedCount = 0
        base = 0
        loudest = 0
        latest = 0
    }

    private var counters: (end: Int, base: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (storedCount, base)
    }
}
