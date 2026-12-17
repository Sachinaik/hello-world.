import Foundation

/// A small, bundled Danish → English grocery glossary.
///
/// Two jobs:
///  1. Last-resort engine when neither the on-device models nor an API
///     fallback are available (notably in the Simulator, where the Translation
///     framework cannot download language packs).
///  2. Instant answers for the words a shopper meets on every single trip, so
///     those pills never wait on a translation round trip.
enum BuiltInGlossary {
    /// Exact match on the normalised phrase, then a single-word fallback for
    /// compound labels like "ØKOLOGISK MINIMÆLK".
    static func lookup(_ text: String) -> String? {
        let key = ScanEntry.normalisedKey(for: text)
        if let direct = table[key] { return direct }

        let words = key.split(separator: " ").map(String.init)
        guard words.count > 1, words.count <= 4 else { return nil }
        let mapped = words.map { table[$0] ?? $0 }
        // Only answer if we actually recognised something.
        guard zip(words, mapped).contains(where: { $0 != $1 }) else { return nil }
        return mapped.joined(separator: " ")
    }

    static let table: [String: String] = [
        // Dairy
        "mælk": "milk", "sødmælk": "whole milk", "letmælk": "semi-skimmed milk",
        "minimælk": "skimmed milk", "skummetmælk": "skimmed milk",
        "kærnemælk": "buttermilk", "fløde": "cream", "piskefløde": "whipping cream",
        "madlavningsfløde": "cooking cream", "creme fraiche": "sour cream",
        "smør": "butter", "margarine": "margarine", "ost": "cheese",
        "flødeost": "cream cheese", "revet ost": "grated cheese",
        "yoghurt": "yoghurt", "skyr": "skyr", "æg": "eggs", "ymer": "ymer (soured milk)",
        // Produce
        "frugt": "fruit", "grøntsager": "vegetables", "æble": "apple", "æbler": "apples",
        "pære": "pear", "banan": "banana", "appelsin": "orange", "citron": "lemon",
        "jordbær": "strawberries", "blåbær": "blueberries", "hindbær": "raspberries",
        "vindruer": "grapes", "kartofler": "potatoes", "gulerødder": "carrots",
        "løg": "onion", "hvidløg": "garlic", "tomat": "tomato", "tomater": "tomatoes",
        "agurk": "cucumber", "salat": "lettuce", "spinat": "spinach", "broccoli": "broccoli",
        "blomkål": "cauliflower", "champignon": "mushrooms", "peberfrugt": "bell pepper",
        "avocado": "avocado", "majs": "corn", "ærter": "peas", "bønner": "beans",
        // Meat & fish
        "kød": "meat", "oksekød": "beef", "hakket oksekød": "ground beef",
        "svinekød": "pork", "kylling": "chicken", "kyllingebryst": "chicken breast",
        "kalkun": "turkey", "lam": "lamb", "bacon": "bacon", "pølser": "sausages",
        "skinke": "ham", "leverpostej": "liver pâté", "frikadeller": "meatballs",
        "fisk": "fish", "laks": "salmon", "torsk": "cod", "rejer": "shrimp",
        "sild": "herring", "tun": "tuna", "fiskefilet": "fish fillet",
        // Bakery & pantry
        "brød": "bread", "rugbrød": "rye bread", "franskbrød": "white bread",
        "boller": "bread rolls", "kage": "cake", "kiks": "biscuits", "knækbrød": "crispbread",
        "mel": "flour", "hvedemel": "wheat flour", "sukker": "sugar", "salt": "salt",
        "peber": "pepper", "gær": "yeast", "havregryn": "rolled oats", "ris": "rice",
        "pasta": "pasta", "nudler": "noodles", "olie": "oil", "olivenolie": "olive oil",
        "eddike": "vinegar", "honning": "honey", "marmelade": "jam", "syltetøj": "jam",
        "ketchup": "ketchup", "sennep": "mustard", "remoulade": "remoulade",
        "mayonnaise": "mayonnaise", "suppe": "soup", "krydderier": "spices",
        // Drinks
        "vand": "water", "danskvand": "sparkling water", "juice": "juice",
        "æblejuice": "apple juice", "appelsinjuice": "orange juice", "sodavand": "soda",
        "øl": "beer", "vin": "wine", "rødvin": "red wine", "hvidvin": "white wine",
        "kaffe": "coffee", "te": "tea", "kakao": "cocoa",
        // Snacks & frozen
        "chokolade": "chocolate", "slik": "sweets", "chips": "crisps", "nødder": "nuts",
        "is": "ice cream", "frossen": "frozen", "frost": "frozen", "dybfrost": "deep frozen",
        // Household
        "opvaskemiddel": "dish soap", "vaskemiddel": "laundry detergent",
        "toiletpapir": "toilet paper", "køkkenrulle": "paper towels", "sæbe": "soap",
        "tandpasta": "toothpaste", "shampoo": "shampoo", "affaldsposer": "bin bags",
        "husholdningsfilm": "cling film", "stanniol": "aluminium foil",
        // Label / sign vocabulary a shopper actually needs
        "tilbud": "offer", "pris": "price", "spar": "save", "nyhed": "new",
        "økologisk": "organic", "øko": "organic", "glutenfri": "gluten free",
        "laktosefri": "lactose free", "sukkerfri": "sugar free", "uden": "without",
        "med": "with", "ingredienser": "ingredients", "indhold": "contents",
        "næringsindhold": "nutritional content", "energi": "energy", "fedt": "fat",
        "heraf mættede fedtsyrer": "of which saturated fat", "kulhydrat": "carbohydrate",
        "kulhydrater": "carbohydrates", "heraf sukkerarter": "of which sugars",
        "kostfibre": "dietary fibre", "protein": "protein", "allergener": "allergens",
        "kan indeholde spor af": "may contain traces of", "nødder og mandler": "nuts and almonds",
        "mindst holdbar til": "best before", "sidste anvendelsesdato": "use by",
        "opbevares køligt": "keep refrigerated", "opbevaring": "storage",
        "nettovægt": "net weight", "stk": "pcs", "pakke": "pack", "pose": "bag",
        "flaske": "bottle", "dåse": "can", "bæger": "tub", "kasse": "box",
        "pant": "deposit", "kasse lukket": "checkout closed", "åbningstider": "opening hours",
        "indgang": "entrance", "udgang": "exit", "kasser": "checkouts", "kurv": "basket",
        "selvbetjening": "self-service", "lukket": "closed", "åben": "open",
        "udsalg": "sale", "rabat": "discount", "medlemspris": "member price",
        "kun": "only", "gratis": "free", "ny": "new", "frisk": "fresh",
        "hjemmelavet": "homemade", "fuldkorn": "whole grain", "fedtfattig": "low fat",
        "mælkefri": "dairy free", "vegansk": "vegan", "vegetarisk": "vegetarian",
        "svinekødsfri": "pork free", "halal": "halal", "varedeklaration": "product declaration"
    ]
}

/// `TranslationService` wrapper around the glossary, so it can stand in for a
/// real engine wherever the protocol is expected.
struct GlossaryTranslationService: TranslationService {
    var identifier: String { "glossary" }

    func isAvailable() async -> Bool { true }

    func translate(_ texts: [String]) async throws -> [String: String] {
        var output: [String: String] = [:]
        for text in texts {
            if let hit = BuiltInGlossary.lookup(text) {
                output[text] = hit.capitalizedFirst
            }
        }
        return output
    }
}
