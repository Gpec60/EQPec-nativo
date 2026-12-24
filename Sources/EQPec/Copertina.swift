// 0.42.0 la copertina del disco nel lettore, su tutte le pagine. Prima la chiede a Musica; se Musica non ce l'ha (brani in streaming)
// la cerca nel catalogo pubblico di Apple, con artista e disco. Per gli altri programmi usa quella del Centro di Controllo.
import AppKit

final class FrontCover: FlippedView {
    var image: NSImage? { didSet { isHidden = image == nil; needsDisplay = true } }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }   // si trascina la finestra anche da qui
    override func draw(_ dirtyRect: NSRect) {
        guard let c = image else { return }
        let box = bounds.insetBy(dx: 0.5, dy: 0.5), path = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSGraphicsContext.current?.imageInterpolation = .high
        c.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        Front.ivory.withAlphaComponent(0.18).setStroke(); path.lineWidth = 1; path.stroke()
    }
}

struct CoverState {
    var key = "\u{1}", album = "", tries = 0, next = Date.distantPast
}

extension AppController {
    /// a ogni giro (mezzo secondo): brano nuovo -> copertina nuova; stesso disco -> resta quella
    func coverTick() {
        let mine = !nowPlaying.isEmpty
        let key: String = mine ? nowPlaying : otherShown ? "altro " + other.title + other.artist : ""
        if key != cover.key {
            let artist = nowPlaying.components(separatedBy: "  —  ").dropFirst().first ?? ""
            let album: String = mine ? artist + "|" + lastAlbum : ""
            let same = mine && !lastAlbum.isEmpty && album == cover.album && scr.cover != nil
            cover.key = key; cover.album = album; cover.tries = same ? 9 : 0; cover.next = Date()
            if !same { coverSet(nil) }
        }
        guard !key.isEmpty, scr.cover == nil, cover.tries < 3, Date() >= cover.next else { return }
        cover.tries += 1; cover.next = Date().addingTimeInterval(2)
        if !mine { if let a = other.art, let i = NSImage(data: a) { coverSet(i) }; return }
        if cover.tries < 3 { if let i = coverFromMusic() { coverSet(i) } } else { coverFromCatalog(key) }
    }
    private func coverSet(_ i: NSImage?) {
        scr.cover = i
        frontPanel.cover.image = i.map { AppController.small($0, 240) }
    }
    /// un'immagine piccola: quelle originali possono essere di 3000 punti
    private static func small(_ i: NSImage, _ side: CGFloat) -> NSImage {
        let r = NSImage(size: NSSize(width: side, height: side))
        r.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        i.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        r.unlockFocus()
        return r
    }
    private func coverFromMusic() -> NSImage? {
        var err: NSDictionary?
        let s = "with timeout of 3 seconds\ntell application \"Music\"\ntry\nreturn raw data of artwork 1 of current track\nend try\nend tell\nend timeout\nreturn \"\""
        guard let r = NSAppleScript(source: s)?.executeAndReturnError(&err), err == nil, r.data.count > 500 else { return nil }
        return NSImage(data: r.data)
    }
    /// «Confluence (feat. Linda May Han Oh)» e «Confluence» sono lo stesso disco
    private static func plain(_ s: String) -> String {
        var t = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        for c in ["(", "[", " - "] { if let r = t.range(of: c), r.lowerBound != t.startIndex { t = String(t[..<r.lowerBound]) } }
        return t.filter { $0.isLetter || $0.isNumber }
    }
    private func coverFromCatalog(_ key: String) {
        let parts = cover.album.components(separatedBy: "|")
        guard parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty else { return }
        let artist = parts[0], album = parts[1]
        var name = album
        if let r = name.range(of: "("), r.lowerBound != name.startIndex { name = String(name[..<r.lowerBound]) }
        var u = URLComponents(string: "https://itunes.apple.com/search")
        u?.queryItems = [URLQueryItem(name: "term", value: artist + " " + name), URLQueryItem(name: "entity", value: "album"),
                         URLQueryItem(name: "country", value: "IT"), URLQueryItem(name: "limit", value: "10")]
        guard let url = u?.url else { return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data = data, let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let list = j["results"] as? [[String: Any]] else { return }
            let want = AppController.plain(album)
            // solo se il titolo e' lo stesso: una copertina sbagliata e' peggio di nessuna
            guard !want.isEmpty, let hit = list.first(where: { AppController.plain(($0["collectionName"] as? String) ?? "") == want }),
                  let small = hit["artworkUrl100"] as? String, let art = URL(string: small.replacingOccurrences(of: "100x100", with: "600x600")) else { return }
            URLSession.shared.dataTask(with: art) { img, _, _ in
                guard let img = img, let i = NSImage(data: img) else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let s = self, s.cover.key == key, s.scr.cover == nil else { return }
                    s.coverSet(i)
                }
            }.resume()
        }.resume()
    }
}
