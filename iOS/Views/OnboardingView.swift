import SwiftUI
import UniformTypeIdentifiers

struct OnboardingView: View {
    @Environment(MetricsStore.self) private var store
    @State private var connecting = false
    @State private var showImporter = false

    private let features: [(String, String, String)] = [
        ("heart.text.square", "Toparlanma", "Gece HRV, dinlenme nabzı ve uykudan günlük hazır oluş skoru."),
        ("flame", "Efor", "Günlük hedefiyle birlikte 0–21 ölçeğinde kardiyovasküler yük."),
        ("moon.stars", "Uyku", "Bu gece ne kadar uykuya ihtiyacın olduğu ve uykunun kalitesi."),
        ("waveform.path.ecg", "Stres", "Gün boyunca kalp atış hızına dayalı stres takibi."),
        ("sparkles", "Koç", "Verilerinle ilgili sorularına cihaz üzerinde anında yanıt."),
    ]

    var body: some View {
        ZStack {
            AuroraBackground(accent: Color(hex: 0x3D7BFF), secondary: Color(hex: 0xFF4FD8))
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HaloOrb(palette: .spectral, energy: 0.9)
                        .frame(width: 190, height: 190)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 70)
                        .padding(.bottom, 10)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("PULSR").font(.subheadline.weight(.semibold)).tracking(6).foregroundStyle(.secondary)
                        Text("Apple Watch'unu\ntam olarak anla.")
                            .font(.system(size: 38, weight: .bold, design: .rounded))
                        Text("Açık kaynak. Abonelik yok. Sağlık verilerin iPhone'undan asla dışarı çıkmaz.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    GlassEffectContainer(spacing: 12) {
                        VStack(spacing: 12) {
                            ForEach(features.indices, id: \.self) { i in
                                let (symbol, title, text) = features[i]
                                HStack(alignment: .top, spacing: 14) {
                                    Image(systemName: symbol)
                                        .font(.title3)
                                        .frame(width: 30)
                                        .foregroundStyle(Theme.green)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(title).font(.headline)
                                        Text(text).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(16)
                                .glassEffect(.regular, in: .rect(cornerRadius: 22))
                            }
                        }
                    }

                    VStack(spacing: 12) {
                        Button {
                            showImporter = true
                        } label: {
                            Label(store.isImporting ? "İçe aktarılıyor…" : "Apple Sağlık Dışa Aktarımını İçe Aktar (.zip / .xml)", systemImage: "square.and.arrow.down")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.green.opacity(0.8))
                        .disabled(store.isImporting || connecting)

                        Button {
                            connecting = true
                            store.source = .health
                            Task {
                                await store.connect()
                                store.hasOnboarded = true
                                connecting = false
                            }
                        } label: {
                            Label(connecting ? "Bağlanıyor…" : "Apple Sağlık'a Bağlan", systemImage: "heart.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.glass)
                        .disabled(!HealthKitSource.isAvailable || connecting || store.isImporting)

                        Button {
                            store.source = .demo
                            store.hasOnboarded = true
                        } label: {
                            Text("Demo verileriyle keşfet")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.glass)

                        if let error = store.errorMessage {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        }

                        Text("Pulsr tıbbi bir cihaz değildir ve herhangi bir tanı koymaz.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity)
                    }
                    .padding(.bottom, 30)
                }
                .padding(.horizontal, 22)
            }
            .scrollIndicators(.hidden)
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.zip, .xml]) { result in
            if case .success(let url) = result {
                Task { await store.importHealthExport(from: url) }
            }
        }
    }
}
