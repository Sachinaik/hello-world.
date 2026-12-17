import Foundation

/// Spreadsheet `Category` column. Raw values are written verbatim into the
/// master sheet, so keep them stable once a user has months of history.
enum ItemCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case dairy = "Dairy"
    case produce = "Produce"
    case meat = "Meat"
    case bakery = "Bakery"
    case pantry = "Pantry"
    case frozen = "Frozen"
    case drinks = "Drinks"
    case snacks = "Snacks"
    case household = "Household"
    case sign = "Sign"
    case other = "Other"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .dairy: "drop.fill"
        case .produce: "carrot.fill"
        case .meat: "fork.knife"
        case .bakery: "birthday.cake.fill"
        case .pantry: "shippingbox.fill"
        case .frozen: "snowflake"
        case .drinks: "cup.and.saucer.fill"
        case .snacks: "takeoutbag.and.cup.and.straw.fill"
        case .household: "house.fill"
        case .sign: "signpost.right.fill"
        case .other: "tag.fill"
        }
    }
}
