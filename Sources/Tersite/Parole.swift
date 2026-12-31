import Foundation

/// 0 parlato e video, 1 musica, 2 macchina o stanza
enum Modo: Int { case voce = 0, musica = 1, rumore = 2 }

/// Tersite dice in faccia cosa non va
enum Parole {
    static func n(_ v: Double, _ d: Int = 0) -> String { String(format: "%.\(d)f", v).replacingOccurrences(of: ".", with: ",").replacingOccurrences(of: "-", with: "−") }
    static func hz(_ f: Double) -> String { f >= 1000 ? n(f / 1000, f < 10000 ? 1 : 0) + " kHz" : n(f) + " Hz" }

    static func verdict(_ s: Suono, _ m: Modo, cal: Double?) -> [String] {
        m == .rumore ? noise(s, cal) : sound(s, m)
    }
    private static func sound(_ s: Suono, _ m: Modo) -> [String] {
        let r = s.report; var t: [String] = []
        let perMin: Double = Double(r.clips) / max(0.1, r.seconds / 60)
        if r.clips == 0 { t.append("Picchi tagliati: nessuno.") }
        else { t.append("Picchi tagliati: \(r.clips), circa \(n(perMin)) al minuto, il peggiore di \(n(r.clip_worst_db, 1)) dB. " + (perMin > 60 ? "È distorto: conviene riparare." : "Pochi: forse non si sentono.")) }
        if r.lufs > -99 {
            t.append("Volume: \(n(r.lufs, 1)) LUFS. " + (r.lufs > -11 ? "Molto alto e schiacciato." : r.lufs > -19 ? "Normale." : r.lufs > -26 ? "Un po' basso." : "Basso."))
        }
        let gap: Double = r.speech_db - r.noise_db
        if m == .voce {
            if r.noise_db < -65 { t.append("Fondo: silenzioso.") }
            else { t.append("Fondo: \(n(gap)) dB sotto la voce. " + (gap < 20 ? "Il rumore si sente parecchio." : gap < 35 ? "Il rumore si sente nelle pause." : "Si nota poco.")) }
        }
        if r.hum > 0 { t.append("Ronzio della corrente a \(r.hum) Hz.") }
        let other = s.tones.filter { x in r.hum == 0 || !(1...6).contains { abs(x.hz - Double(Int(r.hum) * $0)) < 1.2 } }
        if !other.isEmpty { t.append("Toni fissi: " + other.prefix(4).map { hz($0.hz) }.joined(separator: ", ") + ". " + (m == .musica ? "Nella musica possono essere note tenute: toglili solo se li senti come fischio." : "Di solito una ventola o un motore.")) }
        return t
    }
    private static func noise(_ s: Suono, _ cal: Double?) -> [String] {
        let r = s.report; var t: [String] = []
        if let c = cal { t.append("Livello: circa \(n(r.level_a_db + c)) dB(A) in media, \(n(r.max_a_db + c)) nel momento più forte. Indicativo: per la sicurezza vale il fonometro del tecnico.") }
        else { t.append("Livello non tarato: premi Tara e scrivi quanti dB(A) segnava un fonometro mentre registravi. Senza taratura valgono solo i confronti.") }
        if r.peak_db > -0.5 || r.clips > 0 { t.append("La registrazione è saturata: allontana il microfono o abbassa l'ingresso, poi rifalla. I numeri qui sotto non sono affidabili.") }
        let b = s.bandsA
        func part(_ lo: Double, _ hi: Double) -> Double { var p = 0.0; for i in 0..<b.count { let f = ters_hz(i); if f >= lo && f < hi { p += pow(10, b[i] / 10) } }; return p }
        let all = max(1e-14, part(0, 30000)), lo = part(0, 280) / all, mi = part(280, 1120) / all, hi = part(1120, 30000) / all
        if let k = b.indices.max(by: { b[$0] < b[$1] }) { t.append("La zona che pesa di più per l'orecchio: \(hz(ters_hz(k))). Gravi \(n(lo * 100))%, medie \(n(mi * 100))%, acute \(n(hi * 100))%.") }
        if !s.tones.isEmpty { t.append("Toni fissi: " + s.tones.prefix(5).map { hz($0.hz) }.joined(separator: ", ") + ". Cerca una ventola, un motore o un ingranaggio: si cura lì.") }
        if hi >= mi && hi >= lo { t.append("Rimedi, in ordine: smorzare il pezzo che vibra (gomma dura, massa, bloccaggio), battere meno forte, schermo o box foderato con 5 cm di lana minerale. Per gli acuti bastano spessori piccoli, ma le fessure rovinano tutto.") }
        else if mi >= lo { t.append("Rimedi, in ordine: agire sulla macchina, box pesante e sigillato foderato con 5-10 cm di lana minerale, poi pannelli in ambiente.") }
        else { t.append("Rimedi, in ordine: antivibranti sotto la macchina, massa, box pesante. Spugne e pannelli sottili sui gravi non fanno quasi niente.") }
        return t
    }
    /// b rispetto ad a
    static func compare(_ a: Suono, _ b: Suono) -> [String] {
        let d: Double = b.report.level_a_db - a.report.level_a_db
        var t = ["Confronto: «\(b.name)» è \(n(abs(d), 1)) dB(A) " + (d < 0 ? "più silenzioso" : "più forte") + " di «\(a.name)». Vale solo se il microfono era nello stesso punto, con lo stesso volume d'ingresso."]
        let x = a.bands, y = b.bands, xa = a.bandsA
        let top: Double = xa.max() ?? -140
        let idx = x.indices.filter { xa[$0] > top - 25 }
        if let best = idx.min(by: { y[$0] - x[$0] < y[$1] - x[$1] }), y[best] - x[best] < -1 { t.append("Ha guadagnato di più a \(hz(ters_hz(best))): \(n(y[best] - x[best], 1)) dB.") }
        if let bad = idx.max(by: { y[$0] - x[$0] < y[$1] - x[$1] }), y[bad] - x[bad] > 1 { t.append("È peggiorato a \(hz(ters_hz(bad))): +\(n(y[bad] - x[bad], 1)) dB.") }
        return t
    }
}
