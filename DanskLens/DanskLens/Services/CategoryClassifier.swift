import Foundation

/// Fills the sheet's `Category` column from the Danish text.
///
/// Deliberately a keyword table rather than a model: it is instant, offline,
/// explainable, and the user can always correct a row in History.
enum CategoryClassifier {
    static func category(forDanish danish: String, english: String = "") -> ItemCategory {
        let haystack = ScanEntry.normalisedKey(for: danish) + " " + english.lowercased()
        let words = Set(haystack.split(separator: " ").map(String.init))

        for (category, keywords) in ordered {
            if !keywords.isDisjoint(with: words) { return category }
            // Catch compounds such as "letmælksprodukt" or "kyllingefilet".
            if keywords.contains(where: { $0.count >= 4 && haystack.contains($0) }) {
                return category
            }
        }
        return .other
    }

    /// Evaluated in order — the first match wins, so put the specific
    /// categories (Sign) ahead of the broad ones.
    private static let ordered: [(ItemCategory, Set<String>)] = [
        (.sign, ["tilbud", "udsalg", "spar", "pant", "kasse", "kasser", "indgang", "udgang",
                 "åbningstider", "lukket", "selvbetjening", "rabat", "medlemspris",
                 "offer", "discount", "entrance", "exit", "checkout", "sale"]),
        (.dairy, ["mælk", "mælke", "fløde", "smør", "ost", "yoghurt", "skyr", "æg", "ymer",
                  "kærnemælk", "flødeost", "creme", "milk", "cheese", "butter", "cream",
                  "yoghurt", "egg", "eggs", "dairy"]),
        (.meat, ["kød", "oksekød", "svinekød", "kylling", "kalkun", "lam", "bacon", "pølser",
                 "skinke", "frikadeller", "fisk", "laks", "torsk", "rejer", "sild", "tun",
                 "leverpostej", "meat", "beef", "pork", "chicken", "fish", "salmon", "ham",
                 "sausage", "bacon"]),
        (.produce, ["frugt", "grøntsag", "grøntsager", "æble", "æbler", "pære", "banan",
                    "appelsin", "citron", "jordbær", "blåbær", "hindbær", "vindruer",
                    "kartofler", "gulerødder", "gulerod", "løg", "hvidløg", "tomat", "tomater",
                    "agurk", "salat", "spinat", "broccoli", "blomkål", "champignon",
                    "peberfrugt", "avocado", "majs", "ærter", "bønner", "fruit", "vegetable",
                    "apple", "banana", "tomato", "potato", "carrot", "onion", "salad"]),
        (.bakery, ["brød", "rugbrød", "franskbrød", "boller", "kage", "kiks", "knækbrød",
                   "bagerens", "bageri", "bread", "cake", "roll", "rolls", "biscuit", "bakery"]),
        (.frozen, ["frossen", "frost", "dybfrost", "frozen", "is", "ice"]),
        (.drinks, ["vand", "danskvand", "juice", "sodavand", "øl", "vin", "rødvin", "hvidvin",
                   "kaffe", "te", "kakao", "water", "juice", "soda", "beer", "wine", "coffee",
                   "tea", "drink", "drikkevarer"]),
        (.snacks, ["chokolade", "slik", "chips", "nødder", "snack", "snacks", "chocolate",
                   "candy", "sweets", "crisps", "nuts"]),
        (.household, ["opvaskemiddel", "vaskemiddel", "toiletpapir", "køkkenrulle", "sæbe",
                      "tandpasta", "shampoo", "affaldsposer", "rengøring", "husholdning",
                      "detergent", "soap", "toilet", "cleaning", "paper"]),
        (.pantry, ["mel", "sukker", "salt", "peber", "gær", "havregryn", "ris", "pasta",
                   "nudler", "olie", "eddike", "honning", "marmelade", "syltetøj", "ketchup",
                   "sennep", "remoulade", "mayonnaise", "suppe", "krydderier", "konserves",
                   "flour", "sugar", "salt", "rice", "pasta", "oil", "vinegar", "honey",
                   "jam", "sauce", "spice", "spices"])
    ]
}
