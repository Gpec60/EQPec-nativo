import AppKit
import CoreAudio
import EQCore
import Foundation

/// Instradamento: BlackHole (ingresso) -> EQ -> uscita scelta.
/// Usa un dispositivo aggregato privato con correzione della deriva di clock fatta da Core Audio:
/// un solo callback per ingresso e uscita, nessuna coda, nessun thread Python, ritardo minimo.
final class AudioEngine {
    let dsp: OpaquePointer
    private(set) var running = false
    private(set) var output: AudioDevice?
    private(set) var input: AudioDevice?
    private(set) var sampleRate: Double = 48000
    private(set) var overloads = 0
    var bufferFrames: UInt32 = 256
    /// false solo nel test automatico: non tocca l'uscita del Mac
    var manageSystemOutput = true
    var testMode = false

    private var agg: AudioDeviceID = 0
    private var procID: AudioDeviceIOProcID?
    // 0.13.7 Bluetooth senza aggregato: un IOProc sul ponte e uno sull'uscita, con una coda in mezzo
    private(set) var split = false
    private var procIn: AudioDeviceIOProcID?, procOut: AudioDeviceIOProcID?
    private var splitIn: AudioDeviceID = 0, splitOut: AudioDeviceID = 0
    private(set) var outBufferFrames: UInt32 = 0
    var forceSplit = false   // solo per la prova automatica (CI non ha Bluetooth)
    // 0.19.0 orologio agganciato: il ponte segue l'orologio dell'uscita, senza ricalcolo della deriva
    let clock = ClockLock()
    var clockSuspended = false   // non ha retto: per questa sessione si torna alla correzione di macOS
    var clockLocked: Bool { clock.active }
    /// livello della coda (Bluetooth): medio e obiettivo (campioni), correzione (ppm), vuoti, troppo piena
    func splitInfo() -> (fill: Double, target: Double, ppm: Double, under: UInt, over: UInt) {
        guard let h = hal, split else { return (0, 0, 0, 0, 0) }
        var f = 0.0, t = 0.0, p = 0.0; var u: UInt = 0, o: UInt = 0
        eqc_hal_split_info(h, &f, &t, &p, &u, &o)
        return (f, t, p, u, o)
    }
    private var hal: OpaquePointer?
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    var onRestartNeeded: ((String) -> Void)?
    /// 0.13.3: avviso per l'interfaccia (es. buffer alzato da solo dopo una raffica di fermi)
    var onNote: ((String) -> Void)?
    /// 0.42.2 numero dell'avvio. macOS non toglie davvero gli ascoltatori scritti in Swift: quelli dell'avvio prima sentivano il cambio
    /// di frequenza voluto da noi e facevano ripartire l'audio una seconda volta. Ora chi e' di un avvio vecchio tace
    private var gen = 0
    private var overloadTimes: [Date] = []
    private var overloadLog: [Date] = []
    /// 0.41.0 fermi degli ultimi 5 minuti: uno all'avvio non deve restare scritto per tutta la giornata
    var recentOverloads: Int { overloadLog = overloadLog.filter { Date().timeIntervalSince($0) < 300 }; return overloadLog.count }
    private(set) var autoRaised = 0

    // ---- 0.13.0 frequenza e risoluzione native ----
    /// frequenza voluta per l'uscita (nil = come l'uscita, cioe' come l'abbiamo trovata)
    var wantRate: Double?
    /// uscita al massimo dei bit che supporta
    var bestBits = false
    private(set) var outBits = 0, outFloat = false
    private struct Orig { var rate: Double; var formats: [AudioStreamID: AudioStreamBasicDescription] }
    private var originals: [String: Orig] = [:]

