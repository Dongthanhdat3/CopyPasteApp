import Foundation

/// Pure filtering and counting rules for the Paste Bar's strip.
///
/// The strip is narrowed in three layers, in this order: the selected source
/// (history or a pinboard), the content-type filter, then the text query.
/// Keeping those rules here instead of inside `ClipboardStore` makes them
/// directly unit-testable without touching the on-disk store singleton.
enum ClipFilter {
    /// Applies the active type filter and search query, in that order.
    ///
    /// The query keeps its existing semantics: trimmed, lowercased, and matched
    /// as a substring of `ClipItem.searchableText`.
    static func applying(type: ClipCategory?, searchText: String, to items: [ClipItem]) -> [ClipItem] {
        let query = normalizedQuery(searchText)
        guard type != nil || !query.isEmpty else { return items }
        return items.filter { matches($0, type: type, query: query) }
    }

    static func normalizedQuery(_ searchText: String) -> String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func matches(_ item: ClipItem, type: ClipCategory? = nil, query: String) -> Bool {
        guard type == nil || item.category == type else { return false }
        if query.isEmpty { return true }
        let value = item.searchableText
        if value.contains(query) { return true }
        guard item.type == .link else { return false }
        func folded(_ text: String) -> String {
            text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
                .replacingOccurrences(of: "đ", with: "d")
        }
        return folded(value).contains(folded(query))
    }

    // A platform search should surface the links before text mentioning the service.
    static func prioritized(_ items: [ClipItem], query: String) -> [ClipItem] {
        guard ["youtube", "youtobe", "youtu.be", "you tube", "facebook"].contains(query) else { return items }
        let brand = query == "facebook" ? "Facebook" : "YouTube"
        var links = [ClipItem]()
        var others = [ClipItem]()
        for item in items {
            if item.type == .link, let info = item.text.flatMap(LinkIdentity.init),
               info.brand == brand || (brand == "YouTube" && info.brand == "YouTube Music") {
                links.append(item)
            } else { others.append(item) }
        }
        return links + others
    }

    /// Number of clips per content type in one collection. Drives the filter
    /// chips' disabled state: a type the collection has never held cannot be
    /// selected into a dead end.
    static func typeCounts(in items: [ClipItem]) -> [ClipCategory: Int] {
        var counts: [ClipCategory: Int] = [:]
        for item in items {
            if let category = item.category { counts[category, default: 0] += 1 }
        }
        return counts
    }

    /// Every type the collection currently holds, in `ClipCategory.allCases` order.
    static func availableTypes(in items: [ClipItem]) -> [ClipCategory] {
        let counts = typeCounts(in: items)
        return ClipCategory.allCases.filter { counts[$0, default: 0] > 0 }
    }

    /// The next stop for the keyboard shortcut (⌘⇧F): All, then each type the
    /// collection actually contains, then All again - empty types are skipped
    /// rather than landing on a filter with nothing to show.
    static func nextTypeFilter(after current: ClipCategory?, available: [ClipCategory]) -> ClipCategory? {
        guard !available.isEmpty else { return nil }
        let order: [ClipCategory?] = [nil] + available.map(Optional.some)
        guard let index = order.firstIndex(of: current) else { return available[0] }
        return order[(index + 1) % order.count]
    }
}
