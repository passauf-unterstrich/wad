// AudioDevices.swift
// Die Mikrofone des Mac, direkt über CoreAudio: welche es gibt, welches macOS gerade benutzt, wie laut es
// eingestellt ist. Für das Fenster „Wad prüfen“. Ändern darf Wad hier nur zwei Dinge, und nur auf Knopfdruck:
// das Standard-Mikrofon von macOS und eine auf null gestellte oder stummgeschaltete Eingangslautstärke.

import CoreAudio
import Foundation

struct InputDevice: Identifiable, Equatable {
    let id: AudioDeviceID
    let name: String
}

enum AudioDevices {
    /// Das Mikrofon, das macOS gerade für alle Apps benutzt. `nil`: Der Mac hat keines.
    static var defaultInput: InputDevice? {
        var id = AudioDeviceID(kAudioObjectUnknown)
        guard read(system, kAudioHardwarePropertyDefaultInputDevice, into: &id), id != kAudioObjectUnknown else { return nil }
        return device(id)
    }

    /// Alle Geräte mit Eingang, auch virtuelle wie die von Zoom oder Teams.
    static var inputs: [InputDevice] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter(hasInput).compactMap(device)
    }

    /// Macht das Gerät zum Standard-Mikrofon von macOS, wie in Systemeinstellungen ▸ Ton ▸ Eingabe.
    @discardableResult
    static func makeDefault(_ device: InputDevice) -> Bool {
        var id = device.id
        var address = address(kAudioHardwarePropertyDefaultInputDevice)
        return AudioObjectSetPropertyData(system, &address, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id) == noErr
    }

    /// Steht die Eingangslautstärke auf null oder ist der Eingang stummgeschaltet, und lässt sich das ändern?
    static func isTurnedDown(_ device: InputDevice) -> Bool {
        let muted = elements(device).contains { element in
            var mute: UInt32 = 0
            return settable(device.id, kAudioDevicePropertyMute, element) && read(device.id, kAudioDevicePropertyMute, element, into: &mute) && mute != 0
        }
        let silent = elements(device).contains { element in
            var volume: Float32 = 1
            return settable(device.id, kAudioDevicePropertyVolumeScalar, element)
                && read(device.id, kAudioDevicePropertyVolumeScalar, element, into: &volume) && volume == 0
        }
        return muted || silent
    }

    /// Hebt die Stummschaltung auf und stellt eine Eingangslautstärke von null auf 75 %.
    static func turnUp(_ device: InputDevice) {
        for element in elements(device) {
            var mute: UInt32 = 0
            if settable(device.id, kAudioDevicePropertyMute, element) { write(device.id, kAudioDevicePropertyMute, element, &mute) }
            var volume: Float32 = 1
            if settable(device.id, kAudioDevicePropertyVolumeScalar, element),
               read(device.id, kAudioDevicePropertyVolumeScalar, element, into: &volume), volume == 0 {
                var raised: Float32 = 0.75
                write(device.id, kAudioDevicePropertyVolumeScalar, element, &raised)
            }
        }
        log.notice("Eingangslautstärke angehoben")
    }

    // MARK: CoreAudio

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(_ selector: AudioObjectPropertySelector, _ element: UInt32 = kAudioObjectPropertyElementMain,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func device(_ id: AudioDeviceID) -> InputDevice? {
        var address = address(kAudioObjectPropertyName)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr,
              let name = name?.takeRetainedValue() else { return nil }
        return InputDevice(id: id, name: name as String)
    }

    private static func hasInput(_ id: AudioDeviceID) -> Bool {
        var address = address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    /// Lautstärke und Stummschaltung gibt es je nach Gerät für den ganzen Eingang (0) oder je Kanal (1, 2 …).
    private static func elements(_ device: InputDevice) -> [UInt32] {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope: kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device.id, &address, 0, nil, &size) == noErr, size > 0 else { return [0] }
        let list = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { list.deallocate() }
        guard AudioObjectGetPropertyData(device.id, &address, 0, nil, &size, list) == noErr else { return [0] }
        let buffers = UnsafeMutableAudioBufferListPointer(list.assumingMemoryBound(to: AudioBufferList.self))
        let channels = buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
        return [0] + (0..<UInt32(channels)).map { $0 + 1 }
    }

    private static func settable(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ element: UInt32) -> Bool {
        var address = address(selector, element, scope: kAudioObjectPropertyScopeInput)
        var isSettable: DarwinBoolean = false
        return AudioObjectHasProperty(id, &address)
            && AudioObjectIsPropertySettable(id, &address, &isSettable) == noErr && isSettable.boolValue
    }

    private static func read<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                _ element: UInt32 = kAudioObjectPropertyElementMain, into value: inout T) -> Bool {
        let scope = id == system ? kAudioObjectPropertyScopeGlobal : kAudioObjectPropertyScopeInput
        var address = address(selector, element, scope: scope)
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr
    }

    private static func write<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ element: UInt32,
                                 _ value: inout T) {
        var address = address(selector, element, scope: kAudioObjectPropertyScopeInput)
        AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value)
    }
}

/// Pegel mehrerer Mikrofone gleichzeitig, für die Liste „Anderes Mikrofon …“. Läuft nur, solange die Liste offen
/// ist, und höchstens `DeviceLevels.maxDuration`. Vom Ton bleibt nichts: Jeder Block wird nur nach seinem
/// lautesten Wert gefragt und sofort wieder vergessen.
final class DeviceLevels {
    /// Harte Obergrenze, wie bei jeder Aufnahme. Danach steht die Anzeige still.
    static let maxDuration: TimeInterval = 30

    private var running: [(device: AudioDeviceID, proc: AudioDeviceIOProcID)] = []
    private let lock = NSLock()
    private var peaks: [AudioDeviceID: Float] = [:]

    var isRunning: Bool { !running.isEmpty }

    func start(_ devices: [InputDevice]) {
        stop()
        lock.lock()
        peaks = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, 0) })
        lock.unlock()
        for device in devices {
            let id = device.id
            var proc: AudioDeviceIOProcID?
            let status = AudioDeviceCreateIOProcIDWithBlock(&proc, id, nil) { [weak self] _, input, _, _, _ in
                self?.measure(input, of: id)
            }
            guard status == noErr, let proc else { continue }
            if AudioDeviceStart(id, proc) == noErr {
                running.append((id, proc))
            } else {
                AudioDeviceDestroyIOProcID(id, proc)
            }
        }
    }

    /// Schaltet alle Mikrofone ab. Danach zeigt macOS keinen orangen Punkt mehr für Wad.
    func stop() {
        for (device, proc) in running {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        running.removeAll()
    }

    /// Lautester Wert seit der letzten Abfrage, 0 … 1.
    func takeLevel(of device: InputDevice) -> Float {
        lock.lock()
        defer { lock.unlock() }
        let level = peaks[device.id] ?? 0
        if peaks[device.id] != nil { peaks[device.id] = 0 }
        return level
    }

    /// Läuft auf dem Audio-Thread von macOS: kein Speicher wird angelegt, nur ein Wert verglichen.
    private func measure(_ input: UnsafePointer<AudioBufferList>, of device: AudioDeviceID) {
        var block: Float = 0
        for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
            guard let data = buffer.mData else { continue }
            let samples = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self),
                                              count: Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            for sample in samples { block = max(block, abs(sample)) }
        }
        lock.lock()
        if let peak = peaks[device] { peaks[device] = max(peak, block) }
        lock.unlock()
    }

    deinit { stop() }
}
