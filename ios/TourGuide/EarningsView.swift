import Charts
import SwiftUI

/// For a place that sells tours: each tour's price, how often it's opened and bought, what the place has earned, and its payouts.
struct EarningsView: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var summary: PartnerSummary?
    @State private var failure: String?
    @State private var working: String?

    var body: some View {
        Form {
            Group {
                if let summary {
                    Section {
                        LabeledContent("Earned", value: dollars(summary.earnedCents))
                        LabeledContent("Paid to you", value: dollars(summary.paidCents))
                        if summary.payoutsReady {
                            Label("Payouts are set up", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Button { setUpPayouts() } label: {
                                HStack { Label(summary.payoutsStarted ? "Finish Setting Up Payouts" : "Set Up Payouts", systemImage: "banknote"); Spacer(); if working == "payouts" { ProgressView() } }
                            }
                            .disabled(working != nil)
                        }
                    } footer: {
                        Text("You keep 75% of each sale after Apple’s 15% fee. Your share is paid each month, about six weeks after the month ends, once it reaches $25. Stripe pays it, and handles your tax forms.").note().foregroundStyle(Color.soft)
                    }
                    ForEach(summary.tours) { tour in tourSection(tour) }
                } else if failure == nil {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .listRowBackground(Color.panel)
        }
        .onPaper()
        .navigationTitle("Sales and Payouts")
        .refreshable { await load() }
        .task { await load() }
        .failureAlert("That didn’t work", message: $failure)
    }

    private func tourSection(_ tour: PartnerSummary.PartnerTour) -> some View {
        Section {
            Picker("Price", selection: Binding { tour.priceCents ?? 0 } set: { setPrice(tour, cents: $0) }) {
                Text("Free").tag(0)
                ForEach(tourPrices, id: \.self) { price in Text(price.formatted(.currency(code: "USD"))).tag(Int((price * 100).rounded())) }
            }
            .disabled(working != nil)
            if working == tour.id { ProgressView().frame(maxWidth: .infinity) }
            LabeledContent("Sold", value: tour.sales.formatted())
            LabeledContent("Earned", value: dollars(tour.earnedCents))
            if tour.testSales > 0 { LabeledContent("Test purchases", value: tour.testSales.formatted()) }
            VStack(alignment: .leading, spacing: 8) {
                Text("Opened, last 30 days").font(.subheadline).foregroundStyle(Color.soft)
                Chart {
                    ForEach(tour.opens, id: \.day) { day in
                        BarMark(x: .value("Day", Self.date(day.day), unit: .day), y: .value("Opens", day.count)).foregroundStyle(.tint)
                    }
                }
                .chartXScale(domain: Date.now.addingTimeInterval(-29 * 86_400)...Date.now)
                .frame(height: 120)
            }
            .padding(.vertical, 4)
        } header: {
            Text(tour.place.isEmpty ? tour.title : tour.place)
        } footer: {
            if tour.priceCents != nil, !tour.forSale { Text("Getting it ready to sell…").note().foregroundStyle(Color.soft) }
        }
    }

    private static func date(_ day: String) -> Date { (try? Date(day + "T00:00:00Z", strategy: .iso8601)) ?? .now }

    private func load() async {
        do { summary = try await store.api.partner() } catch { failure = error.localizedDescription }
    }

    private func setPrice(_ tour: PartnerSummary.PartnerTour, cents: Int) {
        working = tour.id
        Task {
            defer { working = nil }
            do {
                _ = try await store.api.setPrice(tour.id, dollars: cents == 0 ? nil : Double(cents) / 100)
                await load()
            } catch { failure = error.localizedDescription }
        }
    }

    private func setUpPayouts() {
        working = "payouts"
        Task {
            defer { working = nil }
            do { openURL(try await store.api.payoutsLink()) } catch { failure = error.localizedDescription }
        }
    }
}
