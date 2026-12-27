import SwiftUI

// MARK: - PartialRangeFrom<Int>
// Supports: 5... (5 or more)
extension PartialRangeFrom<Int>: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        // Look for postfix "..." operator, e.g., 5...
        if case .postfix(let operand, "...") = syntax,
           let lowerBound = Int(syntax: operand) {
            self = lowerBound...
            return
        }
        return nil
    }
}

// MARK: - PartialRangeThrough<Int>
// Supports: ...5 (up to and including 5)
extension PartialRangeThrough<Int>: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        // Look for prefix "..." operator, e.g., ...5
        if case .prefix("...", let operand) = syntax,
           let upperBound = Int(syntax: operand) {
            self = ...upperBound
            return
        }
        return nil
    }
}

// MARK: - ClosedRange
// Supports: 2...5 (2 to 5 inclusive), 0.5...1 and "a"..."f"
extension ClosedRange: SyntaxConvertible where Bound: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        // Look for infix "..." operator, e.g., 2...5
        if case .infix(let lhs, "...", let rhs) = syntax,
           let lowerBound = Bound(syntax: lhs),
           let upperBound = Bound(syntax: rhs),
           lowerBound <= upperBound {
            self = lowerBound...upperBound
            return
        }
        return nil
    }
}
