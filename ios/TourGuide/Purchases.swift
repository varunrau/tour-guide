import StoreKit

/// Buying tours, with Apple's in-app purchase. A tour is bought once and stays bought on that Apple ID.
extension Store {
    /// Reads what this Apple ID has bought, then keeps listening for purchases made or refunded elsewhere.
    func watchPurchases() async {
        await readPurchases()
        for await update in Transaction.updates {
            if case .verified(let transaction) = update {
                await readPurchases()
                await transaction.finish()
            }
        }
    }

    func readPurchases() async {
        var found: [String: String] = [:]
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.revocationDate == nil { found[transaction.productID] = result.jwsRepresentation }
        }
        let gained = Set(found.keys).subtracting(owned.keys)
        owned = found
        for product in gained { await unlock(product) }
    }

    /// Buys a tour. Returns false if the person cancelled, or the purchase waits for someone's approval.
    func buy(_ product: Product) async throws -> Bool {
        let result = try await product.purchase()
        guard case .success(let verification) = result, case .verified(let transaction) = verification else { return false }
        owned[product.id] = verification.jwsRepresentation
        // Counts the sale for the place at once; the App Store tells the server too, later.
        try? await api.recordPurchase(verification.jwsRepresentation)
        await transaction.finish()
        await unlock(product.id)
        return true
    }

    /// Restores purchases made on another device with this Apple ID.
    func restorePurchases() async throws {
        try await AppStore.sync()
        await readPurchases()
    }

    /// Fetches again every tour that a purchase opens, and saves it for offline use if it was saved before.
    private func unlock(_ product: String) async {
        for (id, tour) in tours where tour.locked == true && tour.unlockedBy == product {
            guard let full = try? await api.tour(id) else { continue }
            try? replace(full)
            if downloaded[id] != nil || library.contains(where: { $0.id == id }) { await download(id) }
        }
    }
}
