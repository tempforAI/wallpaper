import SwiftUI
import WallpaperKit

/// Server URL, cache, account deletion, privacy and about.
/// On macOS this is the Settings window and also shows desktop options.
struct SettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var downloads: DownloadManager

    @State private var serverText = ""
    @State private var isTesting = false
    @State private var testResult: String?
    @State private var cacheSize: Int64 = 0
    @State private var confirmClear = false
    @State private var confirmDelete = false
    @State private var isDeleting = false
    @State private var showPrivacy = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            #if os(macOS)
            MacDesktopSettingsSection()
            #endif

            Section {
                TextField("服务器地址", text: $serverText, prompt: Text("https://api.example.com"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit { save() }
                HStack {
                    Button("测试连接") { Task { await test() } }
                        .disabled(isTesting || serverText.trimmingCharacters(in: .whitespaces).isEmpty)
                    if isTesting { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("保存") { save() }
                        .buttonStyle(.borderedProminent)
                }
                if let testResult {
                    Text(testResult).font(.caption).foregroundStyle(.secondary)
                }
                if env.serverURL != nil {
                    Button("改用演示数据") {
                        serverText = ""
                        save()
                    }
                }
            } header: {
                Text("服务器")
            } footer: {
                Text(env.isDemoMode
                     ? String(localized: "当前使用内置演示数据，无需网络。填写服务器地址后连接真实服务。")
                     : String(localized: "当前服务器：\(env.serverURL?.absoluteString ?? "")"))
            }

            Section("存储") {
                LabeledContent("缓存与下载", value: DiskUsage.formatted(cacheSize))
                Button("清除缓存", role: .destructive) { confirmClear = true }
            }

            Section("隐私") {
                Button("隐私说明") { showPrivacy = true }
                if session.isLoggedIn {
                    Button("注销账号", role: .destructive) { confirmDelete = true }
                        .disabled(isDeleting)
                }
            }

            Section("关于") {
                LabeledContent("版本", value: Self.versionString)
                LabeledContent("数据", value: env.isDemoMode ? String(localized: "演示数据") : String(localized: "在线"))
            }
        }
        .formStyle(.grouped)
        .inlineNavigationTitle(String(localized: "设置"))
        .task {
            serverText = env.serverURL?.absoluteString ?? ""
            await refreshCacheSize()
        }
        .confirmationDialog("清除图片缓存和已下载的壁纸？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { Task { await clearCache() } }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("注销账号", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("永久注销", role: .destructive) { Task { await deleteAccount() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("账号及其发布的内容将被永久删除且无法恢复。")
        }
        .sheet(isPresented: $showPrivacy) { PrivacySheet() }
        .errorAlert($errorMessage)
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
    }

    static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

    private func save() {
        do {
            try env.setServerURL(serverText)
            serverText = env.serverURL?.absoluteString ?? ""
            testResult = env.isDemoMode ? String(localized: "已切换到演示数据") : String(localized: "已保存")
        } catch {
            errorMessage = String(localized: "服务器地址无效，请以 http:// 或 https:// 开头")
        }
    }

    private func test() async {
        isTesting = true
        defer { isTesting = false }
        do {
            try await env.testConnection(serverText)
            testResult = String(localized: "连接成功")
        } catch {
            testResult = String(localized: "连接失败：\(ErrorText.message(for: error) ?? "")")
        }
    }

    private func refreshCacheSize() async {
        let images = await ImageLoader.shared.diskUsage()
        cacheSize = images + downloads.diskUsage()
    }

    private func clearCache() async {
        await ImageLoader.shared.clearCache()
        downloads.clearAll()
        await refreshCacheSize()
    }

    private func deleteAccount() async {
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await session.deleteAccount()
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }
}

struct PrivacySheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("我们收集哪些信息").font(.headline)
                    Text("账号信息（手机号、邮箱或 Apple 匿名标识）、你发布的作品与评论、购买记录。用于登录、展示内容和结算创作收益。")
                    Text("相册权限").font(.headline)
                    Text("仅在你选择发布作品或保存壁纸时访问。保存壁纸只请求“添加照片”权限。")
                    Text("数据存储").font(.headline)
                    Text("登录凭证保存在系统钥匙串中；图片缓存和下载的壁纸保存在本机，可在设置中清除。")
                    Text("注销账号").font(.headline)
                    Text("你可以随时在设置中注销账号，服务器将删除你的账号数据。")
                }
                .padding()
            }
            .inlineNavigationTitle(String(localized: "隐私说明"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 420)
        #endif
    }
}
