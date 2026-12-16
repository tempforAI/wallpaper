import SwiftUI
import WallpaperKit

/// 购买记录 (`GET /v1/me/purchases`).
struct PurchasesView: View {
    @StateObject private var model: PurchasesViewModel
    @ObservedObject private var list: PagedList<Purchase>

    init(service: any WallpaperService) {
        let viewModel = PurchasesViewModel(service: service)
        _model = StateObject(wrappedValue: viewModel)
        _list = ObservedObject(wrappedValue: viewModel.list)
    }

    var body: some View {
        Group {
            if list.items.isEmpty {
                if !list.hasLoaded || list.isLoading {
                    ProgressView()
                } else if let message = list.errorMessage {
                    ContentUnavailableView {
                        Label("加载失败", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("重试") { Task { await list.refresh() } }
                    }
                } else {
                    ContentUnavailableView("暂无购买记录", systemImage: "bag")
                }
            } else {
                List(list.items) { purchase in
                    PurchaseRow(purchase: purchase)
                        .task { await list.loadMoreIfNeeded(currentItem: purchase) }
                }
                .refreshable { await list.refresh() }
            }
        }
        .inlineNavigationTitle(String(localized: "购买记录"))
        .task { if !list.hasLoaded { await list.refresh() } }
    }
}

struct PurchaseRow: View {
    let purchase: Purchase

    var body: some View {
        HStack {
            Image(systemName: purchase.kind == .membership ? "crown.fill" : "photo.fill")
                .foregroundStyle(purchase.kind == .membership ? Color.orange : Color.accentColor)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(purchase.kind == .membership ? "会员" : "单张壁纸").font(.headline)
                Text(Formatters.day(purchase.purchasedAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let expires = purchase.expiresAt {
                    Text("有效期至 \(Formatters.day(expires))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(Formatters.price(cents: purchase.amountCents, currency: purchase.currency))
                    .monospacedDigit()
                Text(purchase.status.title)
                    .font(.caption)
                    .foregroundStyle(purchase.status == .active ? Color.green : Color.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
