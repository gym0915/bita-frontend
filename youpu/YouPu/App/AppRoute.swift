import Foundation
import Observation

enum AppSection: String, CaseIterable, Hashable, Identifiable {
    case home
    case cookingList
    case calendar
    case mealArchive

    var id: Self { self }

    init?(launchArgument: String) {
        switch launchArgument {
        case "home": self = .home
        case "cooking-list": self = .cookingList
        case "calendar": self = .calendar
        case "meal-archive": self = .mealArchive
        default: return nil
        }
    }

    var titleKey: String {
        "section." + rawValue + ".title"
    }

    var tabTitleKey: String {
        "section." + rawValue + ".tabTitle"
    }

    var icon: QiShiIcon {
        switch self {
        case .home: .home
        case .cookingList: .addToCookingList
        case .calendar: .calendarDots
        case .mealArchive: .calorieLog
        }
    }

    var contextualSheet: AppSheet {
        switch self {
        case .home, .cookingList: .recipeEntry
        case .calendar, .mealArchive: .mealCapture
        }
    }
}

enum AppRoute: Hashable {
    case detail(id: UUID)
    case mealDetail(id: UUID)
    case settings
}

enum AppSheet: String, Identifiable {
    case recipeEntry
    case mealCapture

    var id: Self { self }
}

@MainActor
@Observable
final class AppRouter {
    var selectedSection: AppSection
    var presentedSheet: AppSheet?
    private var paths: [AppSection: [AppRoute]]

    init(initialSection: AppSection = .calendar) {
        selectedSection = initialSection
        paths = Dictionary(uniqueKeysWithValues: AppSection.allCases.map { ($0, []) })
    }

    func path(for section: AppSection) -> [AppRoute] {
        paths[section, default: []]
    }

    func setPath(_ path: [AppRoute], for section: AppSection) {
        paths[section] = path
    }

    func navigate(to route: AppRoute, in section: AppSection? = nil) {
        paths[section ?? selectedSection, default: []].append(route)
    }

    func pop(in section: AppSection? = nil) {
        let target = section ?? selectedSection
        guard !paths[target, default: []].isEmpty else { return }
        paths[target]?.removeLast()
    }

    func presentContextualAction() {
        presentedSheet = selectedSection.contextualSheet
    }
}
