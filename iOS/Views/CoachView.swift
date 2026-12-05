import SwiftUI
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Answers questions about your data with Apple's on-device model (Apple Intelligence).
/// Falls back to simple rule-based answers on devices without it. Nothing is sent to a server.
@MainActor
@Observable
final class Coach {
    struct Message: Identifiable, Equatable {
        let id = UUID()
        var fromUser: Bool
        var text: String
    }

    var messages: [Message] = []
    var isThinking = false
    private var lastContext = ""

    #if canImport(FoundationModels)
    private var session: LanguageModelSession?
    #endif

    private static let instructions = """
    Sen Pulsr Koçu'sun; açık kaynaklı bir Apple Watch uygulamasının içinde yer alan kısa, net ve motive edici bir sağlık ve fitness koçusun. \
    Toparlanma (0-100%) gece boyunca ölçülen HRV, dinlenme nabzı, solunum hızı ve uykudan hesaplanır. Efor (0-21) kardiyovasküler yüktür. \
    Aşağıdaki kullanıcı verilerini kullanarak 2-5 kısa cümleyle somut ve uygulanabilir yanıt ver. \
    Doktor değilsin; tıbbi belirti veya sorular için bir uzmana danışmayı öner. \
    Her zaman doğal ve akıcı Türkçe yanıt ver.
    """

    var isOnDevice: Bool {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability { return true }
        #endif
        return false
    }

    func ask(_ question: String, context: String) async {
        messages.append(Message(fromUser: true, text: question))
        isThinking = true
        defer { isThinking = false }

        #if canImport(FoundationModels)
        if isOnDevice {
            if session == nil || context != lastContext {
                session = LanguageModelSession(instructions: Self.instructions + "\n\nUser data: " + context)
                lastContext = context
            }
            do {
                if let response = try await session?.respond(to: question) {
                    messages.append(Message(fromUser: false, text: response.content))
                    return
                }
            } catch {
                session = nil
            }
        }
        #endif
        messages.append(Message(fromUser: false, text: RuleCoach.answer(question, context: context)))
    }

    func reset() {
        messages = []
        #if canImport(FoundationModels)
        session = nil
        #endif
    }
}

/// Offline fallback: picks the most relevant canned guidance using the current numbers.
enum RuleCoach {
    static func answer(_ q: String, context: String) -> String {
        let s = q.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { s.contains($0) } }
        if has(["uyku", "yat", "sleep", "сон", "спать", "bed"]) {
            return "Bu geceki uyku ihtiyacını yakalamak için erken yatmayı hedefle — Bugün ekranında önerilen yatış saatini görebilirsin. Yatış ve kalkış saatlerini 30 dakikalık aralıkta sabit tut, odayı serin ve karanlık yap, yatmadan 8+ saat önce kafeini kes."
        }
        if has(["hrv", "değişken", "variability", "вариабельн"]) {
            return "HRV; kaliteli uyku, düşük alkol, düzenli aerobik antrenman ve yönetilen stresle yükselir. Kişiler arasında değerler çok değiştiği için yalnızca kendi 30 günlük bazal ortalamanla karşılaştır. Birkaç gün üst üste bazalın altında kalması birikmiş yorgunluk veya yaklaşan bir hastalık işareti olabilir."
        }
        if has(["antrenman", "spor", "efor", "koş", "toparlanma", "train", "workout", "strain", "run", "трен", "нагруз", "бег"]) {
            return "Antrenmanı toparlanmana göre ayarla: yeşil günler interval veya ağır yüklenmeler, sarı günler orta düzey Bölge 2 çalışmaları, kırmızı günler ise yürüyüş, mobilite veya dinlenme içindir. Bugün ekranındaki efor hedefi bunu senin için belirler."
        }
        if has(["vo2", "kardiyo", "cardio", "кардио"]) {
            return "VO₂ max en hızlı haftada 1–2 interval antrenmanı (örneğin 4 × 4 dk yüksek tempo, aralarda 3 dk hafif) ve haftalık 2–3 saat hafif Bölge 2 kardiyo ile gelişir. Değişimi görmek için 6–12 hafta bekle."
        }
        if has(["stres", "stress", "стресс"]) {
            return "Buradaki stres, egzersiz yapmadığın zamanlarda dinlenme nabzının üzerindeki kalp atışlarından tahmin edilir. Kısa nefes molaları (5 dakika boyunca dakikada 6 nefes), yürüyüş ve gün ışığı stresi düşürmeye yardımcı olur."
        }
        return "Güncel durumun: \(context.prefix(260))… Bana uyku, HRV, antrenman veya stres hakkında soru sorabilirsin. (Apple Intelligence destekli iPhone'larda yanıtlar cihaz üzerinde daha kişisel olarak üretilir.)"
    }
}

