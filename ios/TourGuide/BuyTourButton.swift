import StoreKit
import SwiftUI

/// Buys the whole of a tour whose stops after the first are held back. The price comes from the App Store, in the buyer's currency.
struct BuyTourButton: View {
    @Environment(Store.self) private var store
    let tour: Tour
    @State private var product: Product?
    @State private var working = false
    @State private var failure: String?

    private var productID: String? { tour.unlockedBy ?? tour.productId }

    var body: some View {
        VStack(spacing: 8) {
            Button { buy() } label: {
                Group {
                    if working { ProgressView() } else if let product { Text("Buy the Full Tour · \(product.displayPrice)") } else { Text("Buy the Full Tour") }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .font(.headline)
            .disabled(product == nil || working)
            Button("Restore Purchases") { restore() }.font(.footnote).disabled(working)
        }
        .task(id: productID) {
            guard let productID else { return }
            product = try? await Product.products(for: [productID]).first
        }
        .failureAlert("That didn’t work", message: $failure)
    }

    private func buy() {
        guard let product else { return }
        working = true
        Task {
            defer { working = false }
            do { _ = try await store.buy(product) } catch { failure = error.localizedDescription }
        }
    }

    private func restore() {
        working = true
        Task {
            defer { working = false }
            do { try await store.restorePurchases() } catch { failure = error.localizedDescription }
        }
    }
}
