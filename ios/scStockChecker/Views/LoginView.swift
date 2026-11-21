import SwiftUI

/// Brand colours of Stokçu Şefika (warm coral to rose, as on the add button).
enum Brand {
    static let coral = Color(red: 1.0, green: 0.48, blue: 0.35)
    static let rose = Color(red: 0.91, green: 0.2, blue: 0.43)
    static let gradient = LinearGradient(colors: [coral, rose], startPoint: .topLeading, endPoint: .bottomTrailing)

    /// One of these greets the user on the splash and sign-in screens.
    static let greetings = [
        "Bedenin stoğa girdiği an, ilk sen haberdar ol.",
        "Sen yaşamana bak, stoğu Şefika kollar.",
        "Tükendi mi? Şefika nöbette, gelince haber verir.",
        "Favorilerin emin ellerde. Gerisi Şefika'da.",
    ]
}

/// Round logo: shopping bag with a "stokta" check, matching the app icon family.
struct BrandMark: View {
    var size: CGFloat = 96

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: "bag.fill")
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(Brand.rose)
                .frame(width: size, height: size)
                .background(.white, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 18, y: 8)
            Image(systemName: "checkmark")
                .font(.system(size: size * 0.16, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: size * 0.34, height: size * 0.34)
                .background(Color(red: 0.18, green: 0.75, blue: 0.42), in: Circle())
                .overlay(Circle().strokeBorder(.white, lineWidth: size * 0.035))
                .offset(x: size * 0.1, y: -size * 0.1)
        }
    }
}

/// Shown while the saved session is being restored at launch.
struct SplashView: View {
    @State private var appeared = false
    private let greeting = Brand.greetings.randomElement()!

    var body: some View {
        ZStack {
            Brand.gradient.ignoresSafeArea()
            VStack(spacing: 22) {
                BrandMark(size: 110)
                    .scaleEffect(appeared ? 1 : 0.7)
                VStack(spacing: 8) {
                    Text("Stokçu Şefika")
                        .font(.system(size: 34, weight: .heavy, design: .rounded))
                    Text(greeting)
                        .font(.callout.weight(.medium))
                        .multilineTextAlignment(.center)
                        .opacity(0.9)
                        .padding(.horizontal, 40)
                }
                .foregroundStyle(.white)
                .opacity(appeared ? 1 : 0)
            }
        }
        .onAppear { withAnimation(.spring(duration: 0.7, bounce: 0.4)) { appeared = true } }
    }
}

/// Sign in or create an account with just a user name and password (no email).
struct LoginView: View {
    @Environment(Store.self) private var store
    @State private var isSignUp = false
    @State private var username = ""
    @State private var password = ""
    @State private var passwordAgain = ""
    @State private var showPassword = false
    @State private var keepSignedIn = Store.keepSignedIn
    @State private var isLoading = false
    @State private var error: String?
    @State private var appeared = false
    @FocusState private var focus: Field?
    private let greeting = Brand.greetings.randomElement()!

    private enum Field { case name, password, again }

