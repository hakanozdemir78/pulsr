import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(MetricsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft = UserProfile()
    @State private var customMaxHR = false
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Profile") {
                    TextField("Name", text: $draft.name)
                    Stepper("Age: \(draft.age)", value: $draft.age, in: 14...99)
                    Picker("Sex", selection: $draft.sex) {
                        ForEach(Sex.allCases) { Text($0.title).tag($0) }
                    }
                }
                Section {
                    Stepper("Sleep goal: \(TimeInterval(draft.sleepGoalHours * 3600).hoursMinutes)", value: $draft.sleepGoalHours, in: 6...10, step: 0.25)
                    Toggle("Custom max heart rate", isOn: $customMaxHR)
                    if customMaxHR {
                        Stepper("Max HR: \(draft.maxHeartRateOverride ?? 190) bpm",
                                value: Binding(get: { draft.maxHeartRateOverride ?? 190 }, set: { draft.maxHeartRateOverride = $0 }),
                                in: 140...220)
                    } else {
                        LabeledContent("Estimated max HR", value: "\(Int(draft.maxHeartRate)) bpm")
                    }
                } header: {
                    Text("Scoring")
                } footer: {
                    Text("Max heart rate sets your heart-rate zones. If you know yours from a test or race, enter it for more accurate Strain.")
                }
                Section {
                    Picker("Data source", selection: Binding(get: { store.source }, set: { store.source = $0 })) {
                        Text("Apple Watch (Health)").tag(MetricsStore.Source.health)
                        Text("Apple Health Export").tag(MetricsStore.Source.imported)
                        Text("Demo data").tag(MetricsStore.Source.demo)
                    }
                    Button(store.isImporting ? "Importing…" : "Import Apple Health (.zip / .xml)") {
                        showImporter = true
                    }
                    .disabled(store.isImporting)
                    if let importedAt = store.lastImportedAt {
                        LabeledContent("Last import", value: importedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let err = store.errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Button("Re-request Health access") { Task { await store.connect() } }
                } header: {
                    Text("Data")
                } footer: {
                    Text("To change individual permissions open Settings → Health → Data Access & Devices → Pulsr.")
                }
                Section("About") {
                    Link(destination: URL(string: "https://github.com/0xCodez/pulsr")!) {
                        Label("Source code on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                    Text("Pulsr is not a medical device. Scores are estimates for wellness purposes only.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background { AuroraBackground(accent: Theme.green) }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") {
                        if !customMaxHR { draft.maxHeartRateOverride = nil }
                        store.profile = draft
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            draft = store.profile
            customMaxHR = store.profile.maxHeartRateOverride != nil
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.zip, .xml]) { result in
            if case .success(let url) = result {
                Task { await store.importHealthExport(from: url) }
            }
        }
    }
}
