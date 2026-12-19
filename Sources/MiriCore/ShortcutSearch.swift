import Foundation
import os

/// Searches shortcut actions across every language bundled in the app, with fuzzy matching for multi-word queries,
/// acronyms, subsequences, and typos.
public struct ShortcutSearch: Sendable {
    private final class IndexCache: Sendable {
        private let bundle: Bundle
        private let state = OSAllocatedUnfairLock<[ShortcutAction: [FuzzyTextSearch.IndexedText]]?>(initialState: nil)

        init(bundle: Bundle) {
            self.bundle = bundle
        }

        func titlesByAction() -> [ShortcutAction: [FuzzyTextSearch.IndexedText]] {
            if let cached = state.withLock({ $0 }) {
                return cached
            }
            let built = ShortcutSearch.buildIndex(bundle: bundle)
            return state.withLock { cached in
                if let cached { return cached }
                cached = built
                return built
            }
        }
    }

    public static let shared = ShortcutSearch(bundle: .main)

    private let cache: IndexCache

    init(bundle: Bundle = .main) {
        self.cache = IndexCache(bundle: bundle)
    }

    private static func buildIndex(bundle: Bundle) -> [ShortcutAction: [FuzzyTextSearch.IndexedText]] {
        let localizations: [(Locale, Bundle)] = Self.languages(in: bundle).map { language in
            let lproj = bundle.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? bundle
            return (Locale(identifier: language), lproj)
        }
        var indexed: [ShortcutAction: [FuzzyTextSearch.IndexedText]] = [:]
        for action in ShortcutAction.editable {
            let primary = action.title
            var candidates: [String] = [primary]
            if let resource = action.titleResource {
                for (locale, lproj) in localizations {
                    candidates.append(
                        String(localized: resource.defaultValue, table: resource.table, bundle: lproj, locale: locale))
                }
            }
            indexed[action] = FuzzyTextSearch.deduplicate(candidates, primary: primary)
        }
        return indexed
    }

    /// Returns the actions matching `query`, ranked best match first with ties in `actions` order.
    public func filter(
        _ actions: [ShortcutAction], query: String, shortcuts: Shortcuts
    ) -> [ShortcutAction] {
        let titlesByAction = cache.titlesByAction()
        return FuzzyTextSearch.rank(actions, query: query) { prepared, action in
            let titles = titlesByAction[action] ?? [FuzzyTextSearch.IndexedText(action.title, isPrimary: true)]
            var best = titles.compactMap { FuzzyTextSearch.scoreTitle(prepared, against: $0) }.max()
            for chord in shortcuts.chords(for: action) {
                if let chordScore = FuzzyTextSearch.scoreChord(prepared, label: shortcuts.layout.label(for: chord)) {
                    best = max(best ?? Int.min, chordScore)
                }
            }
            return best
        }
    }

    /// Returns the unlisted engine bindings matching `query`, ranked best match first with ties in file order.
    public func filterOthers(query: String, shortcuts: Shortcuts) -> [Shortcuts.OtherBinding] {
        FuzzyTextSearch.rank(shortcuts.others, query: query) { prepared, other in
            var best = FuzzyTextSearch.scoreTitle(
                prepared, against: FuzzyTextSearch.IndexedText(other.key, isPrimary: true))
            for chord in other.chords {
                if let chordScore = FuzzyTextSearch.scoreChord(prepared, label: shortcuts.layout.label(for: chord)) {
                    best = max(best ?? Int.min, chordScore)
                }
            }
            return best
        }
    }

    private static func languages(in bundle: Bundle) -> [String] {
        // Not interface text
        var result = Set(bundle.localizations.filter { $0 != "Base" })
        // English is always included so English queries match even when the app runs in another language
        // or when a test bundle omits en.lproj.
        result.insert("en")
        return result.sorted()
    }
}