    private var mismatch: Bool { isSignUp && !passwordAgain.isEmpty && password != passwordAgain }
    private var canSubmit: Bool {
        guard !username.trimmingCharacters(in: .whitespaces).isEmpty, !password.isEmpty, !isLoading else { return false }
        return !isSignUp || (password.count >= 6 && password == passwordAgain)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color(.systemGroupedBackground).ignoresSafeArea()
            Brand.gradient
                .frame(height: 360)
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 40, bottomTrailingRadius: 40, style: .continuous))
                .ignoresSafeArea(edges: .top)

            ScrollView {
                VStack(spacing: 24) {
                    header
                    card
                    Text("Şifreni unutursan sıfırlanamaz; bir yere not et.")
                        .font(.caption).foregroundStyle(.secondary)
                        .opacity(isSignUp ? 1 : 0)
                }
                .padding(.horizontal, 20)
                .padding(.top, 40)
                .padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear { withAnimation(.spring(duration: 0.6, bounce: 0.3)) { appeared = true } }
    }

    private var header: some View {
        VStack(spacing: 14) {
            BrandMark(size: 84)
            VStack(spacing: 6) {
                Text(isSignUp ? "Aramıza hoş geldin" : "Tekrar hoş geldin")
                    .font(.subheadline.weight(.semibold)).opacity(0.85)
                Text("Stokçu Şefika")
                    .font(.system(size: 32, weight: .heavy, design: .rounded))
                Text(greeting)
                    .font(.callout).multilineTextAlignment(.center).opacity(0.9)
            }
            .foregroundStyle(.white)
        }
        .scaleEffect(appeared ? 1 : 0.9)
        .opacity(appeared ? 1 : 0)
    }

    private var card: some View {
        VStack(spacing: 16) {
            ModeSwitch(isSignUp: $isSignUp)
                .onChange(of: isSignUp) { error = nil; passwordAgain = "" }

            VStack(spacing: 12) {
                InputField(icon: "person.fill", placeholder: "Kullanıcı adı", text: $username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .name)
                    .submitLabel(.next)
                    .onSubmit { focus = .password }
                InputField(icon: "lock.fill", placeholder: "Şifre", text: $password, secure: !showPassword) {
                    Button { showPassword.toggle() } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye").foregroundStyle(.secondary)
                    }
                }
                .textContentType(isSignUp ? .newPassword : .password)
                .focused($focus, equals: .password)
                .submitLabel(isSignUp ? .next : .go)
                .onSubmit { if isSignUp { focus = .again } else { Task { await submit() } } }
                if isSignUp {
                    InputField(icon: "lock.rotation", placeholder: "Şifre (tekrar)", text: $passwordAgain, secure: !showPassword)
                        .textContentType(.newPassword)
                        .focused($focus, equals: .again)
                        .submitLabel(.go)
                        .onSubmit { Task { await submit() } }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }

            if let message = error ?? (mismatch ? "Şifreler aynı değil." : nil) {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Palette.soldOut)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if isSignUp {
                Text("E-posta gerekmez. Kullanıcı adı 3–20 karakter (harf, rakam, . - _), şifre en az 6 karakter.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                keepSignedIn.toggle()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: keepSignedIn ? "checkmark.square.fill" : "square")
                        .font(.title3)
                        .foregroundStyle(keepSignedIn ? Brand.rose : .secondary)
                    Text("Oturumu açık bırak").foregroundStyle(.primary)
                    Spacer()
                }
                .font(.subheadline)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                Task { await submit() }
            } label: {
                ZStack {
                    Text(isSignUp ? "Hesabımı oluştur" : "Giriş yap")
                        .font(.headline)
                        .opacity(isLoading ? 0 : 1)
                    if isLoading { ProgressView().tint(.white) }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(Brand.gradient.opacity(canSubmit || isLoading ? 1 : 0.45),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!canSubmit)
        }
        .padding(20)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 24, y: 10)
        .animation(.snappy, value: isSignUp)
        .animation(.snappy, value: error)
    }

    private func submit() async {
        guard canSubmit else { return }
        focus = nil
        isLoading = true
        defer { isLoading = false }
        Store.keepSignedIn = keepSignedIn
        do {
            if isSignUp {
                try await store.signUp(username: username, password: password)
            } else {
                try await store.signIn(username: username, password: password)
            }
            error = nil
        } catch {
            self.error = isSignUp ? error.localizedDescription : "Kullanıcı adı veya şifre yanlış."
        }
    }
}

/// "Giriş yap | Kaydol" pill switch.
private struct ModeSwitch: View {
    @Binding var isSignUp: Bool
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 4) {
            item("Giriş yap", selected: !isSignUp) { isSignUp = false }
            item("Kaydol", selected: isSignUp) { isSignUp = true }
        }
        .padding(4)
        .background(Color(.tertiarySystemFill), in: Capsule())
    }

    private func item(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy) { action() }
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background {
                    if selected {
                        Capsule().fill(Brand.gradient).matchedGeometryEffect(id: "pill", in: pill)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Rounded text field with a leading icon and an optional trailing accessory.
private struct InputField<Trailing: View>: View {
    let icon: String
    let placeholder: String
    @Binding var text: String
    var secure = false
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Brand.rose)
                .frame(width: 20)
            Group {
                if secure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .font(.body)
            trailing()
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private extension InputField where Trailing == EmptyView {
    init(icon: String, placeholder: String, text: Binding<String>, secure: Bool = false) {
        self.init(icon: icon, placeholder: placeholder, text: text, secure: secure) { EmptyView() }
    }
}
