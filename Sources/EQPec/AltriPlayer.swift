// 0.36.5 il brano degli altri programmi (Qobuz, browser, VLC...): quello che il Mac mostra nel Centro di Controllo, «In riproduzione».
// Si vedono titolo, artista, disco e tempo, e funzionano i tasti; il formato non lo dichiara nessuno. Serve solo a mostrare: il suono non cambia.
import AppKit

final class OtherPlayer {
    private typealias InfoFn = @convention(c) (DispatchQueue, @escaping (NSDictionary?) -> Void) -> Void
    private typealias PidFn = @convention(c) (DispatchQueue, @escaping (Int32) -> Void) -> Void
    private typealias SendFn = @convention(c) (UInt32, NSDictionary?) -> Bool
    private var infoFn: InfoFn?, pidFn: PidFn?, sendFn: SendFn?
    private(set) var title = "", artist = "", album = "", app = "", playing = false, length = 0.0
    private(set) var art: Data?
    private var elapsed = 0.0, stamp = Date(), lastPlay = Date.distantPast, bundle = ""

    init() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW) else { return }
        if let p = dlsym(h, "MRMediaRemoteGetNowPlayingInfo") { infoFn = unsafeBitCast(p, to: InfoFn.self) }
        if let p = dlsym(h, "MRMediaRemoteGetNowPlayingApplicationPID") { pidFn = unsafeBitCast(p, to: PidFn.self) }
        if let p = dlsym(h, "MRMediaRemoteSendCommand") { sendFn = unsafeBitCast(p, to: SendFn.self) }
    }
    /// c'e' un brano di un altro programma: suona, o e' in pausa da meno di dieci minuti
    var active: Bool { !title.isEmpty && bundle != "com.apple.Music" && (playing || Date().timeIntervalSince(lastPlay) < 600) }
    var position: Double {
        let p = elapsed + (playing ? Date().timeIntervalSince(stamp) : 0)
        return length > 0 ? min(length, max(0, p)) : max(0, p)
    }
    func poll() {
        guard let f = infoFn else { return }
        f(DispatchQueue.main) { [weak self] raw in
            guard let self = self else { return }
            func text(_ k: String) -> String { (raw?["kMRMediaRemoteNowPlayingInfo" + k] as? String) ?? "" }
            func num(_ k: String) -> Double { (raw?["kMRMediaRemoteNowPlayingInfo" + k] as? NSNumber)?.doubleValue ?? 0 }
            self.title = text("Title"); self.artist = text("Artist"); self.album = text("Album")
            self.art = raw?["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data
            self.length = num("Duration"); self.elapsed = num("ElapsedTime")
            self.stamp = (raw?["kMRMediaRemoteNowPlayingInfoTimestamp"] as? Date) ?? Date()
            self.playing = num("PlaybackRate") > 0
            if self.playing { self.lastPlay = Date() }
        }
        pidFn?(DispatchQueue.main) { [weak self] pid in
            guard let self = self else { return }
            let a = pid > 0 ? NSRunningApplication(processIdentifier: pid) : nil
            self.app = a?.localizedName ?? ""; self.bundle = a?.bundleIdentifier ?? ""
        }
    }
    /// 0.37.0 Qobuz non dice niente al Mac: dal suo file della coda si sa solo a che brano e' (il titolo non c'e')
    private(set) var qobuz = ""
    func pollQobuz() {
        qobuz = ""
        guard NSWorkspace.shared.runningApplications.contains(where: { ($0.bundleIdentifier ?? "").lowercased().contains("qobuz") }) else { return }
        let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Qobuz/player-0.json")
        guard let data = try? Data(contentsOf: u), let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let pl = (j["player"] as? [String: Any])?["data"] as? [String: Any], let pos = pl["position"] as? [String: Any],
              let ts = pos["timestamp"] as? NSNumber, Date().timeIntervalSince1970 - ts.doubleValue / 1000 < 900 else { return }
        let q = (j["playqueue"] as? [String: Any])?["data"] as? [String: Any]
        let list = (q?["items"] as? [Any])?.count ?? 0, i = (q?["currentIndex"] as? NSNumber)?.intValue ?? -1
        qobuz = i >= 0 && i < list ? "brano \(i + 1) di \(list) · Qobuz non dice il titolo" : "Qobuz non dice il titolo"
    }
    /// 2 play e pausa, 4 successivo, 5 precedente
    func send(_ c: UInt32) { _ = sendFn?(c, nil) }
}
