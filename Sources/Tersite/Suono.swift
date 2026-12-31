import AVFoundation
import TersCore

/// Un suono intero in memoria, stereo
final class Suono {
    var l: [Float], r: [Float]
    let rate: Double
    let name: String
    let url: URL?          // il file da cui viene (nil = registrato adesso)
    let hasVideo: Bool
    var report = ters_report()

    init(l: [Float], r: [Float], rate: Double, name: String, url: URL?, hasVideo: Bool) {
        self.l = l; self.r = r; self.rate = rate; self.name = name; self.url = url; self.hasVideo = hasVideo
    }
    func analyze() {
        var q = ters_report(); let n = l.count
        _ = ters_analyze(l, r, n, rate, &q)
        report = q
    }

    var bands: [Double] { withUnsafeBytes(of: report.band_db) { Array($0.bindMemory(to: Double.self)) } }
    var bandsA: [Double] { withUnsafeBytes(of: report.band_a_db) { Array($0.bindMemory(to: Double.self)) } }
    var tones: [(hz: Double, db: Double)] {
        let f: [Double] = withUnsafeBytes(of: report.tone_hz) { Array($0.bindMemory(to: Double.self)) }
        let g: [Double] = withUnsafeBytes(of: report.tone_db) { Array($0.bindMemory(to: Double.self)) }
        var out: [(hz: Double, db: Double)] = []
        for i in 0..<Int(report.tones) { out.append((hz: f[i], db: g[i])) }
        return out
    }

    static let maxMinutes = 20.0

    /// legge l'audio di un file audio o video che macOS sa aprire
    static func load(_ url: URL) throws -> Suono {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = asset.tracks(withMediaType: .audio).first else { throw Guaio("In questo file non trovo audio che il Mac sappia leggere. Vanno bene mp4, mov, m4a, mp3, wav, aiff; non mkv e webm.") }
        guard CMTimeGetSeconds(asset.duration) <= maxMinutes * 60 else { throw Guaio("Il file dura più di \(Int(maxMinutes)) minuti: per ora Tersite ne legge al massimo \(Int(maxMinutes)). Taglialo in pezzi con QuickTime.") }
        var rate = 48000.0
        if let f0 = track.formatDescriptions.first {
            let fd = f0 as! CMFormatDescription
            if let d = CMAudioFormatDescriptionGetStreamBasicDescription(fd) { rate = d.pointee.mSampleRate }
        }
        if rate < 8000 || rate > 192000 { rate = 48000 }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 2, AVSampleRateKey: rate])
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { throw Guaio("Il Mac non riesce a leggere l'audio di questo file.") }
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? Guaio("Il Mac non riesce a leggere l'audio di questo file.") }
        var l: [Float] = [], r: [Float] = []
        var buf: [Float] = []
        while let sb = out.copyNextSampleBuffer() {
            guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
            let bytes = CMBlockBufferGetDataLength(bb), n = bytes / 4
            if buf.count < n { buf = [Float](repeating: 0, count: n) }
            let ok: OSStatus = buf.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: bytes, destination: $0.baseAddress!) }
            if ok != noErr { continue }
            var i = 0
            while i + 1 < n { l.append(buf[i]); r.append(buf[i + 1]); i += 2 }
        }
        if reader.status == .failed { throw reader.error ?? Guaio("Lettura interrotta.") }
        guard l.count > 4096 else { throw Guaio("Il suono è troppo corto.") }
        let s = Suono(l: l, r: r, rate: rate, name: url.lastPathComponent, url: url, hasVideo: !asset.tracks(withMediaType: .video).isEmpty)
        s.analyze()
        return s
    }

    /// una copia riparata; il suono di partenza non cambia
    func repaired(_ o: ters_opts, progress: @escaping (Double) -> Void) -> (Suono, Double) {
        let s = Suono(l: l, r: r, rate: rate, name: name, url: url, hasVideo: hasVideo)
        var opt = o, gain = 0.0
        let box = Box(progress)
        let ctx = Unmanaged.passRetained(box)
        var a = l, b = r; let n = a.count
        _ = ters_process(&a, &b, n, rate, &opt, &gain, { v, c in
            guard let c = c else { return }
            Unmanaged<Box>.fromOpaque(c).takeUnretainedValue().f(v)
        }, ctx.toOpaque())
        ctx.release()
        s.l = a; s.r = b
        s.analyze()
        return (s, gain)
    }
    private final class Box { let f: (Double) -> Void; init(_ f: @escaping (Double) -> Void) { self.f = f } }

    /// wav a 24 bit
    func writeWav(_ to: URL) throws {
        let n = l.count
        var d = Data(capacity: 44 + n * 6)
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + n * 6)); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(2); u32(UInt32(rate)); u32(UInt32(rate) * 6); u16(6); u16(24)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(n * 6))
        var b = [UInt8](repeating: 0, count: n * 6)
        for i in 0..<n {
            let a = Int32(max(-1, min(1, l[i])) * 8388607), c = Int32(max(-1, min(1, r[i])) * 8388607), k = i * 6
            b[k] = UInt8(truncatingIfNeeded: a); b[k + 1] = UInt8(truncatingIfNeeded: a >> 8); b[k + 2] = UInt8(truncatingIfNeeded: a >> 16)
            b[k + 3] = UInt8(truncatingIfNeeded: c); b[k + 4] = UInt8(truncatingIfNeeded: c >> 8); b[k + 5] = UInt8(truncatingIfNeeded: c >> 16)
        }
        d.append(contentsOf: b)
        try d.write(to: to, options: .atomic)
    }

    /// video con l'audio nuovo: le immagini si copiano cosi' come sono
    func writeVideo(_ to: URL, done: @escaping (Error?) -> Void) {
        guard let src = url else { done(Guaio("Manca il video di partenza.")); return }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tersite-\(UUID().uuidString).wav")
        do {
            try writeWav(tmp)
            let v = AVURLAsset(url: src), a = AVURLAsset(url: tmp), mix = AVMutableComposition()
            guard let vt = v.tracks(withMediaType: .video).first, let at = a.tracks(withMediaType: .audio).first,
                  let mv = mix.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                  let ma = mix.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Guaio("Non riesco a rimontare il video.") }
            try mv.insertTimeRange(vt.timeRange, of: vt, at: vt.timeRange.start)
            mv.preferredTransform = vt.preferredTransform
            let start: CMTime = v.tracks(withMediaType: .audio).first?.timeRange.start ?? .zero
            try ma.insertTimeRange(CMTimeRange(start: .zero, duration: a.duration), of: at, at: start)
            guard let ex = AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetPassthrough) else { throw Guaio("Non riesco a salvare il video.") }
            try? FileManager.default.removeItem(at: to)
            ex.outputURL = to; ex.outputFileType = .mov
            ex.exportAsynchronously {
                try? FileManager.default.removeItem(at: tmp)
                let e: Error? = ex.status == .completed ? nil : (ex.error ?? Guaio("Salvataggio non riuscito."))
                DispatchQueue.main.async { done(e) }
            }
        } catch { try? FileManager.default.removeItem(at: tmp); done(error) }
    }
}

struct Guaio: LocalizedError {
    let t: String
    init(_ t: String) { self.t = t }
    var errorDescription: String? { t }
}
