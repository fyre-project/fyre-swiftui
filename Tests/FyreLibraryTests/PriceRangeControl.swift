import FyreSwiftUI
import SwiftUI

/// The form control of the article "Write an Add-on Library". `DocumentationTests` compares both. This target only sees what is public.
public struct Prices: Codable, Equatable {
    var low: Double
    var high: Double
}

extension FyreElementRegistry {
    /// Lets the pages of your app ask for a price range.
    public func registerPriceRange() {
        registerFormControl("PriceRange", .json(Prices.self), valueAlias: "range", sendsEachMember: true) { control in
            PriceRangeView(control: control)
        }
    }
}

struct PriceRangeView: View {
    let control: FyreFormControl<Prices?>

    private var prices: Prices { control.value ?? Prices(low: 0, high: 100) }

    var body: some View {
        VStack {
            price("Lowest price", \.low)
            price("Highest price", \.high)
        }
        .disabled(control.isReadOnly)
        .onChange(of: control.value, initial: true) {
            control.setValidity(prices.low > prices.high ? "The lowest price is above the highest one." : nil)
        }
    }

    private func price(_ title: String, _ end: WritableKeyPath<Prices, Double>) -> some View {
        HStack {
            Text("\(title): \(prices[keyPath: end], format: .number)")
            Button("Less", systemImage: "minus") { change(end, by: -10) }
            Button("More", systemImage: "plus") { change(end, by: 10) }
        }
    }

    private func change(_ end: WritableKeyPath<Prices, Double>, by step: Double) {
        var prices = prices
        prices[keyPath: end] += step
        control.change(to: prices)
    }
}
