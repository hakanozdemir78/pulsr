import Foundation
import Observation

@MainActor
@Observable
final class MetricsStore {
    enum Source: String { case health, imported, demo }

    private(set) var days: [DayScores] = []
    private(set) var bodyAge: BodyAgeResult?
    private(set) var isLoading = false
    private(set) var isImporting = false
    private(set) var lastImportedAt: Date?
    private(set) var errorMessage: String?
    var selectedIndex = 0

    var profile: UserProfile {
        didSet { profile.save(); rescore() }
    }

    var source: Source {
        didSet {
            UserDefaults.standard.set(source.rawValue, forKey: "pulsr.source")
            Task { await load() }
        }
    }

    var hasOnboarded: Bool {
        didSet { UserDefaults.standard.set(hasOnboarded, forKey: "pulsr.onboarded") }
    }

    private var rawDays: [RawDay] = []
    private let historyDays: Int
    private let detailedDays: Int

    init(historyDays: Int = 60, detailedDays: Int = 14) {
        self.historyDays = historyDays
        self.detailedDays = detailedDays
        profile = UserProfile.load()
        lastImportedAt = HealthExportSource.lastImportedAt
        let defaultSource: Source
        if HealthExportSource.hasImportedData {
            defaultSource = .imported
        } else {
            defaultSource = HealthKitSource.isAvailable ? .health : .demo
        }
        source = Source(rawValue: UserDefaults.standard.string(forKey: "pulsr.source") ?? "") ?? defaultSource
        // `-demo` launch argument: screenshots and the Simulator, which has no Health data.
        if ProcessInfo.processInfo.arguments.contains("-demo") { source = .demo }
        hasOnboarded = UserDefaults.standard.bool(forKey: "pulsr.onboarded")
    }

    private var dataSource: HealthDataSource {
        switch source {
        case .health:
            return HealthKitSource.isAvailable ? HealthKitSource() : DemoSource()
        case .imported:
            return HealthExportSource()
        case .demo:
            return DemoSource()
        }
    }

    var selected: DayScores? { days.indices.contains(selectedIndex) ? days[selectedIndex] : nil }
    var today: DayScores? { days.last }
    var isToday: Bool { selectedIndex == days.count - 1 }

    /// Days before the selected one, newest last (used for trends relative to the selection).
    func window(_ count: Int) -> [DayScores] {
        guard !days.isEmpty else { return [] }
        let end = min(selectedIndex, days.count - 1)
        return Array(days[max(0, end - count + 1)...end])
    }

    func connect() async {
        do {
            try await dataSource.requestAuthorization()
            let hints = dataSource.profileHints()
            if let age = hints.age { profile.age = age }
            if let sex = hints.sex { profile.sex = sex }
        } catch {
            errorMessage = error.localizedDescription
        }
        await load()
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            rawDays = try await dataSource.loadDays(count: historyDays, detailedDays: detailedDays)
            errorMessage = nil
            rescore()
            selectedIndex = max(days.count - 1, 0)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func rescore() {
        guard !rawDays.isEmpty else { return }
        days = ScoreEngine.score(rawDays, profile: profile)
        bodyAge = ScoreEngine.bodyAge(days: days, profile: profile)
        selectedIndex = min(selectedIndex, max(days.count - 1, 0))
    }

    func step(_ delta: Int) {
        selectedIndex = (selectedIndex + delta).clamped(0, max(days.count - 1, 0))
    }

    func importHealthExport(from url: URL) async {
        isImporting = true
        errorMessage = nil
        defer { isImporting = false }

        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let hDays = historyDays
        let dDays = detailedDays
        do {
            let bundle = try await Task.detached(priority: .userInitiated) {
                try HealthExportSource.importFile(at: url, historyDays: hDays, detailedDays: dDays)
            }.value

            if let age = bundle.age { profile.age = age }
            if let sex = bundle.sex { profile.sex = sex }
            lastImportedAt = bundle.importedAt
            rawDays = bundle.days
            rescore()
            selectedIndex = max(days.count - 1, 0)
            hasOnboarded = true
            if source != .imported {
                source = .imported
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