    private func prepareOutput(_ out: AudioDevice) {
        defer { readBits(out) }
        if out.isBluetooth { return }   // il Bluetooth decide da solo (di solito 48 kHz, 16-24 bit)
        let cur = out.nominalRate
        guard cur > 0 else { return }
        var target = cur
        if let w = wantRate {
            var rg = out.rateRanges
            target = rg.isEmpty ? cur : eqc_pick_rate(w, &rg, Int32(rg.count / 2), cur)
        } else if let o = originals[out.uid]?.rate { target = o }
        if abs(target - cur) > 1 {
            if originals[out.uid] == nil { originals[out.uid] = Orig(rate: cur, formats: [:]); saveOrigRate(out.uid, cur) }
            let st = CA.set(out.id, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(target))
            for _ in 0..<30 where abs(out.nominalRate - target) > 1 { usleep(50_000) }
            Log.write("frequenza uscita \(out.name): \(cur) -> \(target) Hz (\(st == noErr ? "ok" : "errore \(st)"), adesso \(out.nominalRate))")
        }
        let rate = out.nominalRate
        for sid in out.outputStreams {
            guard let f = AudioDevice.physicalFormat(sid) else { continue }
            if bestBits {
                let av = AudioDevice.availablePhysicalFormats(sid)
                guard !av.isEmpty else { continue }
                var bits = av.map { Int32($0.mFormat.mBitsPerChannel) }, fl = av.map { Int32(($0.mFormat.mFormatFlags & kAudioFormatFlagIsFloat) != 0 ? 1 : 0) }
                var mn = av.map { $0.mSampleRateRange.mMinimum }, mx = av.map { $0.mSampleRateRange.mMaximum }
                var ch = av.map { Int32($0.mFormat.mChannelsPerFrame) }
                let i = Int(eqc_pick_format(Int32(av.count), &bits, &fl, &mn, &mx, &ch, rate, Int32(f.mChannelsPerFrame)))
                guard i >= 0 else { continue }
                var nf = av[i].mFormat; nf.mSampleRate = rate
                if nf.mBitsPerChannel != f.mBitsPerChannel || nf.mFormatFlags != f.mFormatFlags {
                    if originals[out.uid] == nil { originals[out.uid] = Orig(rate: cur, formats: [:]) }
                    if originals[out.uid]?.formats[sid] == nil { originals[out.uid]?.formats[sid] = f }
                    let st = AudioDevice.setPhysicalFormat(sid, nf)
                    Log.write("bit uscita \(out.name): \(f.mBitsPerChannel) -> \(nf.mBitsPerChannel)\((nf.mFormatFlags & kAudioFormatFlagIsFloat) != 0 ? " float" : "") (\(st == noErr ? "ok" : "errore \(st)"))")
                }
            } else if var o = originals[out.uid]?.formats[sid] {   // tornare ai bit di prima
                o.mSampleRate = rate
                AudioDevice.setPhysicalFormat(sid, o)
                originals[out.uid]?.formats[sid] = nil
            }
        }
        if let o = originals[out.uid], o.formats.isEmpty, abs(o.rate - out.nominalRate) < 1 { originals[out.uid] = nil; saveOrigRate(out.uid, nil) }
    }
    private func readBits(_ out: AudioDevice) {
        guard let s = out.outputStreams.first, let f = AudioDevice.physicalFormat(s) else { outBits = 0; return }
        outBits = Int(f.mBitsPerChannel); outFloat = (f.mFormatFlags & kAudioFormatFlagIsFloat) != 0
    }
    /// frequenze di prima anche su disco: se EQPec si chiudesse male, al giro dopo si rimettono
    private func saveOrigRate(_ uid: String, _ r: Double?) {
        var d = UserDefaults.standard.dictionary(forKey: "origRates") as? [String: Double] ?? [:]
        if let r = r { if d[uid] == nil { d[uid] = r } } else { d[uid] = nil }
        UserDefaults.standard.set(d, forKey: "origRates")
    }
    func restoreOriginals() {
        for (uid, o) in originals {
            guard let dev = AudioDevice.byUID(uid) else { continue }
            if abs(dev.nominalRate - o.rate) > 1 {
                CA.set(dev.id, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(o.rate))
                for _ in 0..<30 where abs(dev.nominalRate - o.rate) > 1 { usleep(50_000) }
            }
            for (sid, f) in o.formats { var ff = f; ff.mSampleRate = o.rate; AudioDevice.setPhysicalFormat(sid, ff) }
            Log.write("uscita \(dev.name) rimessa come prima: \(o.rate) Hz")
            saveOrigRate(uid, nil)
        }
        originals = [:]
        // avanzi di una chiusura brusca
        let d = UserDefaults.standard.dictionary(forKey: "origRates") as? [String: Double] ?? [:]
        for (uid, r) in d { if let dev = AudioDevice.byUID(uid), abs(dev.nominalRate - r) > 1 { CA.set(dev.id, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(r)) } }
        UserDefaults.standard.removeObject(forKey: "origRates")
    }

    init() {
        dsp = eqc_create(48000)!
        for (uid, r) in UserDefaults.standard.dictionary(forKey: "origRates") as? [String: Double] ?? [:] { originals[uid] = Orig(rate: r, formats: [:]) }
    }

