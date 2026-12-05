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
                Section("Profil") {
                    TextField("Ad", text: $draft.name)
                    Stepper("Yaş: \(draft.age)", value: $draft.age, in: 14...99)
                    Picker("Cinsiyet", selection: $draft.sex) {
                        ForEach(Sex.allCases) { Text($0.title).tag($0) }
                    }
                }
                Section {
                    Stepper("Uyku hedefi: \(TimeInterval(draft.sleepGoalHours * 3600).hoursMinutes)", value: $draft.sleepGoalHours, in: 6...10, step: 0.25)
                    Toggle("Özel maksimum nabız", isOn: $customMaxHR)
                    if customMaxHR {
                        Stepper("Maks. Nabız: \(draft.maxHeartRateOverride ?? 190) atım/dk",
                                value: Binding(get: { draft.maxHeartRateOverride ?? 190 }, set: { draft.maxHeartRateOverride = $0 }),
                                in: 140...220)
                    } else {
                        LabeledContent("Tahmini maks. nabız", value: "\(Int(draft.maxHeartRate)) atım/dk")
                    }
                } header: {
                    Text("Puanlama")
                } footer: {
                    Text("Maksimum nabız kalp atış bölgelerini belirler. Bir testten veya yarıştan kendi değerini biliyorsan daha doğru Efor hesabı için girebilirsin.")
                }
                Section {
                    Picker("Veri kaynağı", selection: Binding(get: { store.source }, set: { store.source = $0 })) {
                        Text("Apple Watch (Sağlık)").tag(MetricsStore.Source.health)
                        Text("Apple Sağlık Dışa Aktarımı").tag(MetricsStore.Source.imported)
                        Text("Demo verileri").tag(MetricsStore.Source.demo)
                    }
                    Button(store.isImporting ? "İçe aktarılıyor…" : "Apple Sağlık Dosyası İçe Aktar (.zip / .xml)") {
                        showImporter = true
                    }
                    .disabled(store.isImporting)
                    if let importedAt = store.lastImportedAt {
                        LabeledContent("Son aktarım", value: importedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let err = store.errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Button("Sağlık erişimini yeniden iste") { Task { await store.connect() } }
                } header: {
                    Text("Veri")
                } footer: {
                    Text("Tek tek izinleri değiştirmek için Ayarlar → Sağlık → Veri Erişimi ve Aygıtlar → Pulsr yolunu izle.")
                }
                Section("Hakkında") {
                    Link(destination: URL(string: "https://github.com/0xCodez/pulsr")!) {
                        Label("GitHub kaynak kodu", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    LabeledContent("Sürüm", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                    Text("Pulsr tıbbi bir cihaz değildir. Skorlar yalnızca genel iyilik hali takibi amaçlı tahminlerdir.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background { AuroraBackground(accent: Theme.green) }
            .navigationTitle("Ayarlar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tamam", systemImage: "checkmark") {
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
