import SwiftUI

/// Short animated walkthrough of the app, opened from the profile.
struct GuideView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    private struct Step {
        let icon: String
        let color: Color
        let title: String
        let text: String
    }

    private let steps: [Step] = [
        Step(icon: "link.badge.plus", color: .pink, title: "Ürün ekle",
             text: "Zara ya da Mango'da ürünü (Zara'da favori listesini de) paylaş ile linkini kopyala. Sağ alttaki yuvarlak butona bas, linki yapıştır, bedenlerini seç."),
        Step(icon: "dot.radiowaves.left.and.right", color: Palette.inStock, title: "Takip kendiliğinden",
             text: "Sunucu ürünlerini belirli aralıklarla kontrol eder. Uygulama kapalıyken de çalışır. Takibi Ayarlar'dan açıp kapatırsın."),
        Step(icon: "bell.badge.fill", color: .orange, title: "Bildirim al",
             text: "İlk açılışta bildirimlere izin ver. Ayarlar › Bildirimler'deki \"Test bildirimi gönder\" ile dene. Bedenin stoğa girince, az kalınca ya da fiyat düşünce bildirim gelir. Bildirime basılı tut: \"Mağazada aç\" veya \"Aldım\"."),
        Step(icon: "hand.tap.fill", color: Palette.priority, title: "Basılı tut",
             text: "Bir ürüne basılı tutunca: mağazada aç, takibi durdur, öncelikli yap, \"Aldım\" diye işaretle ya da sil."),
        Step(icon: "list.bullet.rectangle.portrait", color: .blue, title: "Listeler",
             text: "Favori listeleri kendiliğinden güncellenir; yeni ürünlerde YENİ rozeti çıkar. ⋯ menüsünden \"Şimdi güncelle\" ve \"Bedenlerimi uygula\"."),
        Step(icon: "tshirt.fill", color: .teal, title: "Bedenlerim",
             text: "Ayarlar › Bedenlerim'e bedenlerini bir kez yaz; yeni eklenen ürünlerde bedenin otomatik seçilsin."),
        Step(icon: "moon.zzz.fill", color: .indigo, title: "Sessiz saatler",
             text: "Gece gibi seçtiğin saatlerde hiç kontrol yapılmaz, bildirim gelmez. Bitişte kaldığı yerden devam eder."),
        Step(icon: "chart.bar.xaxis", color: .mint, title: "Log ve İstatistik",
             text: "Log'da kontrollerin çalıştığını, İstatistik'te ürünlerin en çok hangi saatlerde stoğa girdiğini görürsün."),
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $page) {
                    ForEach(steps.indices, id: \.self) { i in
                        card(steps[i], active: page == i).tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .indexViewStyle(.page(backgroundDisplayMode: .always))

                Button {
                    if page < steps.count - 1 { withAnimation { page += 1 } } else { dismiss() }
                } label: {
                    Text(page < steps.count - 1 ? "İleri" : "Başla")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(steps[page].color)
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
            .heroPage()
            .navigationTitle("Nasıl kullanılır")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Kapat") { dismiss() } }
            }
        }
    }

    private func card(_ step: Step, active: Bool) -> some View {
        VStack(spacing: 28) {
            Spacer()
            ZStack {
                Circle().fill(step.color.opacity(0.12)).frame(width: 190, height: 190)
                    .scaleEffect(active ? 1 : 0.6)
                Circle().stroke(step.color.opacity(0.25), lineWidth: 2).frame(width: 150, height: 150)
                    .scaleEffect(active ? 1 : 0.6)
                Image(systemName: step.icon)
                    .font(.system(size: 64, weight: .semibold))
                    .foregroundStyle(step.color.gradient)
                    .symbolEffect(.bounce, options: .repeat(2), value: active)
                    .symbolEffect(.pulse, options: .repeating, isActive: active)
            }
            .animation(.spring(duration: 0.6, bounce: 0.4), value: active)
            VStack(spacing: 10) {
                Text(step.title).font(.title2.weight(.bold))
                Text(step.text)
                    .font(.body).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)
            .opacity(active ? 1 : 0)
            .offset(y: active ? 0 : 20)
            .animation(.easeOut(duration: 0.4).delay(0.1), value: active)
            Spacer()
            Spacer()
        }
    }
}