    var callbacks: UInt { hal.map { UInt(eqc_hal_callbacks($0)) } ?? 0 }
    func takePeak() -> Float { hal.map { eqc_hal_take_peak($0) } ?? 0 }
    func takeOutPeak() -> Float { hal.map { eqc_hal_take_out_peak($0) } ?? 0 }
    var outputMapped: Bool { hal.map { eqc_hal_has_output($0) != 0 } ?? false }
    /// picchi L/R di ingresso e uscita: [inL, inR, outL, outR]
    func takePeaks() -> [Float] {
        guard let h = hal else { return [0, 0, 0, 0] }
        var i: [Float] = [0, 0], o: [Float] = [0, 0]
        eqc_hal_take_peaks(h, &i, &o)
        return i + o
    }
    /// ultimi n campioni d'uscita (mono) per lo spettro
    func recent(_ n: Int) -> [Float] {
        var b = [Float](repeating: 0, count: n)
        if let h = hal { eqc_hal_copy_recent(h, &b, Int32(n)) }
        return b
    }
    var bridgeName = "-"
    func takeMaxMs() -> Float { hal.map { eqc_hal_take_max_ms($0) } ?? 0 }
    func jumps(_ out: Bool) -> UInt { hal.map { UInt(eqc_hal_jumps($0, out ? 1 : 0)) } ?? 0 }
    func jumps(_ kind: Int32) -> UInt { hal.map { UInt(eqc_hal_jumps($0, kind)) } ?? 0 }
    /// 0.16.3 blocchi di 3 s per il misuratore di dinamica (8 valori l'uno)
    func takeDR() -> [Float] {
        guard let h = hal else { return [] }
        var b = [Float](repeating: 0, count: 8 * 64)
        let n = Int(eqc_hal_take_dr(h, &b, 64))
        return Array(b.prefix(8 * n))
    }
    /// 0.16.7 prova bit perfect: ingresso grezzo dal ponte (prima del volume) e uscita verso le cuffie
    func bitCheck(_ n: Int) -> (inL: [Float], inR: [Float], outL: [Float], outR: [Float]) {
        var a = [Float](repeating: 0, count: n), b = a, c = a, d = a
        if let h = hal { eqc_hal_copy_bitcheck(h, &a, &b, &c, &d, Int32(n)) }
        return (a, b, c, d)
    }
    /// volume applicato in digitale da EQPec (1 = nessuno: lo regola la scheda audio)
    var digitalVolume: Float { hal.map { eqc_hal_volume($0) } ?? 1 }
    /// scarto fra l'orologio del ponte e quello dell'uscita (ppm), se il Mac lo dichiara
    func clockPPM() -> Double? {
        guard let i = input, let o = output else { return nil }
        let ri = CA.get(i.id, kAudioDevicePropertyActualSampleRate, kAudioObjectPropertyScopeGlobal, Float64(0))
        let ro = CA.get(o.id, kAudioDevicePropertyActualSampleRate, kAudioObjectPropertyScopeGlobal, Float64(0))
        guard ri > 0, ro > 0 else { return nil }
        return (ri / ro - 1) * 1e6
    }
    /// 0.16.6 i due canali, ingresso e uscita dello stesso tratto (per la misura in stereo)
    /// 0.41.1 quanti campioni servono per misurare i suoni aggiunti: sempre almeno un quarto di secondo. Con 8192 fissi, a 96 kHz, la misura sbagliava di molto
    var distN: Int { sampleRate > 100000 ? 49152 : sampleRate > 50000 ? 24576 : 16384 }
    func recentStereo(_ n: Int) -> (inL: [Float], inR: [Float], outL: [Float], outR: [Float]) {
        var a = [Float](repeating: 0, count: n), b = a, c = a, d = a
        if let h = hal { eqc_hal_copy_recent_stereo(h, &a, &b, &c, &d, Int32(n)) }
        return (a, b, c, d)
    }
    func recentIn(_ n: Int) -> [Float] {
        var b = [Float](repeating: 0, count: n)
        if let h = hal { eqc_hal_copy_recent_in(h, &b, Int32(n)) }
        return b
    }
    /// Salva gli ultimi secondi d'ingresso grezzo (prima dell'EQ) in un WAV, per capire cosa arriva dal ponte.
    func saveCapture(seconds: Double, to url: URL) -> Bool {
        guard let h = hal else { return false }
        let n = Int(seconds * max(8000, sampleRate))
        var b = [Float](repeating: 0, count: 2 * n)
        let got = Int(eqc_hal_copy_capture(h, &b, Int32(n)))
        guard got > 0 else { return false }
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        let bytes = UInt32(got * 2 * 4), rate = UInt32(max(8000, sampleRate))
        d.append("RIFF".data(using: .ascii)!); u32(36 + bytes); d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); u32(16); u16(3); u16(2); u32(rate); u32(rate * 8); u16(8); u16(32)
        d.append("data".data(using: .ascii)!); u32(bytes)
        b.withUnsafeBufferPointer { d.append(UnsafeBufferPointer(start: $0.baseAddress, count: got * 2)) }
        return (try? d.write(to: url)) != nil
    }
    /// 0.50.0 gli ultimi secondi d'ingresso, per Tersite
    func lastInput(seconds: Double) -> (l: [Float], r: [Float], rate: Double)? {
        guard let h = hal else { return nil }
        let rate = max(8000, sampleRate), n = Int(seconds * rate)
        var b = [Float](repeating: 0, count: 2 * n)
        let got = Int(eqc_hal_copy_capture(h, &b, Int32(n)))
        guard got > Int(rate) * 4 else { return nil }
        var l = [Float](repeating: 0, count: got), r = [Float](repeating: 0, count: got)
        for i in 0..<got { l[i] = b[2 * i]; r[i] = b[2 * i + 1] }
        return (l: l, r: r, rate: rate)
    }
    /// 0.48.0 gli ultimi secondi d'ingresso (il brano come lo manda il Mac) e d'uscita (Tales verso il DAC), stessi istanti
    func saveSample(seconds: Double, inURL: URL, outURL: URL) -> Int {
        guard let h = hal else { return 0 }
        let rate = max(8000, sampleRate)
        let n = Int(seconds * rate)
        var a = [Float](repeating: 0, count: 2 * n), b = [Float](repeating: 0, count: 2 * n)
        let got = Int(eqc_hal_copy_sample(h, &a, &b, Int32(n)))
        guard got > Int(rate) else { return 0 }
        func wav(_ s: [Float], _ url: URL) -> Bool {
            var d = Data()
            func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
            func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
            let bytes = UInt32(got * 2 * 4), r = UInt32(rate)
            d.append("RIFF".data(using: .ascii)!); u32(36 + bytes); d.append("WAVE".data(using: .ascii)!)
            d.append("fmt ".data(using: .ascii)!); u32(16); u16(3); u16(2); u32(r); u32(r * 8); u16(8); u16(32)
            d.append("data".data(using: .ascii)!); u32(bytes)
            s.withUnsafeBufferPointer { d.append(UnsafeBufferPointer(start: $0.baseAddress, count: got * 2)) }
            return (try? d.write(to: url)) != nil
        }
        return wav(a, inURL) && wav(b, outURL) ? got : 0
    }
    func setTestTone(_ on: Bool) { if let h = hal { eqc_hal_set_test_tone(h, on ? 1 : 0) } }

    /// Ritardo stimato (ms), diviso in "nostro" (ponte + 2 buffer + anticipo del limitatore) e "dell'uscita"
    /// (quello che il Mac dichiara per l'uscita vera: con il Bluetooth e' quasi tutto).
    struct Latency { var ours = 0.0, device = 0.0; var total: Double { ours + device } }
    func latencyParts(truePeak: Bool = false, convolution: Bool = false) -> Latency {
        guard running, agg != 0 || split, sampleRate > 0 else { return Latency() }
        func lat(_ obj: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Double {
            Double(CA.get(obj, kAudioDevicePropertyLatency, scope, UInt32(0)))
                + Double(CA.get(obj, kAudioDevicePropertySafetyOffset, scope, UInt32(0)))
        }
        let bridge = input.map { lat($0.id, kAudioDevicePropertyScopeInput) } ?? 0
        let dev = output.map { lat($0.id, kAudioDevicePropertyScopeOutput) } ?? 0
        // stream dell'uscita (il Bluetooth lo dichiara spesso qui)
        var strm = 0.0
        if let o = output, let first = CA.ids(o.id, kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput).first {
            strm = Double(CA.get(first, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal, UInt32(0)))
        }
        // 0.13.7 Bluetooth separato: buffer del ponte + coda (con il ricampionatore) + buffer dell'uscita
        let path = split ? Double(bufferFrames) + max(splitInfo().target, splitInfo().fill) + 16 + Double(outBufferFrames) : 2 * Double(bufferFrames)
        let mine = bridge + path + (truePeak ? 192 : 0) + (convolution ? Double(eqc_conv_latency()) : 0)
            + Double(eqc_extra_latency(dsp))   // Preciso (fase lineare) e Allineamento
        return Latency(ours: mine / sampleRate * 1000, device: (dev + strm) / sampleRate * 1000)
    }
    var latencyMs: Double { latencyParts().total }

    /// Avvia verso l'uscita indicata. Ritorna un messaggio d'errore in italiano, o nil.
    func start(outputUID: String?) -> String? {
        stop(restoreTo: nil)
        guard let bh = AudioDevice.blackHole() else {
            return "BlackHole non trovato: installalo e riapri EQPec."
        }
        bridgeName = bh.name
        let outs = AudioDevice.all().filter { $0.isRealOutput || (testMode && $0.outputs > 0 && $0.uid != bh.uid) }
        guard let out = outs.first(where: { $0.uid == outputUID }) ?? outs.first(where: { $0.isBuiltIn }) ?? outs.first else {
            return "Nessuna uscita audio trovata."
        }
        prepareOutput(out)   // 0.13.0: frequenza nativa e bit dell'uscita (o come prima)
        // stessa frequenza su BlackHole e uscita: la correzione deriva lavora solo sui ppm
        let rate = out.nominalRate > 0 ? out.nominalRate : 48000
        // 0.40.3 a 96 kHz lo stesso numero di campioni dura la meta': il Mac faceva dei fermi. Si tiene lo stesso tempo
        // 0.49.0 ma i calcoli a 96 kHz sono anche il doppio: con lo stesso tempo si arrivava al limite (11,8 ms su 10,7). Tempo doppio
        if rate > 50000 { bufferFrames = min(4096, bufferFrames * (rate > 100000 ? 8 : 4)) }
        if bh.nominalRate != rate {
            CA.set(bh.id, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(rate))
        }
        // 0.13.7 Bluetooth: niente aggregato (il Mac vi aggiunge i margini del Bluetooth anche all'ingresso)
        if (out.isBluetooth || forceSplit) && !UserDefaults.standard.bool(forKey: "btAggregate") {
            return startSplit(bh: bh, out: out, rate: rate)
        }

        // 0.19.0 orologio agganciato (se scelto e se il ponte lo permette): niente correzione della deriva sul ponte
        var lockClock = false
        if UserDefaults.standard.bool(forKey: "clockLock") && !clockSuspended {
            lockClock = clock.prepare(driver: bh.id)
            Log.write(lockClock ? "orologio agganciato: pronto" : "orologio agganciato non disponibile: \(clock.status)")
        }
        let desc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "EQPec",
            kAudioAggregateDeviceUIDKey: "com.eqpec.aggregate." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: 1,
            kAudioAggregateDeviceMasterSubDeviceKey: out.uid,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: bh.uid, kAudioSubDeviceDriftCompensationKey: lockClock ? 0 : 1,
                 kAudioSubDeviceDriftCompensationQualityKey: 0x7F],
                [kAudioSubDeviceUIDKey: out.uid, kAudioSubDeviceDriftCompensationKey: 0],
            ],
        ]
        var newAgg: AudioDeviceID = 0
        let st = AudioHardwareCreateAggregateDevice(desc as CFDictionary, &newAgg)
        if bh.nominalRate != rate { Log.write("BlackHole resta a \(AudioDevice.byUID(bh.uid)?.nominalRate ?? 0) Hz, uscita a \(rate) Hz") }
        guard st == noErr, newAgg != 0 else {
            Log.write("aggregato non creato: errore \(st)"); clock.stop(); return "Non riesco a collegare BlackHole e \(out.name) (errore \(st))." }
        agg = newAgg
        // l'aggregato e' pronto quando mostra gli stream di entrambi
        for _ in 0..<40 {
            if CA.streamCount(agg, input: false) > 0 && CA.streamCount(agg, input: true) > 0 { break }
            usleep(50_000)
        }
        CA.set(agg, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, bufferFrames)
        bufferFrames = CA.get(agg, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, bufferFrames)
        sampleRate = CA.get(agg, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(rate))
        if sampleRate <= 0 { sampleRate = rate }
        eqc_set_sample_rate(dsp, sampleRate)

        // posizione degli stream di BlackHole (ingresso) e dell'uscita vera nell'aggregato,
        // nell'ordine reale dei sotto-dispositivi
        var inFirst = 0, outFirst = 0, inAcc = 0, outAcc = 0
        var foundIn = false, foundOut = false
        let subs = CA.ids(agg, kAudioAggregateDevicePropertyActiveSubDeviceList)
        for sd in subs {
            let sUID = CA.string(sd, kAudioDevicePropertyDeviceUID) ?? ""
            if sUID == bh.uid && !foundIn { inFirst = inAcc; foundIn = true }
            if sUID == out.uid && !foundOut { outFirst = outAcc; foundOut = true }
            inAcc += CA.streamCount(sd, input: true)
            outAcc += CA.streamCount(sd, input: false)
        }
        if !foundOut { outFirst = max(0, CA.streamCount(agg, input: false) - CA.streamCount(out.id, input: false)) }
        Log.write("avvio: BlackHole=\(bh.name) \(bh.nominalRate) Hz, uscita=\(out.name) \(out.nominalRate) Hz, aggregato \(sampleRate) Hz buffer \(bufferFrames); sottodispositivi=\(subs.count) in-stream \(CA.streamCount(agg, input: true)) (BlackHole dal \(inFirst)) out-stream \(CA.streamCount(agg, input: false)) (uscita dal \(outFirst))")
        guard let h = eqc_hal_create(dsp, Int32(inFirst), Int32(outFirst)) else { destroyAggregate(); return "Memoria insufficiente." }
        eqc_hal_set_rate(h, sampleRate)
        eqc_hal_set_trim(h, Float(pow(10, trimFor(out.uid) / 20)), 1)   // 0.44.0
        hal = h
        var pid: AudioDeviceIOProcID?
        var err = AudioDeviceCreateIOProcID(agg, eqc_hal_ioproc, UnsafeMutableRawPointer(h), &pid)
        if err == noErr, let pid = pid {
            procID = pid
            err = AudioDeviceStart(agg, pid)
        }
        if err == noErr && lockClock { clock.start(output: out.id, rate: sampleRate) }   // 0.19.0
        guard err == noErr else {
            Log.write("AudioDeviceStart errore \(err)")
            stop(restoreTo: nil)
            return "L'audio non parte (errore \(err))."
        }
        input = bh
        output = out
        overloads = 0; overloadTimes = []; autoRaised = 0   // 0.42.1 overloadLog resta: un riavvio non cancella i fermi
        running = true
        listen(agg, kAudioDeviceProcessorOverload) { [weak self] in
            guard let self = self else { return }
            self.overloads += 1
            self.overloadLog.append(Date())
            // 0.13.3: raffica di fermi (8 in 3 secondi, es. a inizio brano con l'uscita del Mac): buffer x2, fino a 2048, solo per questa sessione
            let now = Date(); self.overloadTimes = self.overloadTimes.filter { now.timeIntervalSince($0) < 3 } + [now]
            if self.overloadTimes.count >= 8 && self.bufferFrames < 4096 && self.agg != 0 {
                let want = min(4096, self.bufferFrames * 2)
                CA.set(self.agg, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, want)
                let got: UInt32 = CA.get(self.agg, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, self.bufferFrames)
                Log.write("fermi a raffica (\(self.overloadTimes.count) in 3 s): buffer \(self.bufferFrames) -> \(got) per questa sessione")
                if got > self.bufferFrames { self.bufferFrames = got; self.autoRaised += 1
                    self.onNote?("Troppi fermi: buffer alzato a \(got) campioni (più sicuro, poco più ritardo)") }
                self.overloadTimes = []
            }
            if self.overloads <= 50 {
                let music = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.apple.Music" }
                Log.write("fermo (sovraccarico) n. \(self.overloads) | EQPec ha usato al massimo \(String(format: "%.1f", self.takeMaxMs())) ms su \(String(format: "%.1f", Double(self.bufferFrames) / max(1, self.sampleRate) * 1000)) ms | Musica aperta \(music)")
            }
        }
        // si riparte solo se la frequenza e' cambiata davvero (il Bluetooth manda avvisi anche senza cambi)
        let myRate = sampleRate
        func rateOf(_ id: AudioObjectID) -> Double { Double(CA.get(id, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(0))) }
        listen(bh.id, kAudioDevicePropertyNominalSampleRate) { [weak self] in
            let r = rateOf(bh.id); if abs(r - myRate) > 1 { self?.onRestartNeeded?("il ponte ha cambiato frequenza: \(r) Hz") } }
        let aggID = agg
        listen(aggID, kAudioDevicePropertyNominalSampleRate) { [weak self] in
            let r = rateOf(aggID); if abs(r - myRate) > 1 { self?.onRestartNeeded?("il collegamento ha cambiato frequenza: \(r) Hz") } }
        listen(out.id, kAudioDevicePropertyNominalSampleRate) { [weak self] in
            let r = rateOf(out.id); if abs(r - myRate) > 1 { self?.onRestartNeeded?("l'uscita ha cambiato frequenza: \(r) Hz") } }
        if manageSystemOutput && AudioDevice.defaultOutput() != bh.id {
            let ok = AudioDevice.setDefaultOutput(bh.id)
            Log.write("uscita del Mac -> BlackHole: \(ok ? "ok" : "NON riuscito")")
        }
        return nil
    }

    /// 0.13.7 Bluetooth: il ponte e l'uscita lavorano ognuno col suo IOProc; in mezzo una coda corta con ricampionatore
    private func startSplit(bh: AudioDevice, out: AudioDevice, rate: Double) -> String? {
        for _ in 0..<30 where abs(bh.nominalRate - rate) > 1 { usleep(50_000) }
        guard abs(bh.nominalRate - rate) < 1 else {
            Log.write("Bluetooth: il ponte resta a \(bh.nominalRate) Hz, uscita a \(rate) Hz")
            return "Il ponte non va a \(Int(rate)) Hz come \(out.name)."
        }
        CA.set(bh.id, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, bufferFrames)
        let inB: UInt32 = CA.get(bh.id, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, bufferFrames)
        CA.set(out.id, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, bufferFrames)
        let outB: UInt32 = CA.get(out.id, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, bufferFrames)
        bufferFrames = inB; outBufferFrames = outB
        sampleRate = rate
        eqc_set_sample_rate(dsp, sampleRate)
        guard let h = eqc_hal_create(dsp, 0, 0) else { return "Memoria insufficiente." }
        eqc_hal_set_rate(h, sampleRate)
        eqc_hal_set_trim(h, Float(pow(10, trimFor(out.uid) / 20)), 1)   // 0.44.0
        eqc_hal_split_setup(h, Int32(inB), Int32(outB))
        hal = h
        split = true; splitIn = bh.id; splitOut = out.id
        var pin: AudioDeviceIOProcID?, pout: AudioDeviceIOProcID?
        var err = AudioDeviceCreateIOProcID(bh.id, eqc_hal_ioproc_in, UnsafeMutableRawPointer(h), &pin)
        if err == noErr, let p = pin { procIn = p; streamsOff(bh.id, p, input: false) }
        if err == noErr { err = AudioDeviceCreateIOProcID(out.id, eqc_hal_ioproc_out, UnsafeMutableRawPointer(h), &pout) }
        if err == noErr, let p = pout { procOut = p; streamsOff(out.id, p, input: true) }   // mai il microfono della cuffia (resta in alta qualita')
        if err == noErr, let p = procIn { err = AudioDeviceStart(bh.id, p) }
        if err == noErr, let p = procOut { err = AudioDeviceStart(out.id, p) }
        guard err == noErr else {
            Log.write("Bluetooth separato: errore \(err)")
            stop(restoreTo: nil)
            return "L'audio non parte (errore \(err))."
        }
        Log.write("avvio Bluetooth separato (senza aggregato): ponte \(bh.name) \(bh.nominalRate) Hz buffer \(inB), uscita \(out.name) \(out.nominalRate) Hz buffer \(outB), coda \(Int(splitInfo().target)) campioni")
        input = bh
        output = out
        overloads = 0; overloadTimes = []; autoRaised = 0   // 0.42.1 overloadLog resta: un riavvio non cancella i fermi
        running = true
        for dev in [bh.id, out.id] {
            listen(dev, kAudioDeviceProcessorOverload) { [weak self] in
                guard let self = self else { return }
                self.overloads += 1
            self.overloadLog.append(Date())
                if self.overloads <= 50 { Log.write("fermo (sovraccarico) n. \(self.overloads) sul \(dev == bh.id ? "ponte" : "Bluetooth") | coda \(Int(self.splitInfo().fill))/\(Int(self.splitInfo().target)), vuoti \(self.splitInfo().under)") }
            }
        }
        let myRate = sampleRate
        func rateOf(_ id: AudioObjectID) -> Double { Double(CA.get(id, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(0))) }
        listen(bh.id, kAudioDevicePropertyNominalSampleRate) { [weak self] in
            let r = rateOf(bh.id); if abs(r - myRate) > 1 { self?.onRestartNeeded?("il ponte ha cambiato frequenza: \(r) Hz") } }
        listen(out.id, kAudioDevicePropertyNominalSampleRate) { [weak self] in
            let r = rateOf(out.id); if abs(r - myRate) > 1 { self?.onRestartNeeded?("l'uscita ha cambiato frequenza: \(r) Hz") } }
        if manageSystemOutput && AudioDevice.defaultOutput() != bh.id {
            let ok = AudioDevice.setDefaultOutput(bh.id)
            Log.write("uscita del Mac -> BlackHole: \(ok ? "ok" : "NON riuscito")")
        }
        return nil
    }
    /// spegne per il nostro IOProc gli stream che non servono (uscite del ponte, microfono della cuffia)
    private func streamsOff(_ dev: AudioDeviceID, _ proc: @escaping AudioDeviceIOProcID, input: Bool) {
        let n = CA.streamCount(dev, input: input)
        guard n > 0 else { return }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyIOProcStreamUsage,
                                              mScope: input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput, mElement: 0)
        let size = 12 + 4 * n
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size + 8, alignment: 8)
        defer { raw.deallocate() }
        memset(raw, 0, size + 8)
        raw.storeBytes(of: unsafeBitCast(proc, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        raw.storeBytes(of: UInt32(n), toByteOffset: 8, as: UInt32.self)
        let st = AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(size), raw)
        Log.write("stream \(input ? "d'ingresso" : "d'uscita") spenti per EQPec su \(CA.string(dev, kAudioDevicePropertyDeviceUID) ?? "?"): \(n) (\(st == noErr ? "ok" : "errore \(st)"))")
    }

    /// Ferma l'audio. Se restoreTo e' dato, rimette quell'uscita come uscita del Mac.
    func stop(restoreTo uid: String?) {
        gen += 1
        if running { declareLatency(ms: 0) }
        for (obj, a, block) in listeners {
            var aa = a
            AudioObjectRemovePropertyListenerBlock(obj, &aa, DispatchQueue.main, block)
        }
        listeners.removeAll()
        if let pid = procID {
            AudioDeviceStop(agg, pid)
            AudioDeviceDestroyIOProcID(agg, pid)
            procID = nil
        }
        if let p = procOut { AudioDeviceStop(splitOut, p); AudioDeviceDestroyIOProcID(splitOut, p); procOut = nil }
        if let p = procIn { AudioDeviceStop(splitIn, p); AudioDeviceDestroyIOProcID(splitIn, p); procIn = nil }
        split = false; splitIn = 0; splitOut = 0; outBufferFrames = 0
        destroyAggregate()
        clock.stop()   // 0.19.0 il ponte torna all'orologio fisso
        if let h = hal { eqc_hal_destroy(h); hal = nil }
        running = false
        if uid != nil { restoreOriginals() }   // spento o uscita da EQPec: frequenza e bit dell'uscita come li avevamo trovati
        if manageSystemOutput, let uid = uid, let dev = AudioDevice.byUID(uid), dev.isRealOutput {
            AudioDevice.setDefaultOutput(dev.id)
        }
    }

    private func destroyAggregate() {
        if agg != 0 { AudioHardwareDestroyAggregateDevice(agg); agg = 0 }
    }

    /// Ascolta volume e muto di un dispositivo (ponte o uscita vera). Si toglie da solo con stop().
    func watchVolume(of dev: AudioDevice, _ action: @escaping () -> Void) {
        var addrs: [AudioObjectPropertyAddress] = [0, 1, 2].map {
            AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioDevicePropertyScopeOutput, mElement: $0) }
        addrs.append(AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: 0))
        for a in addrs {
            var aa = a
            guard AudioObjectHasProperty(dev.id, &aa) else { continue }
            let g = gen
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in if self?.gen == g { action() } }
            if AudioObjectAddPropertyListenerBlock(dev.id, &aa, DispatchQueue.main, block) == noErr {
                listeners.append((dev.id, a, block))
            }
        }
    }

    /// 0.44.0 massimo verso il DAC (dB, mai sopra 0), ricordato per ogni dispositivo
    func trimFor(_ uid: String) -> Double { max(-20, min(0, (UserDefaults.standard.dictionary(forKey: "outMax") as? [String: Double])?[uid] ?? 0)) }
    var trimDb: Double { output.map { trimFor($0.uid) } ?? 0 }
    func setTrim(_ db: Double) {
        guard let o = output else { return }
        var m = UserDefaults.standard.dictionary(forKey: "outMax") as? [String: Double] ?? [:]
        m[o.uid] = db; UserDefaults.standard.set(m, forKey: "outMax")
        if let h = hal { eqc_hal_set_trim(h, Float(pow(10, trimDb / 20)), 0) }
    }
    /// Volume applicato da EQPec all'ingresso (lineare, 1 = intatto).
    func setVolumeGain(_ g: Float) { if let h = hal { eqc_hal_set_volume(h, g) } }
    var volumeGain: Float { hal.map { eqc_hal_volume($0) } ?? 0 }

    /// Dichiara al Mac il ritardo vero dell'uscita del ponte (solo driver EQPec 4+): i video restano in sincrono.
    @discardableResult
    func declareLatency(ms: Double) -> Bool {
        guard let b = input, b.isEQPecDriver else { return false }
        var a = AudioObjectPropertyAddress(mSelector: 0x65716C74 /* 'eqlt' */, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        guard AudioObjectHasProperty(b.id, &a) else { return false }
        let frames = Int32(max(0, min(2000, ms)) * max(8000, sampleRate) / 1000)
        var num: CFNumber = NSNumber(value: frames) as CFNumber
        let st = withUnsafeMutablePointer(to: &num) {
            AudioObjectSetPropertyData(b.id, &a, 0, nil, UInt32(MemoryLayout<CFNumber>.size), $0)
        }
        return st == noErr
    }
    /// Ritardo che il ponte dichiara oggi in uscita (ms).
    var declaredLatencyMs: Double {
        guard let b = input else { return 0 }
        return Double(CA.get(b.id, kAudioDevicePropertyLatency, kAudioDevicePropertyScopeOutput, UInt32(0))) / max(8000, sampleRate) * 1000
    }

    private func listen(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ action: @escaping () -> Void) {
        let a = CA.addr(sel)
        let g = gen
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in if self?.gen == g { action() } }
        var aa = a
        if AudioObjectAddPropertyListenerBlock(obj, &aa, DispatchQueue.main, block) == noErr {
            listeners.append((obj, a, block))
        }
    }
}

