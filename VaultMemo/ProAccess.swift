import StoreKit
import SwiftUI

@MainActor
final class ProAccess: ObservableObject {
    static let monthly = "com.vaultmemo.pro.monthly"
    static let annual = "com.vaultmemo.pro.annual"
    static let products = [annual, monthly]
    static let allowance = 5

    @Published private(set) var isPro = false
    @Published private(set) var used: Int
    var remaining: Int { max(0, Self.allowance - used) }
    var canSave: Bool { isPro || remaining > 0 }

    private let defaults: UserDefaults
    private let usageKey = "successfulFreeSaves"
    private var updates: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        used = defaults.integer(forKey: usageKey)
        updates = Task { [weak self] in
            for await update in Transaction.updates {
                guard let self else { return }
                guard case let .verified(transaction) = update,
                      Self.products.contains(transaction.productID) else { continue }
                await refresh()
                await transaction.finish()
            }
        }
    }

    deinit { updates?.cancel() }

    func refresh() async {
        var entitled = false
        for await item in Transaction.currentEntitlements {
            if case let .verified(transaction) = item,
               Self.products.contains(transaction.productID),
               transaction.revocationDate == nil, !transaction.isUpgraded {
                entitled = true
            }
        }
        isPro = entitled
    }

    func recordFreeSave() {
        used += 1
        defaults.set(used, forKey: usageKey)
    }
}

struct PlanComparisonStyle: SubscriptionStoreControlStyle {
    @Environment(\.dynamicTypeSize) private var typeSize

    static func annualSavingsPercent(monthly: Decimal, annual: Decimal) -> Int? {
        let fullYear = monthly * 12
        guard monthly > 0, annual >= 0, annual < fullYear else { return nil }
        var savings = (fullYear - annual) * 100 / fullYear
        var wholePercent = Decimal()
        NSDecimalRound(&wholePercent, &savings, 0, .down)
        let percent = NSDecimalNumber(decimal: wholePercent).intValue
        return percent > 0 ? percent : nil
    }

    func makeBody(configuration: Configuration) -> some View {
        let monthly = configuration.options.first { $0.id == ProAccess.monthly }
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))

        layout {
            ForEach(configuration.options) { option in
                let annual = option.id == ProAccess.annual
                let savings = annual ? monthly.flatMap {
                    Self.annualSavingsPercent(monthly: $0.price, annual: option.price)
                } : nil

                Button(action: option.subscribe) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(option.displayName).font(.headline)
                        Text(annual ? "\(option.displayPrice)/yr" : "\(option.displayPrice)/mo")
                            .font(.title3.bold())
                        if let savings {
                            Text("Best Value — Save \(savings)%")
                                .font(.subheadline.bold())
                                .padding(.vertical, 4).padding(.horizontal, 8)
                                .foregroundStyle(.black)
                                .background(Color.orange, in: RoundedRectangle(cornerRadius: 6))
                        }
                        Spacer(minLength: 8)
                        Label("Subscribe", systemImage: "arrow.right.circle.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .multilineTextAlignment(.leading)
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(.background, in: .rect(cornerRadius: 14))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(savings != nil ? Color.orange : Color.secondary.opacity(0.4),
                                          lineWidth: savings != nil ? 2 : 1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal)
    }
}

struct Paywall: View {
    @ObservedObject var access: ProAccess
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SubscriptionStoreView(productIDs: ProAccess.products) {
                VStack(spacing: 12) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 52)).foregroundStyle(.tint)
                    Text("VaultMemo Pro").font(.largeTitle.bold())
                    Text("Save unlimited voice memos to your vault.")
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center).padding()
            }
            .subscriptionStoreControlStyle(PlanComparisonStyle())
            .storeButton(.visible, for: .restorePurchases)
            .storeButton(.hidden, for: .policies)
            .safeAreaInset(edge: .bottom) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 24) { policyLinks }
                    VStack { policyLinks }
                }
                .font(.footnote)
                .padding(.horizontal)
                .frame(maxWidth: .infinity)
                .background(.bar)
            }
            .onInAppPurchaseCompletion { _, _ in await access.refresh() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private var policyLinks: some View {
        Link("Privacy Policy", destination: URL(string: "https://jefframirez.github.io/vaultmemo-legal/privacy.html")!)
            .frame(minHeight: 44)
        Link("Terms of Use", destination: URL(string: "https://jefframirez.github.io/vaultmemo-legal/terms.html")!)
            .frame(minHeight: 44)
    }
}
