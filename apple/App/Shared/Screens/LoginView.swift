import AuthenticationServices
import SwiftUI
import WallpaperKit

/// Sign in with Apple, phone + SMS code (with resend countdown), or email.
struct LoginView: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var model: LoginViewModel
    @FocusState private var focused: Field?

    private enum Field: Hashable { case phone, code, email, password, name }

    init(session: SessionStore) {
        _model = StateObject(wrappedValue: LoginViewModel(session: session))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 6) {
                        Image(systemName: "photo.stack")
                            .font(.system(size: 44))
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                        Text("登录壁纸社区").font(.title2.weight(.semibold))
                        Text("收藏、评论、发布和购买壁纸")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 12)

                    appleButton

                    HStack {
                        VStack { Divider() }
                        Text("或").font(.caption).foregroundStyle(.secondary)
                        VStack { Divider() }
                    }

                    Picker("登录方式", selection: $model.method) {
                        ForEach(LoginViewModel.Method.allCases) { method in
                            Text(method.title).tag(method)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    switch model.method {
                    case .phone: phoneForm
                    case .email: emailForm
                    }

                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            if model.isWorking { ProgressView().controlSize(.small) }
                            Text(submitTitle)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!model.canSubmit || model.isWorking)
                    .keyboardShortcut(.defaultAction)

                    if model.isDemo {
                        Label("演示模式：任意手机号，验证码 \(MockWallpaperService.phoneCode)；或任意邮箱 + 8 位以上密码", systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Text("登录即表示你同意《用户协议》和《隐私政策》")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: 440)
                .frame(maxWidth: .infinity)
            }
            .inlineNavigationTitle(String(localized: "登录"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        model.stopCountdown()
                        dismiss()
                    }
                }
            }
            .errorAlert($model.errorMessage)
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 600)
        #endif
    }

    private var submitTitle: String {
        if model.method == .email && model.isRegistering { return String(localized: "注册并登录") }
        return String(localized: "登录")
    }

    // MARK: - Apple

    private var appleButton: some View {
        SignInWithAppleButton(.signIn) { request in
            request.requestedScopes = [.fullName, .email]
        } onCompletion: { result in
            handleApple(result)
        }
        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
        .frame(height: 46)
        .frame(maxWidth: .infinity)
        .disabled(model.isWorking)
        .accessibilityLabel(Text("通过 Apple 登录"))
    }

    private func handleApple(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case let .success(authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let token = String(data: tokenData, encoding: .utf8) else {
                model.errorMessage = String(localized: "Apple 登录失败，请重试")
                return
            }
            var displayName: String?
            if let components = credential.fullName {
                let formatted = PersonNameComponentsFormatter.localizedString(from: components, style: .default)
                displayName = formatted.isEmpty ? nil : formatted
            }
            Task {
                if await model.loginWithApple(identityToken: token, displayName: displayName) {
                    dismiss()
                }
            }
        case let .failure(error):
            if let authError = error as? ASAuthorizationError, authError.code == .canceled { return }
            model.errorMessage = String(localized: "Apple 登录失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Phone

    private var phoneForm: some View {
        VStack(spacing: 12) {
            TextField("手机号", text: $model.phone)
                .textFieldStyle(.roundedBorder)
                .focused($focused, equals: .phone)
                #if os(iOS)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                #endif
            HStack {
                TextField("验证码", text: $model.code)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused, equals: .code)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    #endif
                Button {
                    Task {
                        await model.sendCode()
                        if model.codeSent { focused = .code }
                    }
                } label: {
                    Text(model.countdown > 0 ? String(localized: "\(model.countdown) 秒后重发") : (model.codeSent ? String(localized: "重新发送") : String(localized: "获取验证码")))
                        .monospacedDigit()
                        .frame(minWidth: 96)
                }
                .buttonStyle(.bordered)
                .disabled(!model.canSendCode)
            }
        }
    }

    // MARK: - Email

    private var emailForm: some View {
        VStack(spacing: 12) {
            TextField("邮箱", text: $model.email)
                .textFieldStyle(.roundedBorder)
                .focused($focused, equals: .email)
                .autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                #endif
            SecureField("密码（至少 8 位）", text: $model.password)
                .textFieldStyle(.roundedBorder)
                .focused($focused, equals: .password)
                #if os(iOS)
                .textContentType(model.isRegistering ? .newPassword : .password)
                #endif
            if model.isRegistering {
                TextField("昵称（可选）", text: $model.displayName)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused, equals: .name)
            }
            Toggle("我是新用户，注册账号", isOn: $model.isRegistering)
                .font(.subheadline)
        }
    }

    private func submit() async {
        if await model.submit() {
            model.stopCountdown()
            dismiss()
        }
    }
}
