// 0.19.0 Orologio agganciato: il ponte EQPec (driver da BlackHole) ha un orologio regolabile.
// EQPec lo tiene agganciato all'orologio dell'uscita vera (come un PLL): cosi' l'aggregato non deve piu' ricalcolare
// il segnale (niente correzione della deriva, niente ricampionamento): il percorso puo' restare bit perfect.
// Se l'aggancio non regge, si torna da soli alla correzione della deriva di macOS.
import Foundation
import CoreAudio

final class ClockLock {
    private(set) var active = false
    private(set) var errorSamples = 0.0     // quanto il ponte e' avanti (+) o indietro (−) rispetto all'uscita, in campioni
    private(set) var ppm = 0.0              // correzione dell'orologio del ponte, parti per milione
    private(set) var status = "spento"
    /// 0.20.0 agganciato DAVVERO: misurato da almeno 15 s, misura fresca, scarto piccolo e fermo
    var locked: Bool { active && goodCount >= 20 && Date().timeIntervalSince(lastMeasure) < 2 }
    private var goodCount = 0, misses = 0, lastMeasure = Date.distantPast, startedClocks = false
    var onFail: ((String) -> Void)?

    private var drv: AudioDeviceID = 0, out: AudioDeviceID = 0
    private var clockCtl: AudioObjectID = 0, pitchCtl: AudioObjectID = 0
    private var fs = 48000.0
    private var timer: DispatchSourceTimer?
    private var ref: (d: Double, o: Double, h: UInt64)? = nil
    private var integ = 0.0, steps = 0
    private var ticksPerSec = 1e9

    /// trova i comandi dell'orologio del ponte; prima di creare l'aggregato. Ritorna false se il ponte non li ha.
    func prepare(driver: AudioDeviceID) -> Bool {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        ticksPerSec = 1e9 * Double(tb.denom) / Double(tb.numer)
        drv = driver
        func controls(_ cls: AudioClassID) -> [AudioObjectID] {
            CA.ids(driver, kAudioObjectPropertyOwnedObjects).filter { CA.get($0, kAudioObjectPropertyClass, kAudioObjectPropertyScopeGlobal, AudioClassID(0)) == cls }
        }
        guard let cs = controls(kAudioClockSourceControlClassID).first else { status = "il ponte non ha l'orologio regolabile"; return false }
        clockCtl = cs
        // orologio «regolabile»: il ponte accende il comando di intonazione (lo fa con un cambio di configurazione, un attimo)
        CA.set(cs, kAudioSelectorControlPropertyCurrentItem, kAudioObjectPropertyScopeGlobal, UInt32(1))
        for _ in 0..<40 {
            if let p = controls(kAudioStereoPanControlClassID).first { pitchCtl = p; break }
            usleep(50_000)
        }
        guard pitchCtl != 0 else {
            CA.set(cs, kAudioSelectorControlPropertyCurrentItem, kAudioObjectPropertyScopeGlobal, UInt32(0))
            status = "il ponte non risponde al comando dell'orologio"; return false
        }
        setPitch(ratio: 1)
        return true
    }

    /// parte quando l'aggregato suona: confronta di continuo il ponte con l'uscita e corregge
    func start(output: AudioDeviceID, rate: Double) {
        guard pitchCtl != 0 else { return }
        out = output; fs = rate; ref = nil; integ = 0; errorSamples = 0; ppm = 0
        goodCount = 0; misses = 0; lastMeasure = .distantPast
        // 0.20.0 senza questo il Mac puo' non dare l'ora dei due dispositivi (l'aggregato non basta): si avviano senza suonare niente
        let e1 = AudioDeviceStart(drv, nil), e2 = AudioDeviceStart(out, nil)
        startedClocks = true
        Log.write("orologio agganciato: avvio ponte \(e1) uscita \(e2)")
        active = true; status = "aggancio in corso, non ancora misurato"
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
        t.schedule(deadline: .now() + 1.0, repeating: 0.25)
        t.setEventHandler { [weak self] in self?.step() }
        t.resume(); timer = t
    }

    /// spegne l'aggancio e rimette l'orologio fisso del ponte (per gli altri programmi)
    func stop() {
        timer?.cancel(); timer = nil
        if startedClocks { AudioDeviceStop(drv, nil); AudioDeviceStop(out, nil); startedClocks = false }
        goodCount = 0
        if pitchCtl != 0 { setPitch(ratio: 1) }
        if clockCtl != 0 { CA.set(clockCtl, kAudioSelectorControlPropertyCurrentItem, kAudioObjectPropertyScopeGlobal, UInt32(0)) }
        pitchCtl = 0; clockCtl = 0; active = false; status = "spento"
    }

    private func now(_ dev: AudioDeviceID) -> AudioTimeStamp? {
        var ts = AudioTimeStamp()
        guard AudioDeviceGetCurrentTime(dev, &ts) == noErr, ts.mFlags.contains(.sampleTimeValid), ts.mFlags.contains(.hostTimeValid) else { return nil }
        return ts
    }

    /// il ponte va a fs * ratio
    private func setPitch(ratio: Double) {
        // driver: tick per campione = T * (1 - 0,02 * (p - 0,5))  ->  velocita' = fs / (1 - 0,02 (p - 0,5))
        let p = 0.5 + (1 - 1 / ratio) / 0.02
        CA.set(pitchCtl, kAudioStereoPanControlPropertyValue, kAudioObjectPropertyScopeGlobal, Float32(max(0, min(1, p))))
    }