/// Ascolta i cambi di sistema (dispositivi collegati/scollegati, uscita del Mac cambiata).
final class SystemWatcher {
    private var blocks: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    init(devicesChanged: @escaping () -> Void, defaultOutputChanged: @escaping () -> Void) {
        add(kAudioHardwarePropertyDevices, devicesChanged)
        add(kAudioHardwarePropertyDefaultOutputDevice, defaultOutputChanged)
    }
    private func add(_ sel: AudioObjectPropertySelector, _ f: @escaping () -> Void) {
        var a = CA.addr(sel)
        let b: AudioObjectPropertyListenerBlock = { _, _ in f() }
        if AudioObjectAddPropertyListenerBlock(CA.system, &a, DispatchQueue.main, b) == noErr { blocks.append((a, b)) }
    }
}

/// Registro semplice: ~/Library/Logs/EQPec.log
enum Log {
    static let url: URL = {
        let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/EQPec.log")
        if let a = try? FileManager.default.attributesOfItem(atPath: u.path), (a[.size] as? Int ?? 0) > 1_000_000 {
            let old = u.deletingPathExtension().appendingPathExtension("vecchio.log")   // 0.43.1 non si butta: serve per capire cosa e' successo ieri
            try? FileManager.default.removeItem(at: old); try? FileManager.default.moveItem(at: u, to: old)
        }
        return u
    }()
    static func write(_ s: String) {
        let line = "\(Date()) \(s)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

extension AudioDevice {
    /// Volume di BlackHole (tasti volume del Mac), 0..1, e muto.
    var outputVolume: Float? {
        for el: UInt32 in [0, 1] {
            var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioDevicePropertyScopeOutput, mElement: el)
            var v: Float32 = 0; var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectHasProperty(id, &a), AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr { return v }
        }
        return nil
    }
    /// Volume hardware dell'uscita (0..1): canale principale, altrimenti media di sinistro/destro.
    var hwVolume: Float? {
        get {
            var vals: [Float] = []
            for el: UInt32 in [0, 1, 2] {
                var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioDevicePropertyScopeOutput, mElement: el)
                var v: Float32 = 0; var size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectHasProperty(id, &a), AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr {
                    if el == 0 { return v }
                    vals.append(v)
                }
            }
            return vals.isEmpty ? nil : vals.reduce(0, +) / Float(vals.count)
        }
    }
    @discardableResult
    func setHwVolume(_ v: Float) -> Bool {
        var done = false
        for el: UInt32 in [0, 1, 2] {
            var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioDevicePropertyScopeOutput, mElement: el)
            var settable: DarwinBoolean = false
            guard AudioObjectHasProperty(id, &a), AudioObjectIsPropertySettable(id, &a, &settable) == noErr, settable.boolValue else { continue }
            var x = Float32(max(0, min(1, v)))
            if AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &x) == noErr { done = true }
            if el == 0 && done { break }
        }
        // togli il muto
        var m = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: 0)
        var zero: UInt32 = 0
        if AudioObjectHasProperty(id, &m) { AudioObjectSetPropertyData(id, &m, 0, nil, UInt32(MemoryLayout<UInt32>.size), &zero) }
        return done
    }
    /// Il volume dell'uscita si puo' cambiare da programma?
    var volumeSettable: Bool {
        for el: UInt32 in [0, 1, 2] {
            var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioDevicePropertyScopeOutput, mElement: el)
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(id, &a), AudioObjectIsPropertySettable(id, &a, &settable) == noErr, settable.boolValue { return true }
        }
        return false
    }
    /// Imposta solo il volume (0..1), senza toccare il muto.
    @discardableResult
    func setVolumeScalar(_ v: Float) -> Bool {
        var done = false
        for el: UInt32 in [0, 1, 2] {
            var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioDevicePropertyScopeOutput, mElement: el)
            var settable: DarwinBoolean = false
            guard AudioObjectHasProperty(id, &a), AudioObjectIsPropertySettable(id, &a, &settable) == noErr, settable.boolValue else { continue }
            var x = Float32(max(0, min(1, v)))
            if AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &x) == noErr { done = true }
            if el == 0 && done { break }
        }
        return done
    }
    var isMuted: Bool {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: 0)
        var v: UInt32 = 0; var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectHasProperty(id, &a) && AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr && v != 0
    }
}


