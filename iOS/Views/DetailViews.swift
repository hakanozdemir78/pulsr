import SwiftUI
import Charts

// MARK: - Recovery

struct RecoveryDetailView: View {
    @Environment(MetricsStore.self) private var store

    var body: some View {
        DetailScaffold(title: store.isToday ? "Bugün" : store.selected?.date.dayLabel ?? "", accent: Theme.recoveryColor(store.selected?.recovery)) {
            if let d = store.selected {
                HeroRing(progress: (d.recovery ?? 0) / 100, colors: Theme.recoveryGradient(d.recovery),
                         value: d.recovery.map(\.percent) ?? "–", unit: d.recovery == nil ? nil : "%", caption: "Toparlanma", orb: .recovery(d.recovery))
                GlassCard {
                    VStack(spacing: 0) {
                        if let hrv = d.raw.hrv, let base = Insights.hrvBaselineValue(d) {
                            ContributorRow(symbol: "waveform.path.ecg", title: "Kalp Hızı Değişkenliği", value: "\(Int(hrv))",
                                           arrowUp: hrv >= base, trend: hrv >= base ? .better : .worse)
                            Divider().opacity(0.4)
                        }
                        if let rhr = d.raw.restingHR, let b = d.rhrBaseline {
                            ContributorRow(symbol: "heart", title: "Dinlenme Nabzı", value: "\(Int(rhr.rounded()))",
                                           arrowUp: rhr >= b.mean, trend: rhr <= b.mean ? .better : .worse)
                            Divider().opacity(0.4)
                        }
                        if let resp = d.raw.respiratoryRate, let b = d.respBaseline {
                            ContributorRow(symbol: "lungs", title: "Solunum Hızı", value: resp.oneDecimal,
                                           arrowUp: resp >= b.mean, trend: abs(b.z(resp)) < 1 ? .neutral : .worse)
                            Divider().opacity(0.4)
                        }
                        ContributorRow(symbol: "moon.zzz", title: "Uyku Performansı", value: d.sleepPerformance.map { "%\($0.percent)" } ?? "–")
                        Text("▲▼ Bugün vs. önceki 30 gün")
                            .font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(.black.opacity(0.25), in: .rect(cornerRadius: 10))
                            .padding(.top, 6)
                    }
                }
                InsightCallout(text: recoveryExplanation(d))
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Eyebrow(text: "Toparlanma · 14 gün")
                        Chart(store.window(14)) { day in
                            if let r = day.recovery {
                                BarMark(x: .value("Gün", day.date, unit: .day), y: .value("Toparlanma", r))
                                    .foregroundStyle(Theme.recoveryColor(r).gradient)
                                    .cornerRadius(5)
                            }
                        }
                        .chartYScale(domain: 0...100)
                        .chartXAxis { AxisMarks(values: .stride(by: .day, count: 2)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow).locale(Locale(identifier: "tr_TR"))) } }
                        .frame(height: 160)
                    }
                }
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Eyebrow(text: "HRV · 30 gün")
                        TrendLine(points: store.window(30).compactMap { d in d.raw.hrv.map { TrendPoint(date: d.date, value: $0) } },
                                  baseline: Insights.hrvBaselineValue(d), color: Theme.green, unit: "ms")
                            .frame(height: 160)
                    }
                }
            }
        }
    }

    private func recoveryExplanation(_ d: DayScores) -> String {
        guard d.recovery != nil else { return "Toparlanma skoru için uyurken ölçülen kalp hızı değişkenliği gerekir. Bu gece saatini takarak uyu." }
        var parts: [String] = []
        if let change = Insights.hrvChange(d) {
            parts.append(abs(change) < 0.05 ? "HRV değerin normal aralığında" : change > 0 ? "HRV değerin yükselmiş" : "HRV değerin baskılanmış")
        }
        if let rhr = d.raw.restingHR, let b = d.rhrBaseline {
            parts.append(abs(b.z(rhr)) < 1 ? "dinlenme nabzın normal aralığında" : rhr < b.mean ? "dinlenme nabzın normalden düşük" : "dinlenme nabzın yükselmiş")
        }
        if let p = d.sleepPerformance { parts.append(p >= 85 ? "uykun idealdi" : p >= 70 ? "uykun yeterliydi" : "uykun yetersiz kaldı") }
        let joined = parts.joined(separator: ", ")
        return joined.prefix(1).uppercased(with: Locale(identifier: "tr_TR")) + joined.dropFirst() + "."
    }
}

