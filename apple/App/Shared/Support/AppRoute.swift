import SwiftUI
import WallpaperKit

/// Every pushable screen. Used with `NavigationStack` + `navigationDestination(for:)`.
enum AppRoute: Hashable {
    case wallpaper(Wallpaper)
    case user(String)
    case list(WallpaperListSource)
    case category(WallpaperCategory)
    case tag(String)
    case search
    case purchases
    case earnings
}

/// Resolves a route to its screen, reading shared objects from the environment.
struct RouteDestination: View {
    let route: AppRoute
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        switch route {
        case let .wallpaper(wallpaper):
            WallpaperDetailView(wallpaper: wallpaper, service: env.service, downloads: env.downloads)
        case let .user(id):
            UserProfileView(userId: id, service: env.service)
        case let .list(source):
            WallpaperListScreen(source: source, service: env.service)
        case let .category(category):
            FilteredFeedScreen(title: category.name, service: env.service, category: category, tag: nil)
        case let .tag(tag):
            FilteredFeedScreen(title: "#\(tag)", service: env.service, category: nil, tag: tag)
        case .search:
            SearchView(service: env.service)
        case .purchases:
            PurchasesView(service: env.service)
        case .earnings:
            EarningsView(service: env.service)
        }
    }
}

extension View {
    /// Registers `AppRoute` destinations on the enclosing `NavigationStack`.
    func appNavigationDestinations() -> some View {
        navigationDestination(for: AppRoute.self) { route in
            RouteDestination(route: route)
        }
    }

    /// Injects the shared objects every screen reads.
    func appEnvironment(_ env: AppEnvironment) -> some View {
        self
            .environmentObject(env)
            .environmentObject(env.session)
            .environmentObject(env.purchases)
            .environmentObject(env.downloads)
    }

    /// Login sheet and paywall, presented from anywhere via `AppEnvironment`.
    func appSheets(_ env: AppEnvironment) -> some View {
        modifier(AppSheetsModifier(env: env))
    }

    /// Shows `message` in an alert and clears it on dismiss.
    func errorAlert(_ message: Binding<String?>, title: LocalizedStringKey = "出错了") -> some View {
        alert(
            title,
            isPresented: Binding(
                get: { message.wrappedValue != nil },
                set: { if !$0 { message.wrappedValue = nil } }
            ),
            presenting: message.wrappedValue
        ) { _ in
            Button("好") { message.wrappedValue = nil }
        } message: { text in
            Text(text)
        }
    }

    /// Inline title on iOS; plain title on macOS.
    func inlineNavigationTitle(_ title: String) -> some View {
        #if os(iOS)
        return self.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        #else
        return self.navigationTitle(title)
        #endif
    }
}

private struct AppSheetsModifier: ViewModifier {
    @ObservedObject var env: AppEnvironment

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $env.isLoginPresented) {
                LoginView(session: env.session)
                    .appEnvironment(env)
            }
            .sheet(item: $env.paywall) { context in
                PaywallView(context: context)
                    .appEnvironment(env)
            }
    }
}

/// Small capsule shown while the app runs on built-in demo data.
struct DemoBadge: View {
    var body: some View {
        Text("演示数据")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.orange.opacity(0.2)))
            .foregroundStyle(.orange)
            .accessibilityLabel(Text("当前使用演示数据，未连接服务器"))
    }
}

/// Access badge (会员 / 价格) drawn on cards and the detail screen.
struct AccessBadge: View {
    let wallpaper: Wallpaper
    var priceText: String?

    var body: some View {
        switch wallpaper.access {
        case .free:
            EmptyView()
        case .membership:
            label(Text("会员"), systemImage: "crown.fill", tint: .yellow)
        case .paid:
            if wallpaper.viewer.owned {
                label(Text("已购"), systemImage: "checkmark.seal.fill", tint: .green)
            } else {
                label(Text(priceText ?? String(localized: "付费")), systemImage: "lock.fill", tint: .pink)
            }
        }
    }

    private func label(_ text: Text, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: systemImage)
            text
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.ultraThinMaterial, in: Capsule())
        .foregroundStyle(tint)
    }
}