/// Volume come eqMac. Il ponte (uscita del Mac) passa il suono intatto; i tasti del Mac cambiano il suo volume e
/// EQPec lo porta sulle cuffie vere; i tasti delle cuffie (AirPods) cambiano le cuffie e EQPec aggiorna il Mac.
/// Se le cuffie non hanno volume regolabile, EQPec abbassa il suono lui stesso. Un solo volume, mai moltiplicato.
/// Sicurezza: all'avvio il volume vero non si tocca mai; non si alza mai di piu' di 20 punti in un colpo.
final class VolumeLink {
    let audio: AudioEngine
    var onChange: (() -> Void)?
    private(set) var hwMode = false          // il volume sta sulle cuffie vere (sincronizzato col Mac)
    private(set) var bridgeApplies = true    // vecchio driver o BlackHole: il ponte abbassa da solo il suono
    init(audio: AudioEngine) { self.audio = audio }

    /// Curva del ponte (come BlackHole): 0..1 -> -64..0 dB.
    static func lin(_ s: Float) -> Float { s <= 0 ? 0 : powf(10, (min(1, s) * 64 - 64) / 20) }

    /// Da chiamare a ogni avvio dell'audio. driverVersion = versione del driver EQPec installato.
    /// preVolume = volume vero dell'uscita letto PRIMA di avviare l'audio: e' quello che l'utente ha scelto e non va mai cambiato.
    func attach(driverVersion: Int, preVolume: Float? = nil) {
        guard let b = audio.input, let o = audio.output else { return }
        if let p0 = preVolume, let now = o.hwVolume, abs(now - p0) > 0.01, o.volumeSettable {
            o.setVolumeScalar(p0)   // qualcosa (il Mac o un driver) lo ha mosso durante l'avvio: torna com'era
            Log.write("volume: l'uscita e' passata da \(pct(p0)) a \(pct(now)) durante l'avvio, rimessa a \(pct(p0))")
        }
        bridgeApplies = !(b.isEQPecDriver && driverVersion >= 4)
        hwMode = false
        if o.volumeSettable, let r = o.hwVolume {
            // il Mac mostra il volume delle cuffie: il ponte prende quel valore, le cuffie restano come sono
            b.setVolumeScalar(r)
            if let rb = b.outputVolume, abs(rb - r) < 0.01 { hwMode = true }
            else { Log.write("volume: il ponte non accetta \(Int(r * 100))%, uso il volume dentro EQPec") }
        }
        audio.watchVolume(of: b) { [weak self] in self?.bridgeChanged() }
        audio.watchVolume(of: o) { [weak self] in self?.outputChanged() }
        update()
        Log.write("volume: \(hwMode ? "sulle cuffie vere" : "dentro EQPec") · uscita \(pct(o.hwVolume)) · Mac \(pct(b.outputVolume)) · ponte \(bridgeApplies ? "vecchio (compenso)" : "intatto") · guadagno \(String(format: "%.2f", audio.volumeGain))")
    }

