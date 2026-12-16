import SwiftUI
import WallpaperKit

/// 创作收益 (`GET /v1/creator/earnings`): pending / paid totals and the ledger.
struct EarningsView: View {
    @StateObject private var model: EarningsViewModel
    @ObservedObject private var entries: PagedList<LedgerEntry>

    init(service: any WallpaperService) {
        let viewModel = EarningsViewModel(service: service)
        _model = StateObject(wrappedValue: viewModel)
        _entries = ObservedObject(wrappedValue: viewModel.entries)
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 0) {
                    total(title: String(localized: "待结算"), cents: model.pendingCents)
                    Divider()
                    total(title: String(localized: "已结算"), cents: model.paidCents)
                }
                .padding(.vertical, 8)
            } footer: {
                Text("收益 = 售价 − 商店手续费 − 平台分成。会员下载按月分配。")
            }

            Section("明细") {
                if entries.items.isEmpty {
                    if !entries.hasLoaded || entries.isLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if let message = entries.errorMessage {
                        VStack(alignment: .leading) {
                            Text(message).foregroundStyle(.secondary)
                            Button("重试") { Task { await entries.refresh() } }
                        }
                    } else {
                        Text("还没有收益记录").foregroundStyle(.secondary)
                    }
                }
                ForEach(entries.items) { entry in
                    LedgerRow(entry: entry, currency: model.currency)
                        .task { await entries.loadMoreIfNeeded(currentItem: entry) }
                }
            }
        }
        .inlineNavigationTitle(String(localized: "创作收益"))
        .refreshable { await entries.refresh() }
        .task { if !entries.hasLoaded { await entries.refresh() } }
    }

    private func total(title: String, cents: Int) -> some View {
        VStack(spacing: 4) {
            Text(Formatters.price(cents: cents, currency: model.currency))
                .font(.title2.weight(.semibold))
                .monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct LedgerRow: View {
    let entry: LedgerEntry
    let currency: String

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.sourceTitle).font(.subheadline)
                Text(Formatters.day(entry.createdAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("售价 \(Formatters.price(cents: abs(entry.grossCents), currency: currency)) · 手续费 \(Formatters.price(cents: abs(entry.storeFeeCents + entry.platformFeeCents), currency: currency))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(signedAmount)
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(entry.creatorCents >= 0 ? Color.green : Color.red)
                Text(entry.isPaid ? "已结算" : "待结算")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Refund entries carry negative amounts.
    private var signedAmount: String {
        let formatted = Formatters.price(cents: abs(entry.creatorCents), currency: currency)
        return entry.creatorCents >= 0 ? "+" + formatted : "−" + formatted
    }
}
