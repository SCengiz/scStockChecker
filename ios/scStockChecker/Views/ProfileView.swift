import SwiftUI

/// Profile, opened from the avatar at the top left: who is signed in, their numbers, sign out.
struct ProfileView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var showGuide = false

    private var name: String { store.profile?.displayName ?? "Kullanıcı" }
    private var hasNotifications: Bool { Push.shared.status == .authorized || Push.shared.status == .provisional }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HeroPanel(
                        eyebrow: "Profil",
                        title: name.capitalized,
                        status: hasNotifications ? "Bildirimler bağlı" : "Bildirim kurulmadı",
                        statusColor: hasNotifications ? Palette.inStock : Palette.warning,
                        statusAnimated: false
                    ) {
                        EmptyView()
                    } content: {
                        HeroStats(stats: [
                            .init(value: "\(store.items.count)", label: "Ürün"),
                            .init(value: "\(store.watchlists.count)", label: "Liste"),
                            .init(value: "\(store.items.filter { !$0.availableWanted.isEmpty }.count)", label: "Stokta",
                                  color: Palette.inStock),
                        ])
                    } decoration: {
                        Avatar(name: name, size: 56).padding(18)
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                Section(header: FormHeader("Hesap")) {
                    LabeledContent("Kullanıcı adı", value: name)
                    LabeledContent("Stok geçmişi kaydı", value: "\(store.events.count)")
                    NavigationLink { ChangePasswordView() } label: {
                        Label("Şifre değiştir", systemImage: "key")
                    }
                }

                Section(header: FormHeader("Yardım")) {
                    Button { showGuide = true } label: {
                        Label("Nasıl kullanılır", systemImage: "sparkles.rectangle.stack")
                    }
                }

                Section {
                    Button("Çıkış yap", role: .destructive) {
                        Task {
                            await store.signOut()
                            dismiss()
                        }
                    }
                }
            }
            .contentMargins(.top, 4, for: .scrollContent)
            .heroPage()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Bitti") { dismiss() } }
            }
            .sheet(isPresented: $showGuide) { GuideView() }
        }
    }
}

/// Round initial of the signed-in user.
struct Avatar: View {
    let name: String
    var size: CGFloat = 32

    var body: some View {
        Text(String(name.prefix(1)).uppercased())
            .font(.system(size: size * 0.46, weight: .heavy, design: .rounded)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Palette.priority.gradient, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: size > 40 ? 2 : 1))
    }
}

/// Round "add link" button floating at the bottom right, above the tab bar.
struct AddButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "link.badge.plus")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(
                    LinearGradient(colors: [Color(red: 1.0, green: 0.45, blue: 0.35), Color(red: 0.93, green: 0.22, blue: 0.48)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: Circle()
                )
                .shadow(color: Color(red: 0.93, green: 0.22, blue: 0.48).opacity(0.35), radius: 12, y: 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Link ekle")
    }
}
