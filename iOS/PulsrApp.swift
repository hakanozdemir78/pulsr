import SwiftUI

@main
struct PulsrApp: App {
    @State private var store = MetricsStore()
    @State private var journal = JournalStore()
    @State private var coach = Coach()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(journal)
                .environment(coach)
                .task { if store.hasOnboarded { await store.load() } }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active, store.hasOnboarded { Task { await store.load() } }
                }
                .onOpenURL { url in
                    Task { await store.importHealthExport(from: url) }
                }
        }
    }
}

enum Route: Hashable {
    case recovery, sleep, strain, stress, bodyAge, healthMonitor, journalInsights
}

struct RootView: View {
    @Environment(MetricsStore.self) private var store

    var body: some View {
        ZStack {
            if store.hasOnboarded {
                TabView {
                    Tab("Bugün", systemImage: "circle.circle") { NavigationStack { TodayView().routes() } }
                    Tab("Trendler", systemImage: "chart.xyaxis.line") { NavigationStack { TrendsView().routes() } }
                    Tab("Günlük", systemImage: "book.closed") { NavigationStack { JournalView().routes() } }
                    Tab("Koç", systemImage: "sparkles") { NavigationStack { CoachView() } }
                }
                .tabBarMinimizeBehavior(.onScrollDown)
                .tint(.primary)
            } else {
                OnboardingView()
            }

            if store.isImporting {
                ZStack {
                    Color.black.opacity(0.45).ignoresSafeArea()
                    VStack(spacing: 14) {
                        ProgressView()
                            .controlSize(.large)
                        Text("Apple Sağlık verileri aktarılıyor…")
                            .font(.headline)
                        Text("Büyük dışa aktarma dosyaları birkaç saniye sürebilir.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(24)
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
                }
            }
        }
    }
}

extension View {
    func routes() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .recovery: RecoveryDetailView()
            case .sleep: SleepDetailView()
            case .strain: StrainDetailView()
            case .stress: StressView()
            case .bodyAge: BodyAgeView()
            case .healthMonitor: HealthMonitorView()
            case .journalInsights: JournalInsightsView()
            }
        }
    }
}