// MARK: - Sleep

struct SleepDetailView: View {
    @Environment(MetricsStore.self) private var store

    var body: some View {
        DetailScaffold(title: store.isToday ? "Bugün" : store.selected?.date.dayLabel ?? "", accent: Theme.sleep[1]) {
            if let d = store.selected {
                HeroRing(progress: (d.sleepPerformance ?? 0) / 100, colors: Theme.sleep,
                         value: d.sleepPerformance.map(\.percent) ?? "–", unit: d.sleepPerformance == nil ? nil : "%", caption: "Uyku Performansı", orb: .sleep, speed: 0.6)
                GlassCard {
                    VStack(spacing: 0) {
                        row("clock", "Süre / İhtiyaç", d.hoursVsNeeded)
                        Divider().opacity(0.4)
                        row("calendar", "Uyku Tutarlılığı", d.sleepConsistency)
                        Divider().opacity(0.4)
                        row("bed.double", "Uyku Verimliliği", d.sleepEfficiency)
                        Divider().opacity(0.4)
                        row("sparkles", "Onarıcı Uyku", d.raw.sleep?.restorativeShare.map { min(1, $0 / 0.45) }, display: d.raw.sleep?.restorativeShare)
                        HStack(spacing: 14) {
                            legend(Theme.hurts, "Düşük"); legend(Color.primary.opacity(0.7), "Yeterli"); legend(Theme.helps, "İdeal")
                        }
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.black.opacity(0.25), in: .rect(cornerRadius: 10))
                        .padding(.top, 6)
                    }
                }
                InsightCallout(text: Insights.sleepSummary(d))
                if let sleep = d.raw.sleep {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Eyebrow(text: "Uyku Evreleri")
                                Spacer()
                                Text("\(sleep.start.shortTime) – \(sleep.end.shortTime)").font(.caption).foregroundStyle(.secondary)
                            }
                            Hypnogram(sleep: sleep).frame(height: 170)
                            HStack {
                                ForEach([SleepStage.awake, .rem, .core, .deep], id: \.self) { stage in
                                    VStack(spacing: 2) {
                                        Text((stage == .core ? sleep.duration(of: .core) + sleep.duration(of: .asleep) : sleep.duration(of: stage)).hoursMinutes)
                                            .font(.system(.callout, design: .rounded).weight(.semibold))
                                        Text(stage.title.trUppercased).font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(stageColor(stage))
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                }
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Eyebrow(text: "Uyunan süre vs. ihtiyaç · 14 gün")
                        Chart(store.window(14)) { day in
                            if let asleep = day.raw.sleep?.asleep {
                                BarMark(x: .value("Gün", day.date, unit: .day), y: .value("Saat", asleep / 3600))
                                    .foregroundStyle(LinearGradient(colors: Theme.sleep, startPoint: .bottom, endPoint: .top))
                                    .cornerRadius(5)
                            }
                            LineMark(x: .value("Gün", day.date, unit: .day), y: .value("İhtiyaç", day.sleepNeed / 3600))
                                .foregroundStyle(Color.primary.opacity(0.6))
                                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        }
                        .chartXAxis { AxisMarks(values: .stride(by: .day, count: 2)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow).locale(Locale(identifier: "tr_TR"))) } }
                        .frame(height: 160)
                    }
                }
            }
        }
    }

    private func row(_ symbol: String, _ title: String, _ value: Double?, display: Double? = nil) -> some View {
        let shown = display ?? value
        return ContributorRow(symbol: symbol, title: title, value: shown.map { "%\(Int(($0 * 100).rounded()))" } ?? "–", bar: value)
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) { Capsule().fill(color).frame(width: 14, height: 4); Text(text).foregroundStyle(.secondary) }
    }
}

func stageColor(_ stage: SleepStage) -> Color {
    switch stage {
    case .awake: Theme.awake
    case .rem: Theme.rem
    case .core, .asleep: Theme.lightSleep
    case .deep: Theme.deep
    }
}