    private func step() {
        guard active else { return }
        guard let d = now(drv), let o = now(out) else {
            misses += 1; goodCount = 0
            if misses == 40 {   // 10 s senza misura: meglio la correzione di macOS che un orologio non controllato
                active = false; status = "non riesco a misurare i due orologi"
                Log.write("orologio agganciato: nessuna misura (ponte \(now(drv) != nil), uscita \(now(out) != nil))")
                DispatchQueue.main.async { [weak self] in self?.onFail?("Orologio agganciato: non riesco a misurare i due orologi, torno alla correzione di macOS") }
            }
            return
        }
        misses = 0; lastMeasure = Date()
        // le due posizioni riportate allo stesso istante (quello dell'uscita)
        let dAtO = d.mSampleTime + (Double(o.mHostTime) - Double(d.mHostTime)) / ticksPerSec * fs * (1 + ppm * 1e-6)
        guard let r = ref else { ref = (dAtO, o.mSampleTime, o.mHostTime); return }
        let e = (dAtO - r.d) - (o.mSampleTime - r.o)                 // campioni di scarto da quando si e' agganciato
        let secs = (Double(o.mHostTime) - Double(r.h)) / ticksPerSec
        // velocita' vera dell'uscita (media dall'inizio) e un po' di correzione della fase: lo scarto si chiude in ~20 s
        let outRate = secs > 2 ? (o.mSampleTime - r.o) / secs : fs
        integ = max(-200, min(200, integ + e * 0.25))
        let ratio = (outRate / fs) * (1 - e / (fs * 20) - integ / (fs * 400))
        let clamped = max(1 - 500e-6, min(1 + 500e-6, ratio))
        setPitch(ratio: clamped)
        errorSamples = e; ppm = (clamped - 1) * 1e6
        goodCount = abs(e) < 64 && secs > 10 ? goodCount + 1 : 0
        steps += 1
        if steps % 240 == 1 { Log.write(String(format: "orologio agganciato: scarto %.1f campioni, %.2f ppm, uscita %.4f Hz", e, ppm, outRate)) }
        status = locked ? String(format: "agganciato (scarto %.0f campioni, %+.1f ppm)", e, ppm) : String(format: "si sta agganciando (scarto %.0f campioni)", e)
        // non regge: meglio tornare alla correzione di macOS che avere salti nel suono
        if abs(e) > 3000 {
            let msg = String(format: "Orologio agganciato: non regge (scarto %.0f campioni), torno alla correzione di macOS", e)
            DispatchQueue.main.async { [weak self] in self?.onFail?(msg) }
            active = false
        }
    }
}

/// Prova automatica (0.20.0): l'uscita di prova ha un orologio che corre ~100 ppm in piu'. Il ponte deve agganciarsi e restarci.
func runClockSelfTest(outputName: String) -> Int32 {
    guard let out = AudioDevice.all().first(where: { $0.name.contains(outputName) }), let bh = AudioDevice.blackHole(), bh.uid != out.uid else { print("dispositivi non trovati: \(AudioDevice.all().map { $0.name })"); return 1 }
    func ctl(_ cls: AudioClassID) -> AudioObjectID? {
        CA.ids(out.id, kAudioObjectPropertyOwnedObjects).first { CA.get($0, kAudioObjectPropertyClass, kAudioObjectPropertyScopeGlobal, AudioClassID(0)) == cls }
    }
    guard let cs = ctl(kAudioClockSourceControlClassID) else { print("l'uscita di prova non ha l'orologio regolabile"); return 1 }
    CA.set(cs, kAudioSelectorControlPropertyCurrentItem, kAudioObjectPropertyScopeGlobal, UInt32(1)); usleep(1_500_000)
    if let p = ctl(kAudioStereoPanControlClassID) { print("uscita a +100 ppm: \(CA.set(p, kAudioStereoPanControlPropertyValue, kAudioObjectPropertyScopeGlobal, Float32(0.505)))") } else { print("niente comando di intonazione sull'uscita") }
    let old = UserDefaults.standard.bool(forKey: "clockLock")
    UserDefaults.standard.set(true, forKey: "clockLock"); defer { UserDefaults.standard.set(old, forKey: "clockLock") }
    let a = AudioEngine()
    print("ponte \(bh.name), uscita \(out.name)")
    if let e = a.startForTest(outputUID: out.uid) { print("avvio: \(e)"); return 2 }
    var lockedAt = -1, lost = 0, worst = 0.0
    for s in 1...150 {
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        if a.clock.locked { if lockedAt < 0 { lockedAt = s }; worst = max(worst, abs(a.clock.errorSamples)) } else if lockedAt >= 0 { lost += 1 }
        if s % 10 == 0 { print(String(format: "%3d s  scarto %8.2f  %+8.2f ppm  %@", s, a.clock.errorSamples, a.clock.ppm, a.clock.status)) }
    }
    let ppm = a.clock.ppm, ok = lockedAt >= 0 && lost == 0
    a.stop(restoreTo: nil)
    CA.set(cs, kAudioSelectorControlPropertyCurrentItem, kAudioObjectPropertyScopeGlobal, UInt32(0))
    print(String(format: "%@ agganciato dopo %d s, perso %d volte, scarto massimo %.2f campioni, %.1f ppm", ok ? "ok:" : "ERRORE:", lockedAt, lost, worst, ppm))
    return ok ? 0 : 3
}