    private func pct(_ v: Float?) -> String { v.map { "\(Int(($0 * 100).rounded()))%" } ?? "fisso" }

    /// Prima di fermare EQPec: le cuffie vere restano esattamente al volume che il Mac mostrava (mai piu' alto).
    func detach() {
        guard let b = audio.input, let o = audio.output, o.volumeSettable, let r = o.hwVolume, let bv = b.outputVolume else { return }
        if hwMode && bv < r - 0.004 { o.setVolumeScalar(bv); Log.write("volume: allo spegnimento le cuffie restano a \(pct(bv))") }
        else { Log.write("volume: allo spegnimento le cuffie restano a \(pct(r)) (Mac \(pct(bv)))") }
    }

    /// Tasti del Mac (o cursore di EQPec): il nuovo valore va sulle cuffie vere.
    func bridgeChanged() {
        if hwMode, let b = audio.input?.outputVolume, let o = audio.output, let r = o.hwVolume, abs(b - r) > 0.004 {
            let want = b > r + 0.2 ? r + 0.2 : b   // sicurezza: mai un salto in su piu' grande di 20 punti
            o.setVolumeScalar(want)
            if want != b { Log.write("volume: salto troppo grande (\(pct(r)) -> \(pct(b))), fermo a \(pct(want))"); audio.input?.setVolumeScalar(want) }
        }
        update()
    }

