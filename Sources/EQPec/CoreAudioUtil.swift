import CoreAudio
import Foundation

/// Piccoli aiuti per leggere/scrivere le proprieta' di Core Audio.
enum CA {
    static let main: AudioObjectPropertyElement = 0
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func addr(_ sel: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: main)
    }

    static func get<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ def: T) -> T {
        var a = addr(sel, scope)
        var v = def
        var size = UInt32(MemoryLayout<T>.size)
        let st = AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v)
        return st == noErr ? v : def
    }

    @discardableResult
    static func set<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ value: T) -> OSStatus {
        var a = addr(sel, scope)
        var v = value
        return AudioObjectSetPropertyData(obj, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v)
    }

    static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var a = addr(sel)
        var s: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &s) == noErr, let v = s else { return nil }
        return v.takeRetainedValue() as String
    }

    static func ids(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector,
                    _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var a = addr(sel, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &list) == noErr else { return [] }
        return list
    }

    static func channels(_ dev: AudioDeviceID, input: Bool) -> Int {
        var a = addr(kAudioDevicePropertyStreamConfiguration,
                     input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(dev, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(dev, &a, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func streamCount(_ dev: AudioDeviceID, input: Bool) -> Int {
        ids(dev, kAudioDevicePropertyStreams, input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput).count
    }
}

struct AudioDevice: Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let inputs: Int
    let outputs: Int
    let transport: UInt32

    /// dispositivo "ponte": BlackHole oppure il driver EQPec (EQPec 2ch)
    var isBlackHole: Bool { name.lowercased().contains("blackhole") || isEQPecDriver }
    var isEQPecDriver: Bool { uid.hasPrefix("EQPec") && uid.hasSuffix("_UID") }
    var isOurs: Bool { uid.hasPrefix("com.eqpec.") }
    var isBluetooth: Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }
    var isBuiltIn: Bool { transport == kAudioDeviceTransportTypeBuiltIn }
    var isAggregateOrVirtual: Bool {
        transport == kAudioDeviceTransportTypeAggregate || transport == kAudioDeviceTransportTypeAutoAggregate
            || transport == kAudioDeviceTransportTypeVirtual
    }
    /// Uscite utili per EQPec: niente BlackHole, niente aggregati/virtuali (eqMac, Zoom...).
    var isRealOutput: Bool { outputs > 0 && !isBlackHole && !isOurs && !isAggregateOrVirtual }
    var displayName: String { isBluetooth ? "\(name) (Bluetooth)" : name }

    static func all() -> [AudioDevice] {
        CA.ids(CA.system, kAudioHardwarePropertyDevices).compactMap { id in
            guard let uid = CA.string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            let name = CA.string(id, kAudioObjectPropertyName) ?? uid
            return AudioDevice(id: id, uid: uid, name: name,
                               inputs: CA.channels(id, input: true), outputs: CA.channels(id, input: false),
                               transport: CA.get(id, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0)))
        }
    }

    static func byUID(_ uid: String) -> AudioDevice? { all().first { $0.uid == uid } }

    /// Il ponte da usare: il driver EQPec se c'e', altrimenti BlackHole 2ch.
    static func blackHole() -> AudioDevice? {
        let bh = all().filter { $0.isBlackHole && $0.inputs > 0 && !$0.isHiddenMirror }
        // menu Audio > Ponte: "blackhole" = usa BlackHole anche se c'e' il driver EQPec (per confronto)
        if UserDefaults.standard.string(forKey: "bridge") == "blackhole",
           let b = bh.first(where: { !$0.isEQPecDriver && $0.name.contains("2ch") }) ?? bh.first(where: { !$0.isEQPecDriver }) { return b }
        return bh.first { $0.isEQPecDriver } ?? bh.first { $0.name.contains("2ch") } ?? bh.first
    }
    var isHiddenMirror: Bool { uid.contains("_2_UID") }
    static var driverInstalled: Bool { FileManager.default.fileExists(atPath: "/Library/Audio/Plug-Ins/HAL/EQPec.driver") }

    static func defaultOutput() -> AudioDeviceID {
        CA.get(CA.system, kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, AudioDeviceID(0))
    }

    @discardableResult
    static func setDefaultOutput(_ id: AudioDeviceID) -> Bool {
        CA.set(CA.system, kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, id) == noErr
    }

    var nominalRate: Double { CA.get(id, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(0)) }

    /// frequenze che l'uscita accetta: coppie min,max
    var rateRanges: [Double] {
        var a = CA.addr(kAudioDevicePropertyAvailableNominalSampleRates)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var r = [AudioValueRange](repeating: AudioValueRange(), count: Int(size) / MemoryLayout<AudioValueRange>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &r) == noErr else { return [] }
        return r.flatMap { [$0.mMinimum, $0.mMaximum] }
    }
    var outputStreams: [AudioStreamID] { CA.ids(id, kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput) }

    static func physicalFormat(_ s: AudioStreamID) -> AudioStreamBasicDescription? {
        var a = CA.addr(kAudioStreamPropertyPhysicalFormat)
        var f = AudioStreamBasicDescription(); var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        return AudioObjectGetPropertyData(s, &a, 0, nil, &size, &f) == noErr ? f : nil
    }
    @discardableResult
    static func setPhysicalFormat(_ s: AudioStreamID, _ f: AudioStreamBasicDescription) -> OSStatus {
        var a = CA.addr(kAudioStreamPropertyPhysicalFormat); var v = f
        return AudioObjectSetPropertyData(s, &a, 0, nil, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &v)
    }
    static func availablePhysicalFormats(_ s: AudioStreamID) -> [AudioStreamRangedDescription] {
        var a = CA.addr(kAudioStreamPropertyAvailablePhysicalFormats)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(s, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var r = [AudioStreamRangedDescription](repeating: AudioStreamRangedDescription(), count: Int(size) / MemoryLayout<AudioStreamRangedDescription>.size)
        guard AudioObjectGetPropertyData(s, &a, 0, nil, &size, &r) == noErr else { return [] }
        return r
    }
}