struct CoachView: View {
    @Environment(MetricsStore.self) private var store
    @Environment(Coach.self) private var coach
    @State private var draft = ""
    @FocusState private var focused: Bool

    private let suggestions = ["HRV değerimi nasıl yükseltebilirim?", "Bugün sert antrenman yapmalı mıyım?", "Uyku skorum neden düşüktü?", "Vücut yaşımı nasıl düşürebilirim?"]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(spacing: 6) {
                        HaloOrb(palette: .spectral, energy: 1, speed: coach.isThinking ? 2.2 : 1.3)
                            .frame(width: 96, height: 96)
                            .padding(.vertical, 26)
                        Text("PULSR KOÇ").font(.subheadline.weight(.semibold)).tracking(3)
                        Text(coach.isOnDevice ? "CİHAZ İÇİ · APPLE INTELLIGENCE" : "ÇEVRİMDIŞI MOD")
                            .font(.caption2.weight(.bold)).tracking(1)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .glassEffect(.regular, in: .capsule)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)

                    bubble(fromUser: false, text: "Nasıl yardımcı olabilirim? Toparlanma, uyku, efor ve trend verilerini görebiliyorum.")

                    ForEach(coach.messages) { m in
                        bubble(fromUser: m.fromUser, text: m.text).id(m.id)
                    }
                    if coach.isThinking {
                        HStack(spacing: 10) {
                            CoachAvatar()
                            ProgressView()
                        }
                    }
                    if coach.messages.isEmpty {
                        GlassEffectContainer(spacing: 8) {
                            VStack(alignment: .trailing, spacing: 8) {
                                ForEach(suggestions, id: \.self) { s in
                                    Button(s) { send(s) }
                                        .buttonStyle(.glass)
                                        .font(.callout)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: coach.messages) { _, _ in withAnimation { proxy.scrollTo("bottom") } }
        }
        .safeAreaInset(edge: .bottom) { inputBar }
        .background { AuroraBackground(accent: Color(hex: 0x8B5CFF), secondary: Color(hex: 0x2FD4FF)) }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var inputBar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Button { coach.reset() } label: { Image(systemName: "square.and.pencil").frame(width: 24, height: 24) }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                TextField("Verilerin hakkında istediğini sor", text: $draft, axis: .vertical)
                    .focused($focused)
                    .lineLimit(1...4)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
                    .onSubmit { send(draft) }
                Button { send(draft) } label: { Image(systemName: "arrow.up").font(.headline).frame(width: 24, height: 24) }
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.circle)
                    .tint(Color(hex: 0x6E7BFF))
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || coach.isThinking)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func send(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        draft = ""
        let context = Insights.coachContext(days: store.days, bodyAge: store.bodyAge, profile: store.profile)
        Task { await coach.ask(q, context: context) }
    }

    private func bubble(fromUser: Bool, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if fromUser {
                Spacer(minLength: 50)
                Text(text)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .glassEffect(.regular.tint(Color(hex: 0x6E7BFF).opacity(0.35)), in: .rect(cornerRadius: 18))
            } else {
                CoachAvatar()
                Text(text).font(.callout).textSelection(.enabled)
                Spacer(minLength: 20)
            }
        }
    }
}

struct CoachAvatar: View {
    var body: some View {
        Image(systemName: "sparkles")
            .font(.caption.weight(.bold))
            .frame(width: 28, height: 28)
            .overlay(Circle().strokeBorder(AngularGradient(colors: [Color(hex: 0x6E7BFF), Color(hex: 0x2FD4FF), Color(hex: 0xB28CFF), Color(hex: 0x6E7BFF)], center: .center), lineWidth: 1.5))
    }
}
