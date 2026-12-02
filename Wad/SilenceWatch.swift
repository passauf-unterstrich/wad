// SilenceWatch.swift
// Erkennt ein Mikrofon, das nur Stille liefert: stummgeschaltet, Eingangslautstärke auf null, ein totes oder
// virtuelles Gerät, ein hängendes Recht. Echte Mikrofone rauschen immer, auch im stillsten Raum. Kommt
// trotzdem nichts über der Schwelle an, hört Wad nichts, und der Nutzer soll das erfahren, statt dass
// einfach nichts passiert. Gezählt wird nur der lauteste Wert jeder Aufnahme, nie der Ton selbst.

import Foundation

struct SilenceWatch {
    /// Darunter gilt eine Aufnahme als stumm: −100 dB. Das Rauschen des eingebauten MacBook-Mikrofons im stillen
    /// Raum erreicht rund 1e-3 (−60 dB), selbst sehr rauscharme Studiomikrofone kommen über 1e-4. Die Schwelle
    /// liegt also weit darunter: Sprache und Raumrauschen erreichen sie nie, ein stummes Gerät liefert genau 0.
    static let threshold: Float = 1e-5
    /// Kürzere Aufnahmen zählen nicht: Wer nur kurz drückt, sagt vielleicht gar nichts.
    static let minDuration: TimeInterval = 1.5
    /// Erst so viele stumme Aufnahmen hintereinander gelten als Fehler. Zwei können Zufall sein (Linus, 2.12.2026).
    static let recordingsInARow = 3
    /// Freies Diktieren und Meetings laufen lange. Ist nach so vielen Sekunden noch alles stumm, ist das so
    /// deutlich wie drei stumme Diktate, und Wad sagt es gleich, nicht erst nach einer stillen Stunde.
    static let ongoingAfter: TimeInterval = 15

    private(set) var silentInARow = 0
    /// Ton, Fenster und Hinweis kommen höchstens einmal pro Start von Wad.
    private var hasWarned = false

    /// Kommt gerade nichts an? Bleibt so, bis eine Aufnahme wieder Ton hat.
    var isSilent: Bool { silentInARow >= Self.recordingsInARow }

    /// Eine beendete Aufnahme. Rückgabe: Jetzt soll Wad warnen, zum ersten und einzigen Mal seit dem Start.
    mutating func record(duration: TimeInterval, peak: Float) -> Bool {
        guard duration >= Self.minDuration else { return false }
        guard peak < Self.threshold else {
            silentInARow = 0
            return false
        }
        silentInARow += 1
        return warnIfSilent()
    }

    /// Eine laufende freie Aufnahme, die schon `elapsed` Sekunden nur Stille liefert.
    mutating func recordOngoing(elapsed: TimeInterval, peak: Float) -> Bool {
        guard !isSilent, elapsed >= Self.ongoingAfter, peak < Self.threshold else { return false }
        silentInARow = Self.recordingsInARow
        return warnIfSilent()
    }

    /// Ein Test im Fenster „Wad prüfen“ mit Ton heißt: behoben.
    mutating func heardSound() {
        silentInARow = 0
    }

    private mutating func warnIfSilent() -> Bool {
        guard isSilent, !hasWarned else { return false }
        hasWarned = true
        return true
    }
}
