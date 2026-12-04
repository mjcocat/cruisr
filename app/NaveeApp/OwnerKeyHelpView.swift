import SwiftUI
import NaveeCore

/// How to get the owner key: sign in with NAVEE (recommended), or set the scooter up as new. The key is six
/// bytes the scooter accepts as its owner (the NAVEE account's user ID with an 0x88 marker). Daily use needs
/// no account or server once you have it.
struct OwnerKeyHelpView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var userIDText = ""
    @State private var showOtherWays = false

    /// The key derived from the typed decimal user ID, if it's a valid number that fits in six bytes.
    private var keyFromUserID: OwnerKey? {
        let digits = userIDText.filter(\.isNumber)
        guard !digits.isEmpty, let id = UInt64(digits) else { return nil }
        return OwnerKey.fromUserID(id)
    }

    var body: some View {
        List {
            Section {
                Text("Your scooter only answers to its owner. Pick one option below; you only do this once.")
                    .font(.callout)
            }

            Section {
                NavigationLink {
                    NaveeSignInView()
                } label: {
                    optionRow("Sign in with NAVEE", "My scooter is already in the NAVEE app",
                              "person.crop.circle.badge.checkmark")
                }
                DisclosureGroup("Already know your NAVEE user ID?", isExpanded: $showOtherWays) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("If you sign in to NAVEE with Apple, Google or Facebook there's no password to use above. If you already know your NAVEE account's numeric user ID, enter it here.")
                            .foregroundStyle(Theme.muted)
                    }
                    .font(.callout)
                    .padding(.vertical, 2)
                    TextField("NAVEE user ID", text: $userIDText)
                        .keyboardType(.numberPad)
                        .font(.system(.body, design: .monospaced))
                    if keyFromUserID != nil {
                        Button {
                            if let key = keyFromUserID { vm.ownerKeyHex = key.hex; vm.saveKey() }
                            dismiss()
                        } label: { Label("Use this ID", systemImage: "arrow.right.circle") }
                        .tint(Theme.accent)
                    } else if !userIDText.isEmpty {
                        Label("Not a valid user ID", systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(Theme.orange)
                    }
                }
            } header: {
                Text("Option 1 · Recommended")
            } footer: {
                Text("Both apps keep working. Your password is used once and never saved.")
            }

            Section {
                Button {
                    vm.ownerKeyHex = OwnerKey.generate().hex
                    vm.saveKey()
                    dismiss()
                } label: {
                    optionRow("Set up as new", "My scooter is new or reset and not linked to any account", "sparkles")
                }
                .tint(Theme.accent)
            } header: {
                Text("Option 2")
            } footer: {
                Text("For a scooter you own that isn't bound to a NAVEE account yet (new, or reset in the NAVEE app). A scooter that's already set up keeps its current owner and won't accept a new key.")
            }
        }
        .navigationTitle("Owner key")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func optionRow(_ title: LocalizedStringKey, _ subtitle: LocalizedStringKey, _ icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(Theme.muted)
            }
        } icon: { Image(systemName: icon) }
        .padding(.vertical, 2)
    }
}


/// Sign in to NAVEE once to read the account's user ID (NaveeAccount), then forget everything but the key.
struct NaveeSignInView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var captcha: NaveeAccount.Captcha?
    @State private var busy = false
    @State private var error: String?
    @State private var foundKey: OwnerKey?

    private var lang: String { Locale.current.language.languageCode?.identifier ?? "en" }

    var body: some View {
        Form {
            if let key = foundKey {
                Section {
                    Label("Got your key: ••••••••\(String(key.hex.suffix(4)))", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Theme.ok)
                    Button {
                        vm.ownerKeyHex = key.hex
                        vm.saveKey()
                        dismiss()
                    } label: { Label("Use this key", systemImage: "arrow.right.circle") }
                } footer: {
                    Text("Your password and NAVEE's sign-in have already been discarded. The key stays on this iPhone only.")
                }
            } else {
                Section {
                    TextField("Email", text: $email)
                        .textContentType(.username).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                } header: {
                    Text("Your NAVEE account")
                } footer: {
                    Text("If you sign in to NAVEE with Apple, Google or Facebook, there's no password to use here: open “Already know your NAVEE user ID?”.")
                }

                Section {
                    HStack {
                        if let c = captcha, let img = UIImage(data: c.jpeg) {
                            Image(uiImage: img).resizable().scaledToFit().frame(height: 44)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                        } else {
                            ProgressView().frame(height: 44)
                        }
                        Spacer()
                        Button { Task { await loadCaptcha() } } label: { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel("New code")
                    }
                    TextField("Code shown above", text: $code)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: {
                    Text("Verification code")
                } footer: {
                    Text("NAVEE asks for this picture code at every sign-in, in its own app too.")
                }

                Section {
                    Button {
                        Task { await signIn() }
                    } label: {
                        HStack {
                            Text("Get my owner key")
                            if busy { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(busy || email.isEmpty || password.isEmpty || code.isEmpty || captcha == nil)
                    if let error { Text(error).font(.footnote).foregroundStyle(Theme.orange) }
                } footer: {
                    Text("This sends your email and password to NAVEE's server (lj.naveetech.com) over HTTPS, once, the same way the NAVEE app signs in. Cruisr talks to no other server for this and saves nothing but the key. Signing in here may sign the NAVEE app out on this phone; just sign back in there.")
                }
            }
        }
        .navigationTitle("Sign in with NAVEE")
        .navigationBarTitleDisplayMode(.inline)
        .task { if captcha == nil { await loadCaptcha() } }
        .onDisappear { password = "" }
    }

    private func loadCaptcha() async {
        captcha = nil
        code = ""
        do {
            let (data, _) = try await URLSession.shared.data(for: NaveeAccount.captchaRequest(language: lang))
            captcha = try NaveeAccount.parseCaptcha(data)
        } catch let f as NaveeAccount.Failure {
            error = f.message
        } catch {
            self.error = String(localized: "Couldn't reach NAVEE. Check your internet connection and try again.")
        }
    }

    private func signIn() async {
        guard let c = captcha else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let request = NaveeAccount.loginRequest(email: email, password: password, captcha: c, code: code, language: lang)
            let (data, _) = try await URLSession.shared.data(for: request)
            password = ""
            foundKey = try NaveeAccount.ownerKey(fromLogin: data)
        } catch let f as NaveeAccount.Failure {
            error = f.message
            await loadCaptcha()          // each code works once
        } catch {
            self.error = String(localized: "Couldn't reach NAVEE. Check your internet connection and try again.")
        }
    }
}
