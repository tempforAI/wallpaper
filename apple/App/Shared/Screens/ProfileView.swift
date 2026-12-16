import SwiftUI
import WallpaperKit

/// 我的: account header, membership, collections, purchases, earnings, settings.
struct ProfileView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @State private var isEditing = false
    @State private var confirmLogout = false

    var body: some View {
        List {
            Section {
                if let user = session.user {
                    accountHeader(user)
                } else {
                    signedOutHeader
                }
            }

            if let user = session.user {
                Section {
                    membershipRow(user)
                }

                Section("我的内容") {
                    NavigationLink(value: AppRoute.list(.myUploads(nil))) {
                        Label("我的作品", systemImage: "square.and.arrow.up.on.square")
                    }
                    ForEach(MyCollection.allCases, id: \.self) { collection in
                        NavigationLink(value: AppRoute.list(.collection(collection))) {
                            Label(collection.title, systemImage: icon(for: collection))
                        }
                    }
                }

                Section("交易") {
                    NavigationLink(value: AppRoute.purchases) {
                        Label("购买记录", systemImage: "bag")
                    }
                    NavigationLink(value: AppRoute.earnings) {
                        Label("创作收益", systemImage: "yensign.circle")
                    }
                }
            }

            Section {
                #if os(iOS)
                NavigationLink {
                    SettingsView()
                } label: {
                    Label("设置", systemImage: "gearshape")
                }
                #else
                SettingsLink {
                    Label("设置…", systemImage: "gearshape")
                }
                #endif
                if session.isLoggedIn {
                    Button(role: .destructive) {
                        confirmLogout = true
                    } label: {
                        Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
            }
        }
        .navigationTitle("我的")
        .refreshable { await session.refresh() }
        .task { await session.refresh() }
        .sheet(isPresented: $isEditing) {
            if let user = session.user {
                EditProfileSheet(user: user)
                    .appEnvironment(env)
            }
        }
        .confirmationDialog("确定退出登录吗？", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) {
                Task { await session.logout() }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func accountHeader(_ user: Me) -> some View {
        HStack(spacing: 14) {
            AvatarView(urlString: user.avatarUrl, name: user.displayName, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(user.displayName).font(.title3.weight(.semibold))
                    if user.isMember {
                        Image(systemName: "crown.fill")
                            .foregroundStyle(.yellow)
                            .accessibilityLabel(Text("会员"))
                    }
                }
                if !user.bio.isEmpty {
                    Text(user.bio).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                Text(user.email ?? user.phone ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                isEditing = true
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("编辑资料"))
        }
        .padding(.vertical, 6)
    }

    private var signedOutHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("登录后可以收藏、评论、发布和购买壁纸")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button {
                env.isLoginPresented = true
            } label: {
                Text("登录 / 注册").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func membershipRow(_ user: Me) -> some View {
        if user.isMember {
            HStack {
                Label("会员有效", systemImage: "crown.fill")
                    .foregroundStyle(.orange)
                Spacer()
                if let expires = user.membership.expiresAt {
                    Text("到期 \(Formatters.day(expires))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Button("续费会员") { env.presentPaywall() }
        } else {
            Button {
                env.presentPaywall()
            } label: {
                HStack {
                    Label("开通会员", systemImage: "crown")
                    Spacer()
                    Text("畅享全部会员壁纸")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func icon(for collection: MyCollection) -> String {
        switch collection {
        case .favorites: return "star"
        case .likes: return "heart"
        case .downloads: return "arrow.down.circle"
        }
    }
}

/// Edit display name and bio (`PATCH /v1/me`).
struct EditProfileSheet: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var displayName: String
    @State private var bio: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(user: Me) {
        _displayName = State(initialValue: user.displayName)
        _bio = State(initialValue: user.bio)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("昵称", text: $displayName)
                TextField("简介", text: $bio, axis: .vertical)
                    .lineLimit(2...5)
            }
            .formStyle(.grouped)
            .inlineNavigationTitle(String(localized: "编辑资料"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save() } }
                        .disabled(isSaving || displayName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .errorAlert($errorMessage)
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 260)
        #endif
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await session.update(MePatch(displayName: displayName.trimmingCharacters(in: .whitespaces), bio: bio))
            dismiss()
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }
}
