import Foundation

/// Plain-language explanations generated from the scores. Shared by the phone and the watch.
enum Insights {
    static func hrvBaselineValue(_ d: DayScores) -> Double? { d.hrvBaseline.map { exp($0.mean) } }

    static func hrvChange(_ d: DayScores) -> Double? {
        guard let hrv = d.raw.hrv, let base = hrvBaselineValue(d) else { return nil }
        return (hrv - base) / base
    }

    static func headline(_ d: DayScores) -> (title: String, body: String) {
        guard let recovery = d.recovery else {
            return ("Bu gece bekleniyor", "Uyurken Apple Watch'unu tak. Gece boyunca HRV ölçüldüğünde Toparlanma skorun hesaplanır.")
        }
        let target = ScoreEngine.strainTarget(recovery: recovery)
        let targetText = "\(Int(target.lowerBound))–\(Int(target.upperBound))"
        var hrvText = ""
        if let change = hrvChange(d) {
            let pct = Int(abs(change * 100).rounded())
            hrvText = change >= 0 ? "HRV değerin bazal ortalamanın %\(pct) üzerinde. " : "HRV değerin bazal ortalamanın %\(pct) altında. "
        }
        let calibrating = d.isCalibrating ? " Pulsr henüz kişisel bazal değerlerini öğreniyor; skorlar ilk hafta içinde oturacaktır." : ""
        switch RecoveryZone(recovery) {
        case .green:
            return ("Performansa hazır", hrvText + "Vücudun yüksek yüklenmeye hazır — bugün \(targetText) aralığında bir Efor hedefleyebilirsin." + calibrating)
        case .yellow:
            return ("Dengeli durum", hrvText + "Vücudun normal dengesinde. \(targetText) aralığında orta düzey bir Efor seni yormadan ilerletir." + calibrating)
        case .red:
            return ("Toparlanmaya odaklan", hrvText + "Vücudun dinlenmeye ihtiyaç duyuyor. Eforu \(targetText) civarında tut, bol su iç ve erken uyu." + calibrating)
        }
    }

    static func sleepSummary(_ d: DayScores) -> String {
        guard let perf = d.sleepPerformance, let sleep = d.raw.sleep else { return "Bu gece için uyku kaydı yok. Uyku Odağı açıkken saatini takarak uyu." }
        let weakest = [("Süre / İhtiyaç", d.hoursVsNeeded), ("Uyku tutarlılığı", d.sleepConsistency), ("Uyku verimliliği", d.sleepEfficiency)]
            .compactMap { name, v in v.map { (name, $0) } }
            .min { $0.1 < $1.1 }
        let quality = perf >= 85 ? "ideal" : perf >= 70 ? "yeterli" : "düşük"
        var text = "İhtiyacın olan \(d.sleepNeed.hoursMinutes) uykunun \(sleep.asleep.hoursMinutes) kadarını uyudun — uyku performansı \(quality)."
        if let weakest, weakest.1 < 0.85 { text += " En çok geliştirilebilecek alan: \(weakest.0)." }
        return text
    }

    static func strainSummary(_ d: DayScores) -> String {
        switch d.strain {
        case ..<10: "10 altındaki Efor hafiftir — aktif dinlenme günleri için idealdir."
        case ..<14: "10–14 arası Efor orta düzeydedir; toparlanmaya alan bırakırken kondisyonunu geliştirir."
        case ..<18: "14–17.9 arası Efor yüksektir — kardiyovasküler sistemin bugün ciddi çalıştı."
        default: "18+ Efor tam kapasite yüklenmedir. Bu gece uykuya öncelik ver."
        }
    }

    static func stressSummary(_ d: DayScores) -> String {
        let awake = d.stress.filter { p in !(d.raw.sleep.map { $0.start <= p.date && p.date <= $0.end } ?? false) }
        guard !awake.isEmpty else { return "Henüz gün içi nabız verisi yok. Stres, dinlenme nabzına göre gün içindeki kalp atışından hesaplanır." }
        let low = awake.filter { $0.level < 1 }.count, high = awake.filter { $0.level >= 2 }.count
        var text = low * 2 >= awake.count ? "Gününün büyük bölümü düşük stres bölgesinde geçti." : "Gününün önemli bir bölümünde stres seviyesi yüksekti."
        // longest high streak
        var best = (start: Date?.none, length: 0), run = (start: Date?.none, length: 0)
        for p in awake {
            if p.level >= 2 { run = (run.start ?? p.date, run.length + 1); if run.length > best.length { best = run } }
            else { run = (nil, 0) }
        }
        if let start = best.start, high > 0 {
            text += " En uzun yüksek stres dönemin \(start.shortTime) saatinde başladı ve \(best.length * 15) dakika sürdü."
        }
        return text
    }

    /// Short context passed to the on-device coach model.
    static func coachContext(days: [DayScores], bodyAge: BodyAgeResult?, profile: UserProfile) -> String {
        guard let d = days.last else { return "Henüz veri yok." }
        var lines = ["Kullanıcı: \(profile.age) yaşında, \(profile.sex.title)."]
        if let r = d.recovery { lines.append("Bugünkü toparlanma: %\(Int(r)).") }
        if let hrv = d.raw.hrv, let base = hrvBaselineValue(d) { lines.append("HRV \(Int(hrv)) ms (bazal \(Int(base)) ms).") }
        if let rhr = d.raw.restingHR { lines.append("Dinlenme nabzı \(Int(rhr)) atım/dk.") }
        if let s = d.raw.sleep { lines.append("Uyku \(s.asleep.hoursMinutes) sa, uyku performansı %\(Int(d.sleepPerformance ?? 0)), ihtiyaç \(d.sleepNeed.hoursMinutes) sa.") }
        lines.append("Bugünkü efor: \(d.strain.oneDecimal) / 21.")
        let week = days.suffix(7)
        lines.append("Son 7 gün toparlanma: " + week.map { $0.recovery.map { "\(Int($0))" } ?? "-" }.joined(separator: ", ") + ".")
        lines.append("Son 7 gün efor: " + week.map { $0.strain.oneDecimal }.joined(separator: ", ") + ".")
        for w in d.raw.workouts { lines.append("Bugünkü antrenman: \(w.name), \(Int(w.duration / 60)) dk.") }
        if let vo2 = d.raw.vo2Max { lines.append("VO2 max \(vo2.oneDecimal).") }
        if let bodyAge { lines.append("Tahmini vücut yaşı \(bodyAge.bodyAge.oneDecimal), gerçek yaş \(Int(bodyAge.chronological)).") }
        return lines.joined(separator: " ")
    }
}