struct Hypnogram: View {
    var sleep: SleepSession
    var body: some View {
        Chart(sleep.segments) { seg in
            RectangleMark(xStart: .value("Başlangıç", seg.start), xEnd: .value("Bitiş", seg.end),
                          y: .value("Evre", seg.stage == .asleep ? SleepStage.core.title : seg.stage.title), height: .ratio(0.7))
                .foregroundStyle(stageColor(seg.stage).gradient)
                .cornerRadius(3)
        }
        .chartYScale(domain: [SleepStage.awake.title, SleepStage.rem.title, SleepStage.core.title, SleepStage.deep.title])
        .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 2)) { _ in AxisGridLine().foregroundStyle(Color.primary.opacity(0.08)); AxisValueLabel(format: .dateTime.hour().locale(Locale(identifier: "tr_TR"))) } }
    }
}

// MARK: - Strain

struct StrainDetailView: View {
    @Environment(MetricsStore.self) private var store

    var body: some View {
        DetailScaffold(title: store.isToday ? "Bugün" : store.selected?.date.dayLabel ?? "", accent: Theme.strain[1]) {
            if let d = store.selected {
                let target = ScoreEngine.strainTarget(recovery: d.recovery)
                HeroRing(progress: d.strain / 21, colors: Theme.strain, value: d.strain.oneDecimal, unit: nil, caption: "Günlük Efor",
                         marker: target.lowerBound / 21, orb: .strain, speed: 1.3)
                Text("Toparlanmana göre hedef: \(Int(target.lowerBound))–\(Int(target.upperBound))")
                    .font(.caption).foregroundStyle(.secondary)
                GlassCard {
                    VStack(spacing: 0) {
                        ContributorRow(symbol: "heart", title: "Kalp Atışı Bölge 1–3", value: (d.zoneMinutes[1...3].reduce(0, +) * 60).hoursMinutes)
                        Divider().opacity(0.4)
                        ContributorRow(symbol: "heart.fill", title: "Kalp Atışı Bölge 4–5", value: (d.zoneMinutes[4...5].reduce(0, +) * 60).hoursMinutes)
                        Divider().opacity(0.4)
                        ContributorRow(symbol: "dumbbell", title: "Kuvvet Antrenmanı Süresi", value: (d.strengthMinutes * 60).hoursMinutes)
                        Divider().opacity(0.4)
                        ContributorRow(symbol: "shoeprints.fill", title: "Adımlar", value: d.raw.steps.formatted(.number.precision(.fractionLength(0))))
                        Divider().opacity(0.4)
                        ContributorRow(symbol: "flame", title: "Aktif Kalori", value: d.raw.activeEnergy.formatted(.number.precision(.fractionLength(0))))
                    }
                }
                InsightCallout(text: Insights.strainSummary(d))
                if !d.raw.heartRate.isEmpty {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Eyebrow(text: "Kalp Atış Hızı")
                            HeartRateChart(points: d.raw.heartRate, workouts: d.raw.workouts, maxHR: store.profile.maxHeartRate)
                                .frame(height: 180)
                        }
                    }
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Eyebrow(text: "Bölgelerde geçirilen süre")
                            ForEach((1...5).reversed(), id: \.self) { z in
                                ZoneBar(zone: z, minutes: d.zoneMinutes[z], total: max(d.zoneMinutes[1...5].reduce(0, +), 1))
                            }
                        }
                    }
                }
                if !d.raw.workouts.isEmpty {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Eyebrow(text: "Aktiviteler")
                            ForEach(d.raw.workouts) { w in
                                ActivityRow(symbol: w.symbol, tint: Theme.strain[0], badge: (d.workoutStrain[w.id] ?? 0).oneDecimal,
                                            title: w.name, detail: "\(w.start.shortTime) · \(Int(w.duration / 60)) dk")
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Zones are one sequential ramp of the strain colour, from light effort to all-out.
let zoneColors: [Color] = (0...5).map { Theme.strain[0].opacity(0.25 + Double($0) * 0.15) }

struct ZoneBar: View {
    var zone: Int
    var minutes: Double
    var total: Double
    var body: some View {
        HStack(spacing: 10) {
            Text("B\(zone)").font(.caption.weight(.bold)).frame(width: 24, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.06))
                    Capsule().fill(zoneColors[zone]).frame(width: max(4, geo.size.width * minutes / total))
                }
            }
            .frame(height: 10)
            Text((minutes * 60).hoursMinutes).font(.caption.monospacedDigit()).frame(width: 44, alignment: .trailing)
        }
    }
}