    /// Tasti delle cuffie (AirPods) o Centro di controllo: il Mac si allinea.
    func outputChanged() {
        if hwMode, let r = audio.output?.hwVolume, let b = audio.input, let bv = b.outputVolume, abs(bv - r) > 0.004 {
            b.setVolumeScalar(r)
        }
        update()
    }

    /// Guadagno dentro EQPec: 1 se il volume sta sulle cuffie; altrimenti la curva del Mac.
    /// Con un vecchio driver che abbassa gia' il suono, compenso (il totale non supera mai il suono originale).
    func update() {
        guard let b = audio.input else { return }
        let sb = b.outputVolume ?? 1
        var g: Float
        if b.isMuted { g = 0 }
        else {
            let wanted: Float = hwMode ? 1 : Self.lin(sb)
            let applied: Float = bridgeApplies ? Self.lin(sb) : 1
            g = applied > 1e-4 ? min(100, wanted / applied) : 1
        }
        audio.setVolumeGain(g)
        onChange?()
    }

    /// Valore da mostrare (0..1): e' il volume del Mac.
    var shown: Float { audio.input?.outputVolume ?? 1 }
    /// Cursore di EQPec: come premere i tasti del Mac.
    func userSet(_ v: Float) { audio.input?.setVolumeScalar(v); bridgeChanged() }
}
