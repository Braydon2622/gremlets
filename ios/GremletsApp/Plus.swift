import SwiftUI
import StoreKit

/// Gremlets Plus, the paid tier (StoreKit 2). Free: the widget, the Live Activity, alerts and the evening recap.
/// Plus: the remote desk (answering Claude, reviewing and committing its changes, queuing tasks), the Apple Watch app
/// and the PC. The subscriptions are set up in App Store Connect (docs/APP-STORE.md); builds from Xcode and
/// TestFlight have everything unlocked, so nothing changes for development.
@MainActor
final class Plus: ObservableObject {
    static let shared = Plus()
    static let ids = ["com.braydonhart.gremlets.plus.monthly", "com.braydonhart.gremlets.plus.yearly"]

    @Published private(set) var active = false
    @Published private(set) var products: [Product] = []
    @Published private(set) var development = true
    @Published private(set) var busy = false
    @Published var problem: String?

    var unlocked: Bool { active || development }
    private var listener: Task<Void, Never>?

    func start() async {
        if listener == nil {
            listener = Task { for await u in Transaction.updates { if case .verified(let t) = u { await t.finish() }; await self.refresh() } }
        }
        if case .verified(let app)? = try? await AppTransaction.shared {
            development = app.environment != .production
        }
        products = ((try? await Product.products(for: Self.ids)) ?? []).sorted { $0.price < $1.price }
        await refresh()
    }

    func refresh() async {
        var on = false
        for await r in Transaction.currentEntitlements {
            if case .verified(let t) = r, Self.ids.contains(t.productID), t.revocationDate == nil { on = true }
        }
        active = on
    }

    func buy(_ p: Product) async {
        busy = true; defer { busy = false }
        do {
            switch try await p.purchase() {
            case .success(.verified(let t)): await t.finish(); await refresh()
            case .success(.unverified): problem = "The App Store couldn't confirm that purchase."
            case .pending: problem = "Waiting for approval (Ask to Buy, or a payment check)."
            default: break
            }
        } catch { problem = error.localizedDescription }
    }

    func restore() async {
        busy = true; defer { busy = false }
        do { try await AppStore.sync(); await refresh() } catch { problem = error.localizedDescription }
        if !active { problem = "No Gremlets Plus subscription on this Apple Account." }
    }
}

/// Shown in place of the remote desk without Plus.
struct PlusCard: View {
    @ObservedObject var plus = Plus.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Gremlets Plus", systemImage: "sparkles").font(.title3.weight(.bold))
            VStack(alignment: .leading, spacing: 6) {
                feature("hand.raised.fill", "Allow, deny and answer Claude from your phone while you're away")
                feature("doc.text.magnifyingglass", "Review Claude's changes, then commit, ask for changes or discard")
                feature("text.badge.plus", "Queue the next task, or ask Siri to")
                feature("applewatch", "Answer from your Apple Watch")
                feature("pc", "Claude on your Windows PC too")
            }
            if plus.products.isEmpty {
                Text("Not available right now.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(plus.products, id: \.id) { p in
                Button { Task { await plus.buy(p) } } label: {
                    HStack {
                        Text(p.displayName)
                        Spacer()
                        Text(p.displayPrice + (p.subscription.map { " / " + period($0.subscriptionPeriod) } ?? ""))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(plus.busy)
            }
            Button("Restore Purchase") { Task { await plus.restore() } }.font(.footnote).disabled(plus.busy)
            if let p = plus.problem { Text(p).font(.footnote).foregroundStyle(.orange) }
            Text("Payment is charged to your Apple Account. The subscription renews automatically unless you cancel at least 24 hours before the period ends; manage it in Settings.")
                .font(.caption2).foregroundStyle(.secondary)
            HStack(spacing: 16) {
                Link("Terms of Use", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                Link("Privacy Policy", destination: URL(string: "https://braydonhartai.com/gremlets/privacy/")!)
            }
            .font(.caption)
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        Label { Text(text).font(.subheadline) } icon: { Image(systemName: icon).foregroundStyle(.tint) }
    }

    private func period(_ p: Product.SubscriptionPeriod) -> String {
        switch p.unit {
        case .year: "year"
        case .month: p.value == 1 ? "month" : "\(p.value) months"
        case .week: "week"
        default: "\(p.value) days"
        }
    }
}