struct HeartRateChart: View {
    var points: [HeartRatePoint]
    var workouts: [WorkoutSummary]
    var maxHR: Double

    var body: some View {
        Chart {
            ForEach(workouts) { w in
                RectangleMark(xStart: .value("Başlangıç", w.start), xEnd: .value("Bitiş", w.end))
                    .foregroundStyle(Theme.strain[0].opacity(0.12))
            }
            ForEach(points, id: \.date) { p in
                LineMark(x: .value("Saat", p.date), y: .value("Nabız", p.bpm))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 1.6))
                    .foregroundStyle(Theme.strain[0])
            }
        }
        .chartYScale(domain: 40...maxHR)
        .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 4)) { _ in AxisGridLine().foregroundStyle(Color.primary.opacity(0.08)); AxisValueLabel(format: .dateTime.hour().locale(Locale(identifier: "tr_TR"))) } }
    }
}

/// Simple line with an optional dashed baseline.
struct TrendPoint: Identifiable {
    var id: Date { date }
    var date: Date
    var value: Double
}

struct TrendLine: View {
    var points: [TrendPoint]
    var baseline: Double?
    var color: Color
    var unit: String

    var body: some View {
        Chart {
            ForEach(points) { p in
                AreaMark(x: .value("Gün", p.date, unit: .day), y: .value(unit, p.value))
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.catmullRom)
                LineMark(x: .value("Gün", p.date, unit: .day), y: .value(unit, p.value))
                    .foregroundStyle(color)
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.2))
            }
            if let baseline {
                RuleMark(y: .value("Bazal", baseline))
                    .foregroundStyle(Color.primary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis { AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day().locale(Locale(identifier: "tr_TR"))) } }
    }
}

/// Strain (0–21) and Recovery (0–100 %) as two stacked charts, each on its own axis.
struct StrainRecoveryChart: View {
    var days: [DayScores]
    var compact = false

    private var xAxis: some AxisContent {
        AxisMarks(values: .stride(by: .day, count: days.count > 10 ? 5 : 1)) { _ in
            AxisValueLabel(format: days.count > 10 ? .dateTime.month(.abbreviated).day().locale(Locale(identifier: "tr_TR")) : .dateTime.weekday(.narrow).locale(Locale(identifier: "tr_TR")))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("EFOR · 0–21").font(.system(size: 9.5, weight: .medium, design: .monospaced)).tracking(1.2).foregroundStyle(.secondary)
            Chart(days) { d in
                BarMark(x: .value("Gün", d.date, unit: .day), y: .value("Efor", d.strain), width: .ratio(0.55))
                    .foregroundStyle(Theme.strain[0].opacity(d.id == days.last?.id ? 1 : 0.5))
                    .cornerRadius(4)
            }
            .chartYScale(domain: 0...21)
            .chartYAxis { AxisMarks(values: [0, 7, 14, 21]) { _ in AxisGridLine().foregroundStyle(Theme.track); AxisValueLabel() } }
            .chartXAxis { xAxis }
            .frame(maxHeight: .infinity)
            Text("TOPARLANMA · 0–100%").font(.system(size: 9.5, weight: .medium, design: .monospaced)).tracking(1.2).foregroundStyle(.secondary)
            Chart(days.filter { $0.recovery != nil }) { d in
                let r = d.recovery ?? 0
                LineMark(x: .value("Gün", d.date, unit: .day), y: .value("Toparlanma", r))
                    .foregroundStyle(.secondary.opacity(0.5))
                PointMark(x: .value("Gün", d.date, unit: .day), y: .value("Toparlanma", r))
                    .foregroundStyle(Theme.recoveryColor(r))
                    .symbolSize(compact ? 40 : 60)
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(values: [0, 50, 100]) { _ in AxisGridLine().foregroundStyle(Theme.track); AxisValueLabel() } }
            .chartXAxis { xAxis }
            .frame(maxHeight: .infinity)
        }
    }
}
