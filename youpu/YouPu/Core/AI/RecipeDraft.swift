/**
 * [INPUT]: 依赖 Foundation 和食谱 v1 字段契约。
 * [OUTPUT]: 提供食谱草稿和同步内容校验。
 * [POS]: 入谱响应、三路合并和同步请求共用内容结构。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

/// V26 菜谱响应。
struct RecipeDraft: Codable, Equatable, Sendable {
    var id: String
    var name: String
    var cuisineTags: [String]
    var category: String
    var season: [String]
    var cookingMethods: [String]
    var difficulty: String
    var time: Time
    var servings: Servings
    var equipment: [Equipment]
    var ingredients: [Ingredient]
    var flavor: Flavor
    var emoji: String?
    var tools: [Tool]
    var preparation: [Preparation]
    var steps: [Step]
    var tips: [String]
    var review: [ReviewItem]?

    init(
        id: String = "",
        name: String,
        cuisineTags: [String] = [],
        category: String = "other",
        season: [String] = [],
        cookingMethods: [String] = [],
        difficulty: String = "",
        time: Time = .init(),
        servings: Servings = .init(),
        equipment: [Equipment] = [],
        ingredients: [Ingredient] = [],
        flavor: Flavor = .init(),
        emoji: String? = nil,
        tools: [Tool] = [],
        preparation: [Preparation] = [],
        steps: [Step] = [],
        tips: [String] = [],
        review: [ReviewItem]? = nil
    ) {
        self.id = id
        self.name = name
        self.cuisineTags = cuisineTags
        self.category = category
        self.season = season
        self.cookingMethods = cookingMethods
        self.difficulty = difficulty
        self.time = time
        self.servings = servings
        self.equipment = equipment
        self.ingredients = ingredients
        self.flavor = flavor
        self.emoji = emoji
        self.tools = tools
        self.preparation = preparation
        self.steps = steps
        self.tips = tips
        self.review = review
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case cuisineTags = "cuisine_tags"
        case category
        case season
        case cookingMethods = "cooking_methods"
        case difficulty
        case time
        case servings
        case equipment
        case ingredients
        case flavor
        case emoji
        case tools
        case preparation
        case steps
        case tips
        case review
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try values.decode(String.self, forKey: .name)
        cuisineTags = try values.decodeIfPresent([String].self, forKey: .cuisineTags) ?? []
        category = try values.decode(String.self, forKey: .category)
        season = try values.decodeIfPresent([String].self, forKey: .season) ?? []
        cookingMethods = try values.decodeIfPresent([String].self, forKey: .cookingMethods) ?? []
        difficulty = try values.decodeIfPresent(String.self, forKey: .difficulty) ?? ""
        time = try values.decode(Time.self, forKey: .time)
        servings = try values.decode(Servings.self, forKey: .servings)
        equipment = try values.decodeIfPresent([Equipment].self, forKey: .equipment) ?? []
        ingredients = try values.decode([Ingredient].self, forKey: .ingredients)
        flavor = try values.decodeIfPresent(Flavor.self, forKey: .flavor) ?? .init()
        emoji = try values.decodeIfPresent(String.self, forKey: .emoji)
        tools = try values.decodeIfPresent([Tool].self, forKey: .tools) ?? []
        preparation = try values.decodeIfPresent([Preparation].self, forKey: .preparation) ?? []
        steps = try values.decode([Step].self, forKey: .steps)
        tips = try values.decodeIfPresent([String].self, forKey: .tips) ?? []
        review = try values.decodeIfPresent([ReviewItem].self, forKey: .review)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(cuisineTags, forKey: .cuisineTags)
        try values.encode(category, forKey: .category)
        try values.encode(season, forKey: .season)
        try values.encode(cookingMethods, forKey: .cookingMethods)
        try values.encode(difficulty, forKey: .difficulty)
        try values.encode(time, forKey: .time)
        try values.encode(servings, forKey: .servings)
        try values.encode(equipment, forKey: .equipment)
        try values.encode(ingredients, forKey: .ingredients)
        try values.encode(flavor, forKey: .flavor)
        try values.encode(emoji, forKey: .emoji)
        try values.encode(tools, forKey: .tools)
        try values.encode(preparation, forKey: .preparation)
        try values.encode(steps, forKey: .steps)
        try values.encode(tips, forKey: .tips)
        try values.encodeIfPresent(review, forKey: .review)
    }
    struct Time: Codable, Equatable, Sendable {
        var stated: StatedTime?
        var prepActiveMinutes: Int?
        var prepWaitMinutes: Int?
        var stepsActiveMinutes: Int?
        var stepsWaitMinutes: Int?
        var basis: String

        init(
            stated: StatedTime? = nil,
            prepActiveMinutes: Int? = nil,
            prepWaitMinutes: Int? = nil,
            stepsActiveMinutes: Int? = nil,
            stepsWaitMinutes: Int? = nil,
            basis: String = ""
        ) {
            self.stated = stated
            self.prepActiveMinutes = prepActiveMinutes
            self.prepWaitMinutes = prepWaitMinutes
            self.stepsActiveMinutes = stepsActiveMinutes
            self.stepsWaitMinutes = stepsWaitMinutes
            self.basis = basis
        }

        private enum CodingKeys: String, CodingKey {
            case stated
            case prepActiveMinutes = "prep_active_minutes"
            case prepWaitMinutes = "prep_wait_minutes"
            case stepsActiveMinutes = "steps_active_minutes"
            case stepsWaitMinutes = "steps_wait_minutes"
            case basis
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            stated = try values.decodeIfPresent(StatedTime.self, forKey: .stated)
            prepActiveMinutes = try values.decodeIfPresent(Int.self, forKey: .prepActiveMinutes)
            prepWaitMinutes = try values.decodeIfPresent(Int.self, forKey: .prepWaitMinutes)
            stepsActiveMinutes = try values.decodeIfPresent(Int.self, forKey: .stepsActiveMinutes)
            stepsWaitMinutes = try values.decodeIfPresent(Int.self, forKey: .stepsWaitMinutes)
            basis = try values.decodeIfPresent(String.self, forKey: .basis) ?? ""
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(stated, forKey: .stated)
            try values.encode(prepActiveMinutes, forKey: .prepActiveMinutes)
            try values.encode(prepWaitMinutes, forKey: .prepWaitMinutes)
            try values.encode(stepsActiveMinutes, forKey: .stepsActiveMinutes)
            try values.encode(stepsWaitMinutes, forKey: .stepsWaitMinutes)
            try values.encode(basis, forKey: .basis)
        }
    }

    struct StatedTime: Codable, Equatable, Sendable {
        var minutes: Double
        var text: String

        init(
            minutes: Double,
            text: String
        ) {
            self.minutes = minutes
            self.text = text
        }

        private enum CodingKeys: String, CodingKey {
            case minutes
            case text
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            minutes = try values.decode(Double.self, forKey: .minutes)
            text = try values.decode(String.self, forKey: .text)
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(minutes, forKey: .minutes)
            try values.encode(text, forKey: .text)
        }
    }

    struct Servings: Codable, Equatable, Sendable {
        var stated: String?
        var estimatedPeople: Double?

        init(
            stated: String? = nil,
            estimatedPeople: Double? = nil
        ) {
            self.stated = stated
            self.estimatedPeople = estimatedPeople
        }

        private enum CodingKeys: String, CodingKey {
            case stated
            case estimatedPeople = "estimated_people"
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            stated = try values.decodeIfPresent(String.self, forKey: .stated)
            estimatedPeople = try values.decodeIfPresent(Double.self, forKey: .estimatedPeople)
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(stated, forKey: .stated)
            try values.encode(estimatedPeople, forKey: .estimatedPeople)
        }
    }

    struct Ingredient: Codable, Equatable, Sendable {
        var name: String
        var category: String
        var emoji: String?
        var isEstimated: Bool
        var substitutes: [String]
        var uses: [Use]
        var role: String

        init(
            name: String,
            category: String = "其他",
            emoji: String? = nil,
            isEstimated: Bool = true,
            substitutes: [String] = [],
            uses: [Use] = [],
            role: String = "main"
        ) {
            self.name = name
            self.category = category
            self.emoji = emoji
            self.isEstimated = isEstimated
            self.substitutes = substitutes
            self.uses = uses
            self.role = role
        }

        private enum CodingKeys: String, CodingKey {
            case name
            case category
            case role
            case emoji
            case isEstimated = "is_estimated"
            case substitutes
            case uses
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            name = try values.decode(String.self, forKey: .name)
            category = try values.decodeIfPresent(String.self, forKey: .category) ?? "其他"
            role = try values.decode(String.self, forKey: .role)
            emoji = try values.decodeIfPresent(String.self, forKey: .emoji)
            isEstimated = try values.decode(Bool.self, forKey: .isEstimated)
            substitutes = try values.decodeIfPresent([String].self, forKey: .substitutes) ?? []
            uses = try values.decode([Use].self, forKey: .uses)
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(name, forKey: .name)
            try values.encode(category, forKey: .category)
            try values.encode(role, forKey: .role)
            try values.encode(emoji, forKey: .emoji)
            try values.encode(isEstimated, forKey: .isEstimated)
            try values.encode(substitutes, forKey: .substitutes)
            try values.encode(uses, forKey: .uses)
        }
    }

    struct Use: Codable, Equatable, Sendable {
        var at: String
        var quantityValue: Double
        var quantityModifier: String?
        var unit: String
        var anchor: String?

        init(
            at: String,
            quantityValue: Double,
            unit: String,
            anchor: String? = nil,
            quantityModifier: String? = nil
        ) {
            self.at = at
            self.quantityValue = quantityValue
            self.quantityModifier = quantityModifier
            self.unit = unit
            self.anchor = anchor
        }

        private enum CodingKeys: String, CodingKey {
            case at
            case quantityValue = "quantity_value"
            case quantityModifier = "quantity_modifier"
            case unit
            case anchor
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            at = try values.decode(String.self, forKey: .at)
            quantityValue = try values.decode(Double.self, forKey: .quantityValue)
            quantityModifier = try values.decode(String?.self, forKey: .quantityModifier)
            unit = try values.decode(String.self, forKey: .unit)
            anchor = try values.decodeIfPresent(String.self, forKey: .anchor)
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(at, forKey: .at)
            try values.encode(quantityValue, forKey: .quantityValue)
            try values.encode(quantityModifier, forKey: .quantityModifier)
            try values.encode(unit, forKey: .unit)
            try values.encode(anchor, forKey: .anchor)
        }
    }

    struct UtensilUse: Codable, Equatable, Sendable {
        var at: String
        var anchor: String?

        private enum CodingKeys: String, CodingKey { case at, anchor }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(at, forKey: .at)
            try values.encode(anchor, forKey: .anchor)
        }
    }

    struct ReviewItem: Codable, Equatable, Sendable {
        var step: String?
        var type: Kind
        var note: String

        enum Kind: String, Codable, Sendable {
            case omission = "补漏"
            case correction = "修正"
            case reminder = "提醒"
        }

        private enum CodingKeys: String, CodingKey { case step, type, note }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(step, forKey: .step)
            try values.encode(type, forKey: .type)
            try values.encode(note, forKey: .note)
        }
    }

    struct Equipment: Codable, Equatable, Sendable {
        var name: String
        var required: Bool
        var substitute: String?
        var uses: [UtensilUse]

        init(
            name: String,
            required: Bool = false,
            substitute: String? = nil,
            uses: [UtensilUse] = []
        ) {
            self.name = name
            self.required = required
            self.substitute = substitute
            self.uses = uses
        }

        private enum CodingKeys: String, CodingKey {
            case name
            case required
            case substitute
            case uses
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            name = try values.decode(String.self, forKey: .name)
            required = try values.decode(Bool.self, forKey: .required)
            substitute = try values.decodeIfPresent(String.self, forKey: .substitute)
            uses = try values.decode([UtensilUse].self, forKey: .uses)
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(name, forKey: .name)
            try values.encode(required, forKey: .required)
            try values.encode(substitute, forKey: .substitute)
            try values.encode(uses, forKey: .uses)
        }
    }

    struct Tool: Codable, Equatable, Sendable {
        var name: String
        var uses: [UtensilUse]

        init(
            name: String,
            uses: [UtensilUse] = []
        ) {
            self.name = name
            self.uses = uses
        }

        private enum CodingKeys: String, CodingKey {
            case name
            case uses
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            name = try values.decode(String.self, forKey: .name)
            uses = try values.decode([UtensilUse].self, forKey: .uses)
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(name, forKey: .name)
            try values.encode(uses, forKey: .uses)
        }
    }

    struct Preparation: Codable, Equatable, Sendable {
        var step: String
        var details: String
        var timers: [Timer]
        var highlights: [String]
        var tips: [String]

        init(
            step: String = "",
            details: String,
            timers: [Timer] = [],
            highlights: [String] = [],
            tips: [String] = []
        ) {
            self.step = step
            self.details = details
            self.timers = timers
            self.highlights = highlights
            self.tips = tips
        }

        private enum CodingKeys: String, CodingKey {
            case step
            case details
            case timers
            case highlights
            case tips
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            step = try values.decode(String.self, forKey: .step)
            details = try values.decode(String.self, forKey: .details)
            timers = try values.decodeIfPresent([Timer].self, forKey: .timers) ?? []
            highlights = try values.decode([String].self, forKey: .highlights)
            tips = try values.decodeIfPresent([String].self, forKey: .tips) ?? []
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(step, forKey: .step)
            try values.encode(details, forKey: .details)
            try values.encode(timers, forKey: .timers)
            try values.encode(highlights, forKey: .highlights)
            try values.encode(tips, forKey: .tips)
        }
    }

    struct Step: Codable, Equatable, Sendable {
        var order: Int
        var step: String
        var details: String
        var timers: [Timer]
        var highlights: [String]
        var tips: [String]

        init(
            order: Int = 1,
            step: String = "",
            details: String,
            timers: [Timer] = [],
            highlights: [String] = [],
            tips: [String] = []
        ) {
            self.order = order
            self.step = step
            self.details = details
            self.timers = timers
            self.highlights = highlights
            self.tips = tips
        }

        private enum CodingKeys: String, CodingKey {
            case order
            case step
            case details
            case timers
            case highlights
            case tips
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            order = try values.decode(Int.self, forKey: .order)
            step = try values.decode(String.self, forKey: .step)
            details = try values.decode(String.self, forKey: .details)
            timers = try values.decodeIfPresent([Timer].self, forKey: .timers) ?? []
            highlights = try values.decode([String].self, forKey: .highlights)
            tips = try values.decodeIfPresent([String].self, forKey: .tips) ?? []
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(order, forKey: .order)
            try values.encode(step, forKey: .step)
            try values.encode(details, forKey: .details)
            try values.encode(timers, forKey: .timers)
            try values.encode(highlights, forKey: .highlights)
            try values.encode(tips, forKey: .tips)
        }
    }

    struct Timer: Codable, Equatable, Sendable {
        var label: String
        var seconds: Int
        var text: String

        init(
            label: String,
            seconds: Int,
            text: String
        ) {
            self.label = label
            self.seconds = seconds
            self.text = text
        }

        private enum CodingKeys: String, CodingKey {
            case label
            case seconds
            case text
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            label = try values.decode(String.self, forKey: .label)
            seconds = try values.decode(Int.self, forKey: .seconds)
            text = try values.decode(String.self, forKey: .text)
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(label, forKey: .label)
            try values.encode(seconds, forKey: .seconds)
            try values.encode(text, forKey: .text)
        }
    }

    struct Flavor: Codable, Equatable, Sendable {
        var taste: String?
        var mouthfeel: String?

        init(taste: String? = nil, mouthfeel: String? = nil) {
            self.taste = taste
            self.mouthfeel = mouthfeel
        }

        private enum CodingKeys: String, CodingKey {
            case taste
            case mouthfeel
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            taste = try values.decodeIfPresent(String.self, forKey: .taste)
            mouthfeel = try values.decodeIfPresent(String.self, forKey: .mouthfeel)
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(taste, forKey: .taste)
            try values.encode(mouthfeel, forKey: .mouthfeel)
        }
    }

    /// 同步写入额外检查 v1 字段和步骤引用。
    func validated(forSync: Bool = false) throws -> RecipeDraft {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RecipeDraftValidationError.missingName
        }
        guard ingredients.contains(where: { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw RecipeDraftValidationError.missingIngredients
        }
        guard steps.contains(where: { !$0.details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw RecipeDraftValidationError.missingCookingSteps
        }
        if forSync { try validateSyncFields() }
        return self
    }

    private func validateSyncFields() throws {
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        func nonEmpty(_ text: String) -> Bool { !trimmed(text).isEmpty }
        func positive(_ value: Double) -> Bool { value.isFinite && value > 0 }

        let ingredientCategories: Set<String> = [
            "grains_tubers", "legumes_soy", "vegetables", "mushrooms_algae", "fruits", "nuts_seeds",
            "red_meat", "poultry", "seafood", "eggs", "dairy", "oils_fats", "sugars_sweeteners",
            "seasonings_spices", "tea_coffee_cocoa", "alcohol", "water", "other"
        ]
        let methods: Set<String> = [
            "deep_fry", "saute", "pan_fry", "flash_fry", "steam", "boil", "stew", "braise",
            "master_stock", "hot_pot_dip", "simmer_covered", "thick_stew", "blanch", "long_simmer",
            "griddle", "roast", "smoke", "cold_mix", "raw", "pickle_cure", "ferment", "chill_set",
            "blend_brew", "other"
        ]
        guard RecipeCategory.options.contains(category), ["简单", "中等", "较难"].contains(difficulty),
              cookingMethods.allSatisfy(methods.contains), emoji.map(nonEmpty) ?? true,
              servings.estimatedPeople.map(positive) ?? true,
              time.stated.map({ positive($0.minutes) && nonEmpty($0.text) }) ?? true,
              [time.prepActiveMinutes, time.prepWaitMinutes, time.stepsActiveMinutes, time.stepsWaitMinutes]
                .compactMap({ $0 }).allSatisfy({ $0 >= 0 }) else {
            throw RecipeDraftValidationError.invalidSyncContent
        }

        let names = (preparation.map(\.step) + steps.map(\.step)).map(trimmed)
        let stepNames = Set(names)
        guard names.allSatisfy(nonEmpty), names.count == stepNames.count,
              preparation.allSatisfy({ nonEmpty($0.details) }),
              steps.allSatisfy({ $0.order > 0 && nonEmpty($0.details) }),
              (preparation.flatMap(\.timers) + steps.flatMap(\.timers)).allSatisfy({
                  nonEmpty($0.label) && $0.seconds > 0 && nonEmpty($0.text)
              }) else {
            throw RecipeDraftValidationError.invalidSyncContent
        }

        let utensils = equipment.map { Tool(name: $0.name, uses: $0.uses) } + tools
        guard ingredients.allSatisfy({ ingredient in
            nonEmpty(ingredient.name) && ingredientCategories.contains(ingredient.category)
                && ["main", "supporting", "seasoning"].contains(ingredient.role)
                && (ingredient.emoji.map(nonEmpty) ?? true)
                && !ingredient.uses.isEmpty && ingredient.uses.allSatisfy {
                    stepNames.contains(trimmed($0.at)) && positive($0.quantityValue) && nonEmpty($0.unit)
                }
        }), utensils.allSatisfy({ utensil in
            nonEmpty(utensil.name) && utensil.uses.allSatisfy { stepNames.contains(trimmed($0.at)) }
        }), (review ?? []).allSatisfy({ item in
            (item.step.map { stepNames.contains(trimmed($0)) } ?? true)
                && nonEmpty(item.note) && trimmed(item.note).utf16.count <= 40
        }) else {
            throw RecipeDraftValidationError.invalidSyncContent
        }
    }
}

enum RecipeDraftValidationError: Error, Equatable {
    case missingName
    case missingIngredients
    case missingCookingSteps
    case invalidSyncContent
}
