import SwiftUI
import WallpaperKit

/// Membership plans and, when opened from a paid wallpaper, its one-off purchase.
struct PaywallView: View {
    let context: PaywallContext
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var purchases: PurchaseManager
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var busyProduct: String?
    @State private var errorMessage: String?
    @State private var infoMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let wallpaper = context.wallpaper, wallpaper.access == .paid {
                        singlePurchase(wallpaper)
                    }
                    membershipSection
                    footer
                }
                .padding(20)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .inlineNavigationTitle(String(localized: "解锁壁纸"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                if purchases.catalog == nil { await purchases.loadProducts() }
            }
            .errorAlert($errorMessage)
            .alert("提示", isPresented: Binding(
                get: { infoMessage != nil },
                set: { if !$0 { infoMessage = nil } }
            )) {
                Button("好") { infoMessage = nil }
            } message: {
                Text(infoMessage ?? "")
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 560)
        #endif
    }

    // MARK: - Sections

    private func singlePurchase(_ wallpaper: Wallpaper) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                RemoteImage(urlString: wallpaper.thumbnailUrl, maxPixelSize: 300)
                    .frame(width: 72, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(wallpaper.title).font(.headline)
                    Text("单张购买，永久下载").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Button {
                Task { await buy(wallpaper: wallpaper) }
            } label: {
                HStack {
                    if busyProduct == wallpaper.id { ProgressView().controlSize(.small) }
                    Text("购买 \(purchases.displayPrice(for: wallpaper) ?? "")")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.pink)
            .controlSize(.large)
            .disabled(busyProduct != nil)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.secondary.opacity(0.08)))
    }

    private var membershipSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "crown.fill").foregroundStyle(.orange)
                Text("开通会员").font(.title3.weight(.semibold))
                if session.isMember {
                    Text("（已是会员，购买将顺延）").font(.caption).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                benefit("会员壁纸无限下载")
                benefit("支持创作者，会员收入按下载分成")
                benefit("macOS 与 iOS 通用")
            }
            if let catalog = purchases.catalog {
                if catalog.memberships.isEmpty {
                    Text("暂无可购买的会员方案").foregroundStyle(.secondary)
                }
                ForEach(catalog.memberships) { plan in
                    Button {
                        Task { await buy(membership: plan) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(plan.periodTitle).font(.headline)
                                Text("自动续期，可随时取消").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if busyProduct == plan.appleProductId {
                                ProgressView().controlSize(.small)
                            } else {
                                Text(purchases.displayPrice(for: plan))
                                    .font(.headline)
                                    .monospacedDigit()
                            }
                        }
                        .padding()
                        .contentShape(Rectangle())
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.accentColor.opacity(0.5)))
                    }
                    .buttonStyle(.plain)
                    .disabled(busyProduct != nil)
                    .accessibilityLabel(Text("\(plan.periodTitle)，\(purchases.displayPrice(for: plan))"))
                }
            } else if purchases.isLoading {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                Button("重新加载") { Task { await purchases.loadProducts() } }
            }
        }
    }

    private func benefit(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(.subheadline)
            .foregroundStyle(.primary)
            .symbolRenderingMode(.multicolor)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("恢复购买") {
                Task { await restore() }
            }
            .disabled(busyProduct != nil)
            if env.isDemoMode {
                Text("演示模式：购买不会产生真实扣费。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Text("订阅会在到期前 24 小时内自动续费，可在 App Store 账户设置中管理或取消。付款将在确认购买时从你的 Apple 账户扣除。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Actions

    private func buy(membership plan: MembershipProduct) async {
        busyProduct = plan.appleProductId
        defer { busyProduct = nil }
        do {
            let outcome = try await purchases.purchase(membership: plan)
            handle(outcome)
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }

    private func buy(wallpaper: Wallpaper) async {
        busyProduct = wallpaper.id
        defer { busyProduct = nil }
        do {
            let outcome = try await purchases.purchase(wallpaper: wallpaper)
            handle(outcome)
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }

    private func restore() async {
        busyProduct = "restore"
        defer { busyProduct = nil }
        do {
            try await purchases.restore()
            infoMessage = String(localized: "已恢复购买记录")
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }

    private func handle(_ outcome: PurchaseOutcome) {
        switch outcome {
        case .purchased:
            dismiss()
        case .cancelled:
            break
        case .pending:
            infoMessage = String(localized: "购买正在等待确认，完成后会自动生效")
        }
    }
}
