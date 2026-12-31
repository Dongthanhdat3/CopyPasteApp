import AppKit
import Observation

extension Notification.Name {
    static let pestyStoreDidSave = Notification.Name("CPStoreDidSave")
}

enum BarSource: Equatable {
    case history
    case pinboard(UUID)
}

/// Whether keyboard focus currently belongs to the native search field or
/// to the clip strip. Lets the key monitor and the search field agree on
/// who owns a given keystroke without probing AppKit's first-responder
/// chain from every call site.
enum BarInputMode: Equatable {
    case cards
    case search
}

@Observable
@MainActor
final class ClipboardStore {
    static let shared = ClipboardStore()

    private(set) var history: [ClipItem] = [] {
        didSet { arrangedCache = nil; if source == .history { invalidateSourceItems() } }
    }
    private(set) var pinboards: [Pinboard] = [] {
        didSet { if case .pinboard = source { invalidateSourceItems() } }
    }

    // Keep chronological storage and retention separate from local display order.
    private var manualOrder: [UUID]? {
        didSet { arrangedCache = nil; if source == .history { invalidateSourceItems() } }
    }
    @ObservationIgnored private var arrangedCache: [ClipItem]?
    private var arrangedHistory: [ClipItem] {
        let rows = history
        guard let order = manualOrder, !order.isEmpty else { return rows }
        if let arrangedCache { return arrangedCache }
        var lookup: [UUID:ClipItem] = [:]
        for row in rows { lookup[row.id] = row }
        guard lookup.count == rows.count else { return rows }
        let known = order.compactMap { lookup.removeValue(forKey:$0) }
        let result = rows.filter { lookup[$0.id] != nil } + known
        arrangedCache = result
        return result
    }
    private func resetRank(_ id:UUID) {
        guard manualOrder?.contains(id) == true else { return }
        manualOrder?.removeAll { $0 == id }
    }

    /// Move only the displayed rows. Hidden rows keep their slots and the
    /// selected block preserves its visual order, including noncontiguous picks.
    @discardableResult
    func reorder(_ moving: Set<UUID>, from collection: BarSource, at target: UUID,
                 after: Bool, primary: UUID) -> Bool {
        guard collection == source, pendingRows == nil, moving.contains(primary),
              !moving.contains(target) else { return false }
        let rows = visibleItems
        let keys = Set(rows.map(\.id))
        guard keys.count == rows.count, moving.isSubset(of:keys), keys.contains(target) else { return false }
        var result = rows.filter { !moving.contains($0.id) }
        guard let slot = result.firstIndex(where: { $0.id == target }) else { return false }
        result.insert(contentsOf:rows.filter { moving.contains($0.id) }, at:slot + (after ? 1 : 0))
        guard !result.elementsEqual(rows, by: { $0.id == $1.id }) else { return false }
        var all = unfiltered
        var next = result.makeIterator()
        for index in all.indices where keys.contains(all[index].id) {
            guard let row = next.next() else { return false }
            all[index] = row
        }
        guard next.next() == nil else { return false }
        switch collection {
        case .history:
            manualOrder = all.map(\.id)
        case .pinboard(let id):
            guard let index = pinboards.firstIndex(where: { $0.id == id }) else { return false }
            pinboards[index].items = all
        }
        select(primary)
        if moving.count > 1 { multiSelectedIDs = moving }
        scheduleSave()
        return true
    }

    private var undoStack = ClipUndoStack()
    /// True while a deletion can still be undone; drives the bar's Undo button.
    private(set) var hasUndoableDeletion = false
    private var undoExpirationWorkItem: DispatchWorkItem?

    var source: BarSource = .history {
        didSet {
            guard source != oldValue else { return }
            invalidateSourceItems()
            clearMultiSelection()
        }
    }
    var barInputMode: BarInputMode = .cards
    var searchText: String = "" {
        didSet {
            guard searchText != oldValue else { return }
            cancelSearch()
            visibleIndex = nil
            clearMultiSelection()
        }
    }
    /// The content-type narrowing applied on top of the current source, or nil
    /// for every type. Like the search query it lives for one presentation of
    /// the bar: opening the strip always starts unfiltered.
    var pickingApps = false
    var pinnedApps = UserDefaults.standard.stringArray(forKey:"cp.pinned") ?? [] {
        didSet { UserDefaults.standard.set(pinnedApps,forKey:"cp.pinned") }
    }
    var sessionApps = [String]()
    var activeApps = Set<String>() {
        didSet {
            guard oldValue != activeApps else {return}
            invalidateSourceItems()
            clearMultiSelection()
            selectFirst()
        }
    }
    private var unavailablePins = Set<String>()
    var filterApps: [String] { pinnedApps.filter { !unavailablePins.contains($0) } + sessionApps.filter { !pinnedApps.contains($0) } }
    func refreshFilterApps(_ available: Set<String>) {
        unavailablePins = Set(pinnedApps).subtracting(available)
        sessionApps.removeAll { !available.contains($0) }
        if !activeApps.isSubset(of: available) { activeApps.formIntersection(available) }
    }
    func toggleApp(_ id:String) {
        if activeApps.contains(id) { activeApps.remove(id) } else { activeApps.insert(id) }
    }
    func togglePin(_ id:String) {
        if pinnedApps.contains(id) {
            if !sessionApps.contains(id) { sessionApps.append(id) }
            pinnedApps.removeAll{$0 == id}
        } else { pinnedApps.append(id) }
    }
    func removeApp(_ id:String) {
        pinnedApps.removeAll{$0 == id}
        sessionApps.removeAll{$0 == id}
        activeApps.remove(id)
    }
    func applyApps(_ ids:[String]) {
        sessionApps += ids.filter{ !filterApps.contains($0) }
        activeApps.formUnion(ids)
        pickingApps = false
    }
    var typeFilter: ClipCategory? {
        didSet {
            guard typeFilter != oldValue else { return }
            cancelSearch()
            filteredItems = nil
            visibleIndex = nil
            clearMultiSelection()
            selectFirst()
        }
    }
    var selectedID: UUID? {
        willSet { selectionIsPointerDriven = false }
    }
    /// Mouse selection must leave the card under the pointer for a second
    /// click. Keyboard and programmatic selection still reposition the strip.
    private(set) var selectionIsPointerDriven = false
    private(set) var multiSelectedIDs: Set<UUID> = []
    private var selectionAnchorID: UUID?
    // Hover tracks the pointer only until the user commits a card or a range.
    private(set) var selectionLocked = false
    func previewCard(_ id: UUID) {
        guard !selectionLocked, multiSelectedIDs.isEmpty, barInputMode == .cards,
              selectedID != id else { return }
        selectedID = id
        selectionAnchorID = id
        selectionIsPointerDriven = true
    }

    /// Bumped every time the bar is about to present. The hosting view is
    /// built once and cached, so the strip keeps its scroll offset across
    /// hide/show; selection alone cannot reset it because the newest clip is
    /// usually already selected and `onChange` never fires for equal values.
    private(set) var barPresentationToken = 0

    var historyLimit: Int {
        get { Settings.shared.historyLimit }
        set { Settings.shared.historyLimit = newValue; applyRetentionPolicy() }
    }

    private(set) var recoveredStore = false
    private var storeURL: URL
    private var imagesDir: URL
    private let mediaDirectory: URL
    private var baseDir: URL
    @ObservationIgnored private let saveQueue = DispatchQueue(label: "app.cp.store-save", qos: .utility)
    private var saveWorkItem: DispatchWorkItem?
    private var needsSave = false
    private var writeInFlight = false
    private var writeToken = 0
    private var usesFileSync: Bool

    private var fileWatch: DispatchSourceFileSystemObject?
    private var ignoreWatchUntil: Date = .distantPast

    static var localBase: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CP", isDirectory: true)
    }

    static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    static var iCloudBase: URL? {
        guard !isSandboxed else { return nil }
        let p = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard FileManager.default.fileExists(atPath: p.path) else { return nil }
        return p.appendingPathComponent("CP", isDirectory: true)
    }

    var iCloudAvailable: Bool { ClipboardStore.iCloudBase != nil }

    /// The on-disk store root (history JSON plus saved images), exposed so
    /// Settings can report how much space history actually uses.
    var dataDirectory: URL { baseDir }

    init(baseDirectory: URL? = nil) {
        let base = baseDirectory
            ?? (Settings.shared.iCloudSync ? ClipboardStore.iCloudBase : nil)
            ?? ClipboardStore.localBase
        mediaDirectory = baseDirectory?.appendingPathComponent("FinderMedia") ?? FinderMedia.root
        baseDir = base
        imagesDir = base.appendingPathComponent("images", isDirectory: true)
        storeURL = base.appendingPathComponent("store.json")
        usesFileSync = baseDirectory == nil && Settings.shared.iCloudSync
        prepareDirectories()
        load()
        if usesFileSync && !recoveredStore { startWatching() }
    }

    private func prepareDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: imagesDir, withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: baseDir.path)
    }

    @ObservationIgnored private var appFilteredItems: [ClipItem]?
    @ObservationIgnored private var cachedTypeCounts: [ClipCategory: Int]?
    @ObservationIgnored private var filteredItems: (query: String, items: [ClipItem])?
    @ObservationIgnored private var visibleIndex: (positions: [UUID: Int], hasDuplicates: Bool)?

    @ObservationIgnored private var searchWork: Task<Void, Never>?
    @ObservationIgnored private var searchGeneration = 0
    private(set) var pendingRows: [ClipItem]?
    var stripItems: [ClipItem] { pendingRows ?? visibleItems }

    private func cancelSearch() {
        guard searchWork != nil else { return }
        searchGeneration &+= 1
        searchWork?.cancel()
        searchWork = nil
        pendingRows = nil
    }

    // The native field remains responsive while long clips are matched. Only
    // display the old row during the scan. It is inert and never a paste source.
    func searchInteractively(_ text: String) {
        guard text != searchText else { return }
        let previousRows = stripItems
        searchText = text
        let query = ClipFilter.normalizedQuery(text)
        guard !query.isEmpty else { selectFirst(); return }
        let type = typeFilter
        let candidates: [ClipItem]
        if let previous = filteredItems, query.contains(previous.query) || previous.query.isEmpty {
            candidates = previous.items
        } else {
            candidates = sourceItems
        }
        guard candidates.count >= 200 || candidates.contains(where: { ($0.text?.utf8.count ?? 0) > 65536 })
        else { selectFirst(); return }
        pendingRows = previousRows
        selectedID = nil
        selectionAnchorID = nil
        let ticket = searchGeneration
        searchWork = Task.detached(priority: .userInitiated) { [weak self] in
            let matches: [ClipItem]
            if candidates.count >= 600 {
                let split = candidates.count / 2
                async let prefix = Self.searchRows(candidates[..<split], type: type, query: query)
                let suffix = Self.searchRows(candidates[split...], type: type, query: query)
                matches = await prefix + suffix
            } else {
                matches = Self.searchRows(candidates[...], type: type, query: query)
            }
            guard !Task.isCancelled else { return }
            await self?.finishSearch(ticket, query: query, items: ClipFilter.prioritized(matches, query: query))
        }
    }

    private static nonisolated func searchRows(_ candidates: ArraySlice<ClipItem>,
                                                type: ClipCategory?, query: String) -> [ClipItem] {
        var matches = [ClipItem]()
        for item in candidates {
            if Task.isCancelled { return [] }
            if ClipFilter.matches(item, type: type, query: query) { matches.append(item) }
        }
        return matches
    }

    private func finishSearch(_ ticket: Int, query: String, items: [ClipItem]) {
        guard ticket == searchGeneration, pendingRows != nil else { return }
        searchWork = nil
        filteredItems = (query, items)
        visibleIndex = nil
        pendingRows = nil
        selectFirst()
    }

    // Immediate keyboard commands target the current query, even if issued
    // in the same event-loop turn as the edit.
    func resolvePendingSearch() {
        guard pendingRows != nil else { return }
        cancelSearch()
        selectFirst()
    }

    private func invalidateSourceItems() {
        cancelSearch()
        appFilteredItems = nil
        cachedTypeCounts = nil
        filteredItems = nil
        visibleIndex = nil
    }

    /// The clips in the current collection after applying the app filter.
    var sourceItems: [ClipItem] {
        let all = unfiltered
        let apps = activeApps
        guard !apps.isEmpty else { return all }
        if let appFilteredItems { return appFilteredItems }
        let filtered = all.filter { apps.contains($0.sourceBundleID ?? "") }
        appFilteredItems = filtered
        return filtered
    }
    var unfiltered: [ClipItem] {
        switch source {
        case .history:
            return arrangedHistory
        case .pinboard(let id):
            return pinboards.first(where: { $0.id == id })?.items ?? []
        }
    }

    /// How many clips of each content type the current collection holds. The
    /// filter chips use this to stay off types that have nothing to show.
    var typeCounts: [ClipCategory: Int] {
        let items = sourceItems
        if let cachedTypeCounts { return cachedTypeCounts }
        let counts = ClipFilter.typeCounts(in: items)
        cachedTypeCounts = counts
        return counts
    }

    /// Types present in the current collection, in canonical order.
    var availableTypes: [ClipCategory] {
        let counts = typeCounts
        return ClipCategory.allCases.filter { counts[$0, default: 0] > 0 }
    }

    var visibleItems: [ClipItem] {
        // Read the observed inputs even on a cache hit so SwiftUI still
        // tracks the dependencies of this computed property.
        let items = sourceItems
        let type = typeFilter
        let query = ClipFilter.normalizedQuery(searchText)
        guard type != nil || !query.isEmpty else {
            filteredItems = nil
            return items
        }
        if let filteredItems, filteredItems.query == query { return filteredItems.items }

        let filtered: [ClipItem]
        if let previous = filteredItems, query.contains(previous.query) || previous.query.isEmpty {
            // A more specific substring can only remove previous matches.
            // The collection, app selection and type invalidate this cache.
            filtered = previous.items.filter { ClipFilter.matches($0, query: query) }
        } else {
            filtered = items.filter { ClipFilter.matches($0, type: type, query: query) }
        }
        let ranked = ClipFilter.prioritized(filtered, query: query)
        filteredItems = (query, ranked)
        return ranked
    }

    private func indexedPositions(in items: [ClipItem]) -> (positions: [UUID: Int], hasDuplicates: Bool) {
        if let visibleIndex { return visibleIndex }
        var positions = [UUID: Int](minimumCapacity: items.count)
        for (index, item) in items.enumerated() where positions[item.id] == nil {
            positions[item.id] = index
        }
        let result = (positions, positions.count != items.count)
        visibleIndex = result
        return result
    }

    func visiblePosition(of id: UUID) -> Int? {
        indexedPositions(in: visibleItems).positions[id]
    }

    var selectedItem: ClipItem? {
        guard let id = selectedID else { return nil }
        let items = visibleItems
        return indexedPositions(in: items).positions[id].map { items[$0] }
    }

    /// Whether a captured clip should take the selection.
    ///
    /// The newest clip takes it only while the strip shows unfiltered history:
    /// under an active filter or query the new clip may not be visible, and
    /// selecting an invisible card would strand Return and the arrow keys on a
    /// clip the user cannot see.
    ///
    /// The exception is a narrowed list that has no valid selection left. A
    /// capture that matches the narrowing has just repopulated the strip, and
    /// leaving nothing selected would make Return and Command-C silent no-ops
    /// on cards the user can see.
    private func selectsCaptured(_ item: ClipItem) -> Bool {
        guard source == .history, multiSelectedIDs.isEmpty, history.first?.id == item.id else { return false }
        let apps = activeApps
        let type = typeFilter
        let isUnfiltered = apps.isEmpty && searchText.isEmpty && type == nil
        if isUnfiltered && !selectionLocked { return true }
        let query = ClipFilter.normalizedQuery(searchText)
        func matches(_ clip: ClipItem) -> Bool {
            (apps.isEmpty || apps.contains(clip.sourceBundleID ?? "")) &&
                ClipFilter.matches(clip, type: type, query: query)
        }
        if let selectedID, history.contains(where: { $0.id == selectedID && matches($0) }) { return false }
        return matches(item)
    }

    func isCurrentLink(_ item: ClipItem) -> Bool {
        guard let clip = history.first else { return false }
        return clip.type == .link && clip.text == item.text && clip.createdAt == item.createdAt
            && clip.sourceBundleID == item.sourceBundleID
    }

    func applyBrowserTitle(_ title: String, to item: ClipItem) -> Bool {
        guard isCurrentLink(item) else { return false }
        if history[0].copiedPageTitle != title {
            history[0].copiedPageTitle = title
            scheduleSave()
        }
        return true
    }

    func saveDocumentArtwork(_ image: CGImage, for item: ClipItem, key: URL) async {
        let root = mediaDirectory
        let saved = await Task.detached(priority:.utility) {
            DocumentArtwork.write(image, for:key, in:root)
        }.value
        guard let saved else { return }
        guard !Task.isCancelled, let current = self.item(withID:item.id), current.type == .link,
              current.createdAt == item.createdAt, current.text == item.text,
              current.text.flatMap(LinkIdentity.init)?.previewKey == key else {
            saveQueue.async { FinderMedia.discard(saved, in:root) }
            return
        }
        if let i = history.firstIndex(where: { $0.id == item.id }) {
            history[i].mediaID = saved
        } else {
            for index in pinboards.indices {
                if let i = pinboards[index].items.firstIndex(where: { $0.id == item.id }) {
                    pinboards[index].items[i].mediaID = saved
                    break
                }
            }
        }
        if let old = current.mediaID { releaseMedia(old) }
        scheduleSave()
    }

    func updatePickedTitle(_ title: String, item: ClipItem) {
        func matches(_ clip: ClipItem) -> Bool {
            clip.id == item.id && clip.type == .link && clip.text == item.text && clip.copiedPageTitle != title
        }
        if let i = history.firstIndex(where: matches) {
            history[i].copiedPageTitle = title
            scheduleSave()
        }
        for b in pinboards.indices {
            if let i = pinboards[b].items.firstIndex(where: matches) {
                pinboards[b].items[i].copiedPageTitle = title
                scheduleSave()
            }
        }
    }

    func addCaptured(_ item: ClipItem) {
        addCaptured(item, matching: matchingHistoryIndex(for: item))
    }

    private func matchingHistoryIndex(for item: ClipItem) -> Int? {
        history.firstIndex { $0.sourceBundleID == item.sourceBundleID && $0.sameContent(as: item) }
    }

    private func addCaptured(_ item: ClipItem, matching index: Int?) {
        if let idx = index {
            var existing = history.remove(at: idx)
            if item.imageFileName != existing.imageFileName {
                if let url = imageURL(for: existing), !FileManager.default.fileExists(atPath: url.path) {
                    existing.imageFileName = item.imageFileName
                } else {
                    deleteImageFile(item)
                }
            }
            if let id = item.mediaID, id != existing.mediaID {
                if let old = existing.mediaID { releaseMedia(old) }
                existing.mediaID = id
                existing.mediaVersions = item.mediaVersions
            }
            existing.createdAt = item.createdAt
            if item.type == .table || item.type == .richText || item.type == .text {
                existing.htmlData = item.htmlData
                existing.rtfData = item.rtfData
            }
            existing.messageSource = item.messageSource
            if let title=item.copiedPageTitle {existing.copiedPageTitle=title}
            resetRank(existing.id)
            history.insert(existing, at: 0)
            if selectsCaptured(existing) {
                selectedID = existing.id
                selectionAnchorID = existing.id
            }
            scheduleSave()
            return
        }
        history.insert(item, at: 0)
        trimHistory()
        if selectsCaptured(item) {
            selectedID = item.id
            selectionAnchorID = item.id
        }
        scheduleSave()
    }

    /// A Copy from the Paste Bar is an intentional use of an existing clip.
    /// Promote it explicitly because the clipboard monitor correctly ignores
    /// CP's own pasteboard writes, so a plain re-copy would otherwise leave
    /// the clip sitting wherever it already was in history.
    func promoteCopiedItem(_ item: ClipItem, at date: Date = .now) {
        if let index = matchingHistoryIndex(for: item) {
            var copied = item
            copied.createdAt = date
            addCaptured(copied, matching: index)
            return
        }
        // A Pinboard card with no history twin: history gets its own copy, as
        // it would from any other app's copy, never the pinboard's UUID.
        addCaptured(independentCopy(of: item, createdAt: date))
    }

    /// Promotes a multi-clip paste or copy as a block: the clips end up at the
    /// front of history in the order they were given.
    func promoteCopiedItems(_ items: [ClipItem], at date: Date = .now) {
        for (offset, item) in items.reversed().enumerated() {
            promoteCopiedItem(item, at: date.addingTimeInterval(Double(offset) * 0.001))
        }
    }

    func applyRetentionPolicy() {
        if trimHistory() { scheduleSave() }
    }

    func retentionRemovalCount(mode: HistoryRetentionMode, limit: Int, days: Int) -> Int {
        switch mode {
        case .itemCount:
            return max(0, history.count - max(20, limit))
        case .timeInterval:
            // days == 0 means "forever" - no age-based cutoff, just the safety cap.
            guard let cutoff = Self.retentionCutoff(daysAgo: days) else {
                return max(0, history.count - Self.maximumHistoryCount)
            }
            let byAge = history.reduce(into: 0) { count, item in
                if item.createdAt < cutoff { count += 1 }
            }
            return byAge + max(0, (history.count - byAge) - Self.maximumHistoryCount)
        }
    }

    static let maximumHistoryCount = 50_000

    private static func retentionCutoff(daysAgo days: Int) -> Date? {
        guard days > 0 else { return nil }
        return Date().addingTimeInterval(-TimeInterval(days) * 86_400)
    }

    private(set) var retentionPrunedRecordNames: Set<String> = []

    func isRetentionPruned(_ recordName: String) -> Bool {
        retentionPrunedRecordNames.contains(recordName)
    }

    @discardableResult
    private func trimHistory() -> Bool {
        var removed: [ClipItem] = []
        switch Settings.shared.historyRetentionMode {
        case .itemCount:
            if history.count > historyLimit {
                removed = Array(history[historyLimit...])
                history.removeLast(history.count - historyLimit)
            }
        case .timeInterval:
            // days == 0 means "forever" - skip the age cutoff, keep the safety cap.
            if let cutoff = Self.retentionCutoff(daysAgo: Settings.shared.historyRetentionDays) {
                let old = history.filter { $0.createdAt < cutoff }
                if !old.isEmpty {
                    removed += old
                    history.removeAll { $0.createdAt < cutoff }
                }
            }
            if history.count > Self.maximumHistoryCount {
                removed += Array(history[Self.maximumHistoryCount...])
                history.removeLast(history.count - Self.maximumHistoryCount)
            }
        }
        guard !removed.isEmpty else { return false }
        for item in removed { deleteImageFile(item) }
        markRetentionPruned(removed)
        if let sel = selectedID, removed.contains(where: { $0.id == sel }) { selectFirst() }
        reconcileMultiSelection()
        return true
    }

    private func markRetentionPruned(_ items: [ClipItem]) {
        let names = items.map { $0.id.uuidString }
        retentionPrunedRecordNames.formUnion(names)
        #if MAS
        CloudSyncService.shared.retainRemoteRecords(named: names)
        #endif
    }

    /// Deletes a clip from the collection currently on screen only. A Pinboard
    /// is an independently saved collection: deleting a card from history must
    /// not erase saved copies, and deleting a pinboard copy must not touch
    /// history or other pinboards, even for legacy clips that share an id.
    /// Deleting exactly what was removed also closes an image-file leak: the
    /// old cross-container removal deleted entries under two file names but
    /// cleaned up only one of them.
    func delete(_ item: ClipItem, permanently: Bool = false) {
        delete(items: [item], permanently: permanently)
    }

    /// A deletion stays undoable for five minutes unless `permanently` is
    /// set for this one (Option was held) or the setting says so for all.
    func delete(items: [ClipItem], permanently: Bool = false) {
        let ids = Set(items.map(\.id))
        guard !ids.isEmpty else { return }
        // Captured before removal so repeated deletes walk down the list
        // instead of snapping back to the newest clip every time.
        let deletedIndex = visibleItems.firstIndex(where: { ids.contains($0.id) })
        let selectionDeleted = selectedID.map { ids.contains($0) } ?? false
        let placements: [ClipPlacement]
        switch source {
        case .history:
            placements = Self.placements(of: ids, in: history, container: .history)
            history.removeAll { ids.contains($0.id) }
        case .pinboard(let boardID):
            guard let boardIndex = pinboards.firstIndex(where: { $0.id == boardID }) else { return }
            placements = Self.placements(of: ids, in: pinboards[boardIndex].items, container: source)
            pinboards[boardIndex].items.removeAll { ids.contains($0.id) }
        }
        if permanently || Settings.shared.deletePermanently {
            for placement in placements { deleteImageFile(placement.item) }
        } else {
            undoStack.push(placements, at: Date())
            refreshUndoState()
        }
        multiSelectedIDs.subtract(ids)
        if multiSelectedIDs.count <= 1 { multiSelectedIDs = [] }
        if selectionDeleted {
            let remaining = visibleItems
            if let index = deletedIndex, !remaining.isEmpty {
                selectedID = remaining[min(index, remaining.count - 1)].id
            } else {
                selectFirst()
            }
            selectionAnchorID = selectedID
        }
        reconcileMultiSelection()
        scheduleSave()
    }

    @ObservationIgnored private(set) var captureGeneration: UInt64 = 0

    func clearHistory() {
        captureGeneration &+= 1
        ClipboardArtwork.clear()
        PagePreviews.clear()
        let old = history
        history.removeAll()
        manualOrder = nil
        selectedID = nil
        forgetDeletions()
        for item in old { deleteImageFile(item) }
        reconcileMultiSelection()
        scheduleSave()
    }

    private static func placements(of ids: Set<UUID>, in items: [ClipItem],
                                   container: BarSource) -> [ClipPlacement] {
        items.indices.compactMap { index in
            guard ids.contains(items[index].id) else { return nil }
            return ClipPlacement(container: container,
                                 index: index,
                                 item: items[index],
                                 predecessorID: index > 0 ? items[index - 1].id : nil,
                                 successorID: index + 1 < items.count ? items[index + 1].id : nil)
        }
    }

    /// Puts the newest deletion back where it was, every clip of a bulk
    /// delete at once, while its five-minute window is open.
    @discardableResult
    func undoLastDelete() -> Bool {
        refreshUndoState()
        guard let deletion = undoStack.pop(at: Date()) else { return false }
        var restored: [UUID] = []
        for placement in deletion.placements.sorted(by: { $0.index < $1.index }) {
            switch placement.container {
            case .history:
                if restore(placement, into: &history) { restored.append(placement.item.id) }
            case .pinboard(let boardID):
                guard let i = pinboards.firstIndex(where: { $0.id == boardID }) else {
                    deleteImageFile(placement.item)
                    continue
                }
                if restore(placement, into: &pinboards[i].items) { restored.append(placement.item.id) }
            }
        }
        refreshUndoState()
        if let id = restored.first(where: { id in visibleItems.contains(where: { $0.id == id }) }) {
            selectedID = id
            selectionAnchorID = id
        }
        reconcileMultiSelection()
        scheduleSave()
        return true
    }

    /// A clip that came back by other means in the meantime (copied again,
    /// or synced in) is left as it is rather than doubled.
    private func restore(_ placement: ClipPlacement, into items: inout [ClipItem]) -> Bool {
        let item = placement.item
        if items.contains(where: { $0.id == item.id || $0.sourceBundleID == item.sourceBundleID && $0.sameContent(as: item) }) {
            deleteImageFile(item)
            return false
        }
        items.insert(item, at: placement.restorationIndex(in: items))
        return true
    }

    /// Drops deletions whose window has closed, releasing the image files
    /// they kept, and arms a timer for the next one so the Undo button
    /// retires on time.
    private func refreshUndoState() {
        let now = Date()
        for deletion in undoStack.removeExpired(at: now) {
            for placement in deletion.placements { deleteImageFile(placement.item) }
        }
        hasUndoableDeletion = !undoStack.isEmpty
        undoExpirationWorkItem?.cancel()
        undoExpirationWorkItem = nil
        guard let expiration = undoStack.nextExpiration else { return }
        let work = DispatchWorkItem { [weak self] in self?.refreshUndoState() }
        undoExpirationWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, expiration.timeIntervalSince(now)),
                                      execute: work)
    }

    /// Clear History and removing a Pinboard are the moments deleted content
    /// is expected to be gone for good, so nothing stays restorable. Quitting
    /// forgets as well, since the stack does not outlive the process and the
    /// image files it kept would otherwise be orphaned.
    func forgetDeletions() {
        for deletion in undoStack.removeAll() {
            for placement in deletion.placements { deleteImageFile(placement.item) }
        }
        refreshUndoState()
    }

    @discardableResult
    func addPinboard(name: String, colorHex: String = "#5B8DEF") -> Pinboard {
        let b = Pinboard(name: name, colorHex: colorHex)
        pinboards.append(b)
        scheduleSave()
        return b
    }

    func renamePinboard(_ id: UUID, to name: String) {
        guard let i = pinboards.firstIndex(where: { $0.id == id }) else { return }
        pinboards[i].name = name
        scheduleSave()
    }

    func deletePinboard(_ id: UUID) {
        guard let i = pinboards.firstIndex(where: { $0.id == id }) else { return }
        if case .pinboard(let cur) = source, cur == id { source = .history }
        let removedItems = pinboards[i].items
        pinboards.remove(at: i)
        forgetDeletions()
        for item in removedItems { deleteImageFile(item) }
        reconcileMultiSelection()
        scheduleSave()
    }

    func saveToPinboard(_ item: ClipItem, boardID: UUID) {
        guard let i = pinboards.firstIndex(where: { $0.id == boardID }) else { return }
        if pinboards[i].items.contains(where: { $0.sourceBundleID == item.sourceBundleID && $0.sameContent(as: item) }) { return }
        pinboards[i].items.insert(independentCopy(of: item, createdAt: item.createdAt), at: 0)
        scheduleSave()
    }

    /// A copy with its own UUID and its own image file, so no two containers
    /// ever share an identity (one sync record per container) or a file.
    private func independentCopy(of item: ClipItem, createdAt: Date) -> ClipItem {
        var copy = ClipItem(
            type: item.type,
            text: item.text,
            rtfData: item.rtfData,
            htmlData: item.htmlData,
            imageFileName: item.imageFileName,
            imageHash: item.imageHash,
            fileURLs: item.fileURLs,
            colorHex: item.colorHex,
            sourceBundleID: item.sourceBundleID,
            sourceAppName: item.sourceAppName,
            customTitle: item.customTitle,
            createdAt: createdAt)
        copy.mediaID = item.mediaID
        copy.mediaVersions = item.mediaVersions
        copy.copiedPageTitle=item.copiedPageTitle
        copy.messageSource = item.messageSource
        if let dup = duplicateImageFile(item) { copy.imageFileName = dup }
        return copy
    }

    func item(withID id: UUID) -> ClipItem? {
        if let item = history.first(where: { $0.id == id }) { return item }
        return pinboards.lazy.flatMap(\.items).first(where: { $0.id == id })
    }

    @discardableResult
    func updateTextContent(_ text: String, richTextData: Data? = nil, for item: ClipItem) -> Bool {
        guard [.text, .richText, .table, .link].contains(item.type),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let type: ClipType = item.type == .table && TableClip.looksTabular(text, from: item.sourceBundleID) ? .table : richTextData != nil ? .richText : (isWebLink(text) ? .link : .text)
        return updateContent(of: item) { existing in
            var updated = existing
            updated.type = type
            if updated.text != text || type != .link {
                if existing.type == .link, let id = existing.mediaID {
                    releaseMedia(id)
                    updated.mediaID = nil
                }
                updated.copiedPageTitle = nil
                updated.previewKeywords = nil
            }
            updated.text = text
            updated.rtfData = richTextData
            updated.htmlData = nil
            updated.colorHex = nil
            return updated
        }
    }

    @discardableResult
    func updateColorContent(_ hex: String, for item: ClipItem) -> Bool {
        guard item.type == .color, let color = NSColor(hex: hex) else { return false }
        let normalized = color.hexString
        return updateContent(of: item) { existing in
            var updated = existing
            updated.type = .color
            updated.text = nil
            updated.rtfData = nil
            updated.htmlData = nil
            updated.colorHex = normalized
            return updated
        }
    }

    private func updateContent(of item: ClipItem, transform: (ClipItem) -> ClipItem) -> Bool {
        var changed = false
        let now = Date()

        if let i = history.firstIndex(where: { $0.id == item.id }) {
            var updated = transform(history[i])
            if updated != history[i] {
                updated.createdAt = now
                history.remove(at: i)
                removeContentDuplicates(of: updated, in: &history)
                resetRank(updated.id)
                history.insert(updated, at: 0)
                changed = true
            }
        }

        for b in pinboards.indices {
            guard let i = pinboards[b].items.firstIndex(where: { $0.id == item.id }) else { continue }
            var updated = transform(pinboards[b].items[i])
            if updated != pinboards[b].items[i] {
                updated.createdAt = now
                pinboards[b].items[i] = updated
                removeContentDuplicates(of: updated, in: &pinboards[b].items)
                changed = true
            }
        }

        guard changed else { return false }
        retentionPrunedRecordNames.remove(item.id.uuidString)
        if selectedItem == nil { selectFirst() }
        reconcileMultiSelection()
        scheduleSave()
        return true
    }

    private func removeContentDuplicates(of item: ClipItem, in items: inout [ClipItem]) {
        let key = contentKey(item)
        let duplicates = items.filter { $0.id != item.id && contentKey($0) == key }
        guard !duplicates.isEmpty else { return }
        items.removeAll { $0.id != item.id && contentKey($0) == key }
        for duplicate in duplicates { deleteImageFile(duplicate) }
    }

    private func isWebLink(_ text: String) -> Bool {
        LinkIdentity.address(text) != nil
    }

    // Keep the short labels users saw even after the thumbnail leaves the memory cache.
    func indexPreview(_ page: PagePreview, for url: URL, id: UUID) {
        let labels = [page.title, page.credit].compactMap { $0.flatMap(LinkIdentity.readable) }
        guard !labels.isEmpty else { return }
        let keywords = labels.joined(separator: " ")
        func needsUpdate(_ clip: ClipItem) -> Bool {
            clip.id == id && clip.type == .link && clip.previewKeywords != keywords
                && clip.text.flatMap(LinkIdentity.address) == url
        }
        var changed = false
        if let i = history.firstIndex(where: needsUpdate) {
            history[i].previewKeywords = keywords
            changed = true
        }
        for b in pinboards.indices {
            if let i = pinboards[b].items.firstIndex(where: needsUpdate) {
                pinboards[b].items[i].previewKeywords = keywords
                changed = true
            }
        }
        if changed { scheduleSave() }
    }

    func setTitle(_ title: String, for item: ClipItem) {
        if let i = history.firstIndex(where: { $0.id == item.id }) { history[i].customTitle = title }
        for b in pinboards.indices {
            if let i = pinboards[b].items.firstIndex(where: { $0.id == item.id }) {
                pinboards[b].items[i].customTitle = title
            }
        }
        scheduleSave()
    }

    /// Also resets the anchor: a range extended after the selection jumped to
    /// the first clip must start there, not wherever the anchor was left.
    func selectFirst() {
        selectionLocked = false
        selectedID = visibleItems.first?.id
        selectionAnchorID = selectedID
    }

    /// Advances the content-type filter from the keyboard (⌘⇧F): All, then
    /// each type the current collection actually holds, then All again.
    func cycleTypeFilter() {
        typeFilter = ClipFilter.nextTypeFilter(after: typeFilter, available: availableTypes)
    }

    var effectiveSelectionIDs: Set<UUID> {
        if !multiSelectedIDs.isEmpty { return multiSelectedIDs }
        return selectedID.map { [$0] } ?? []
    }

    /// The effective selection in the order the strip shows it, which is the
    /// order a multi-clip paste or copy delivers it in.
    var selectedItems: [ClipItem] {
        let selection = effectiveSelectionIDs
        guard !selection.isEmpty else { return [] }
        let items = visibleItems
        let (positions, hasDuplicates) = indexedPositions(in: items)
        if hasDuplicates { return items.filter { selection.contains($0.id) } }
        return selection.compactMap { positions[$0] }.sorted().map { items[$0] }
    }

    func isSelected(_ id: UUID) -> Bool {
        if multiSelectedIDs.isEmpty { return selectedID == id }
        return multiSelectedIDs.contains(id)
    }

    func select(_ id: UUID) {
        selectionLocked = true
        selectedID = id
        selectionAnchorID = id
        multiSelectedIDs = []
        selectionIsPointerDriven = true
    }

    func toggleSelection(_ id: UUID) {
        selectionLocked = true
        guard visiblePosition(of: id) != nil else { return }
        if multiSelectedIDs.isEmpty, let sel = selectedID, sel != id,
           visiblePosition(of: sel) != nil {
            multiSelectedIDs = [sel]
        }
        if multiSelectedIDs.contains(id) {
            multiSelectedIDs.remove(id)
            if selectedID == id { selectedID = multiSelectedIDs.first ?? visibleItems.first?.id }
            if selectionAnchorID == id { selectionAnchorID = selectedID }
            if multiSelectedIDs.count <= 1 { multiSelectedIDs = [] }
        } else {
            multiSelectedIDs.insert(id)
            selectedID = id
            if selectionAnchorID == nil { selectionAnchorID = id }
            if multiSelectedIDs.count == 1 { multiSelectedIDs = [] }
        }
        selectionIsPointerDriven = true
    }

    func extendSelection(to id: UUID) {
        selectionLocked = true
        let items = visibleItems
        let positions = indexedPositions(in: items).positions
        guard let targetIndex = positions[id] else { return }
        guard let anchor = selectionAnchorID ?? selectedID,
              let anchorIndex = positions[anchor] else {
            select(id)
            return
        }
        let range = items[min(anchorIndex, targetIndex)...max(anchorIndex, targetIndex)]
        multiSelectedIDs = Set(range.map(\.id))
        selectedID = id
        selectionAnchorID = anchor
        if multiSelectedIDs.count <= 1 { multiSelectedIDs = [] }
        selectionIsPointerDriven = true
    }

    /// Shift-arrow: moves the free end of the selection one clip over while
    /// the anchor stays put, so the range grows away from the anchor and
    /// shrinks back toward it the way a Finder list does.
    func extendSelection(by delta: Int) {
        let items = visibleItems
        guard !items.isEmpty else { return }
        guard let id = selectedID, let idx = indexedPositions(in: items).positions[id] else {
            selectFirst(); return
        }
        let next = max(0, min(items.count - 1, idx + delta))
        extendSelection(to: items[next].id)
        selectionIsPointerDriven = false
    }

    func clearMultiSelection() {
        multiSelectedIDs = []
        selectionAnchorID = selectedID
    }

    private func reconcileMultiSelection() {
        guard !multiSelectedIDs.isEmpty else { return }
        let items = visibleItems
        let positions = indexedPositions(in: items).positions
        multiSelectedIDs = multiSelectedIDs.filter { positions[$0] != nil }
        if multiSelectedIDs.count <= 1 { multiSelectedIDs = [] }
        if let anchor = selectionAnchorID, positions[anchor] == nil {
            selectionAnchorID = selectedID
        }
        if let sel = selectedID, positions[sel] == nil {
            selectedID = multiSelectedIDs.first ?? items.first?.id
        }
    }

    func prepareForBarPresentation() {
        pickingApps = false
        sessionApps = []
        activeApps = []
        applyRetentionPolicy()
        // Every presentation starts from the full, unfiltered history - the
        // same contract the search query follows in `AppController.showBar`.
        typeFilter = nil
        clearMultiSelection()
        barPresentationToken &+= 1
        selectFirst()
    }

    func moveSelection(by delta: Int) {
        resolvePendingSearch()
        clearMultiSelection()
        let items = visibleItems
        guard !items.isEmpty else { return }
        guard let id = selectedID, let idx = indexedPositions(in: items).positions[id] else {
            selectFirst(); return
        }
        let next = max(0, min(items.count - 1, idx + delta))
        selectionLocked = true
        selectedID = items[next].id
        selectionAnchorID = selectedID
    }

    func imageURL(for item: ClipItem) -> URL? {
        guard let name = item.imageFileName, !name.isEmpty, !name.hasPrefix("."),
              !name.contains("/"), !name.contains("\0") else { return nil }
        return imagesDir.appendingPathComponent(name)
    }

    func loadImage(for item: ClipItem) -> NSImage? {
        guard let url = imageURL(for: item) else { return nil }
        return NSImage(contentsOf: url)
    }

    var captureDirectory: URL { imagesDir }

    func storeImageData(_ data: Data) -> String? {
        Self.writeImage(data, to: imagesDir)
    }

    nonisolated static func writeImage(_ data: Data, to imagesDir: URL) -> String? {
        let name = "\(UUID().uuidString).png"
        let url = imagesDir.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return name
        } catch { return nil }
    }

    private func duplicateImageFile(_ item: ClipItem) -> String? {
        guard let src = imageURL(for: item), FileManager.default.fileExists(atPath: src.path) else { return nil }
        let name = "\(UUID().uuidString).png"
        let dst = imagesDir.appendingPathComponent(name)
        do {
            try FileManager.default.copyItem(at: src, to: dst)
            return name
        } catch {
            return nil
        }
    }

    // Defer physical cleanup until a durable snapshot no longer refers to the copy.
    @ObservationIgnored private var pendingMediaRemoval = Set<UUID>()
    private func releaseMedia(_ id: UUID) {
        if pendingMediaRemoval.insert(id).inserted { scheduleSave() }
    }

    private func collectMedia() {
        guard !pendingMediaRemoval.isEmpty else { return }
        // Large clears need one linear scan, not one pass per discarded file.
        let referenced = Set(history.compactMap(\.mediaID))
            .union(pinboards.flatMap { $0.items.compactMap(\.mediaID) })
            .union(undoStack.deletions.flatMap { $0.placements.compactMap { $0.item.mediaID } })
        let candidates = pendingMediaRemoval.subtracting(referenced)
        pendingMediaRemoval.removeAll()
        let root = mediaDirectory
        saveQueue.async { for id in candidates { FinderMedia.discard(id, in: root) } }
    }

    private func deleteImageFile(_ item: ClipItem) {
        if let id = item.mediaID { releaseMedia(id) }
        guard let name = item.imageFileName else { return }
        let stillUsed = history.contains { $0.imageFileName == name }
            || pinboards.contains { $0.items.contains { $0.imageFileName == name } }
            || undoStack.retainsImageFile(named: name)
        if stillUsed { return }
        if let url = imageURL(for: item) { try? FileManager.default.removeItem(at: url) }
    }

    private struct Snapshot: Codable, Sendable {
        var history: [ClipItem]
        var pinboards: [Pinboard]
        var manualOrder: [UUID]?
    }
    private func snapshot() -> Snapshot {
        var snap = Snapshot(history: history, pinboards: pinboards, manualOrder:nil)
        if let order = manualOrder {
            let present = Set(history.map(\.id))
            snap.manualOrder = order.filter { present.contains($0) }
        }
        return snap
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: storeURL.path) else { return }
        guard let data = try? Data(contentsOf: storeURL),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            // Never overwrite unreadable history on quit or on the next copy.
            // Leave it intact and keep the current session in a separate file.
            let recovery = baseDir.appendingPathComponent("store-recovery.json")
            if storeURL != recovery && !usesFileSync {
                storeURL = recovery
                load()
            } else {
                storeURL = baseDir.appendingPathComponent("store-recovery-" + UUID().uuidString + ".json")
            }
            recoveredStore = true
            return
        }
        func upgrade(_ clip: ClipItem) -> ClipItem {
            if clip.type == .table, let html = SelectionContent.html(clip.htmlData), html.cells && html.prose {
                var result = clip
                result.type = .richText
                result.text = html.text
                return result
            }
            guard clip.type == .text, clip.htmlData == nil, clip.rtfData == nil,
                  TableClip.spreadsheet(clip.sourceBundleID),
                  TableClip.looksTabular(clip.text ?? "", from: clip.sourceBundleID) else { return clip }
            var result = clip
            result.type = .table
            return result
        }
        history = snap.history.map(upgrade)
        manualOrder = snap.manualOrder
        pinboards = snap.pinboards.map { var b = $0; b.items = b.items.map(upgrade); return b }
        selectFirst()
    }

    private func scheduleSave() {
        needsSave = true
        // Bound time-to-disk during a long burst of copies.
        guard saveWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.performScheduledSave() }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func performScheduledSave() {
        saveWorkItem = nil
        guard needsSave, !writeInFlight else { return }
        // Keep file-watched iCloud writes serialized with its main-thread
        // merge events. The local store has no external file watcher.
        if usesFileSync {
            saveNow()
            return
        }
        needsSave = false
        writeInFlight = true
        writeToken &+= 1
        let token = writeToken
        let snap = snapshot()
        let url = storeURL
        saveQueue.async { [weak self] in
            let saved = Self.write(snap, to: url)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.writeToken == token else { return }
                self.writeInFlight = false
                // A debounce may have fired while the prior write was busy.
                if self.needsSave, self.saveWorkItem == nil { self.scheduleSave() }
                if saved {
                    self.postSaveNotification(collect: !self.needsSave)
                } else {
                    // Retry on the next change or a synchronous flush.
                    self.needsSave = true
                }
            }
        }
    }

    func saveNow() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        writeToken &+= 1
        writeInFlight = false
        let snap = snapshot()
        let url = storeURL
        ignoreWatchUntil = Date().addingTimeInterval(1.5)
        // Quit and location changes flush in order behind any active write.
        let saved = saveQueue.sync { Self.write(snap, to: url) }
        needsSave = !saved
        if saved { postSaveNotification() }
    }

    private nonisolated static func write(_ snap: Snapshot, to url: URL) -> Bool {
        do {
            let data = try JSONEncoder().encode(snap)
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }

    func flushForExit() {
        forgetDeletions()
        saveNow()
        // Drain only our own serial I/O queue after the final snapshot.
        saveQueue.sync {}
    }

    private func postSaveNotification(collect: Bool = true) {
        if collect { collectMedia() }
        NotificationCenter.default.post(name: .pestyStoreDidSave, object: nil)
    }

    // MARK: - Remote (CloudKit) apply

    /// Applies decoded CloudKit clips. Dedupe by contentKey keeps the newer
    /// createdAt; insertion stays newest-first. Callers update their own
    /// last-synced bookkeeping so these changes do not loop back into sync.
    func applyRemote(clips: [(ClipItem, container: String, imageSourceURL: URL?)]) {
        guard !clips.isEmpty else { return }
        for entry in clips {
            let item = entry.0
            // The per-app exclusion list is local to each Mac and is not synced, so a
            // clip from an ignored app copied on another device would otherwise arrive
            // here and land in history anyway. A privacy filter that leaks across
            // devices is not a privacy filter.
            guard !Settings.shared.isIgnoringSourceApp(item.sourceBundleID) else { continue }
            if let src = entry.imageSourceURL, let dst = imageURL(for: item) {
                let tmp = imagesDir.appendingPathComponent(UUID().uuidString + ".part")
                do {
                    try FileManager.default.copyItem(at: src, to: tmp)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
                    if rename(tmp.path, dst.path) != 0 { try? FileManager.default.removeItem(at: tmp) }
                } catch { try? FileManager.default.removeItem(at: tmp) }
            }
            if entry.container == "history" {
                applyRemoteToHistory(item)
            } else if let boardID = UUID(uuidString: entry.container) {
                applyRemoteToPinboard(item, boardID: boardID)
            }
        }
        trimHistory()
        if selectedID == nil { selectFirst() }
        reconcileMultiSelection()
        scheduleSave()
    }

    func applyRemoteDeletes(ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let set = Set(ids)
        let removedHistory = history.filter { set.contains($0.id) }
        history.removeAll { set.contains($0.id) }
        var removedPinned: [ClipItem] = []
        for i in pinboards.indices {
            removedPinned += pinboards[i].items.filter { set.contains($0.id) }
            pinboards[i].items.removeAll { set.contains($0.id) }
        }
        let removedBoards = pinboards.filter { set.contains($0.id) }
        pinboards.removeAll { set.contains($0.id) }
        if case .pinboard(let cur) = source, set.contains(cur) { source = .history }
        for item in removedHistory + removedPinned + removedBoards.flatMap(\.items) {
            deleteImageFile(item)
        }
        if let sel = selectedID, set.contains(sel) { selectFirst() }
        reconcileMultiSelection()
        scheduleSave()
    }

    /// Upserts pinboard name/color only; item membership syncs through clip records.
    func applyRemote(pinboards boards: [Pinboard]) {
        guard !boards.isEmpty else { return }
        for b in boards {
            if let i = pinboards.firstIndex(where: { $0.id == b.id }) {
                pinboards[i].name = b.name
                pinboards[i].colorHex = b.colorHex
            } else {
                pinboards.append(Pinboard(id: b.id, name: b.name, colorHex: b.colorHex, items: []))
            }
        }
        scheduleSave()
    }

    private func applyRemoteToHistory(_ item: ClipItem) {
        let replaced = history.filter { $0.id == item.id }
        history.removeAll { $0.id == item.id }
        let key = contentKey(item)
        if let dupIdx = history.firstIndex(where: { contentKey($0) == key }) {
            let dup = history[dupIdx]
            if dup.createdAt >= item.createdAt {
                deleteImageFile(item)
                for old in replaced { deleteImageFile(old) }
                return
            }
            history.remove(at: dupIdx)
            deleteImageFile(dup)
        }
        insertSortedByDate(item, into: &history)
        retentionPrunedRecordNames.remove(item.id.uuidString)
        // Same-id replace: drop the old image file unless something still uses it.
        for old in replaced { deleteImageFile(old) }
    }

    private func applyRemoteToPinboard(_ item: ClipItem, boardID: UUID) {
        // Placeholder board if the clip record arrives before its Pinboard record.
        if !pinboards.contains(where: { $0.id == boardID }) {
            pinboards.append(Pinboard(id: boardID, name: "Pinboard", items: []))
        }
        guard let i = pinboards.firstIndex(where: { $0.id == boardID }) else { return }
        // Legacy shared-id records: a pinboard clip also evicts the same id from history.
        var replaced = history.filter { $0.id == item.id }
        history.removeAll { $0.id == item.id }
        replaced += pinboards[i].items.filter { $0.id == item.id }
        pinboards[i].items.removeAll { $0.id == item.id }
        let key = contentKey(item)
        if let dupIdx = pinboards[i].items.firstIndex(where: { contentKey($0) == key }) {
            let dup = pinboards[i].items[dupIdx]
            if dup.createdAt >= item.createdAt {
                deleteImageFile(item)
                for old in replaced { deleteImageFile(old) }
                return
            }
            pinboards[i].items.remove(at: dupIdx)
            deleteImageFile(dup)
        }
        insertSortedByDate(item, into: &pinboards[i].items)
        retentionPrunedRecordNames.remove(item.id.uuidString)
        // Same-id replace: drop the old image file unless something still uses it.
        for old in replaced { deleteImageFile(old) }
    }

    private func insertSortedByDate(_ item: ClipItem, into items: inout [ClipItem]) {
        let idx = items.firstIndex(where: { $0.createdAt < item.createdAt }) ?? items.endIndex
        items.insert(item, at: idx)
    }

    func setICloudSync(_ enabled: Bool) {
        stopWatching()
        if needsSave || writeInFlight { saveNow() }
        usesFileSync = enabled
        let target = (enabled ? ClipboardStore.iCloudBase : ClipboardStore.localBase) ?? ClipboardStore.localBase
        let newImages = target.appendingPathComponent("images", isDirectory: true)
        let newStore = target.appendingPathComponent("store.json")
        let fm = FileManager.default
        try? fm.createDirectory(at: newImages, withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])

        if fm.fileExists(atPath: newStore.path),
           let data = try? Data(contentsOf: newStore),
           let snap = try? JSONDecoder().decode(Snapshot.self, from: data) {
            copyImages(from: imagesDir, to: newImages)
            baseDir = target; imagesDir = newImages; storeURL = newStore
            mergeExternal(snap)
        } else {
            copyImages(from: imagesDir, to: newImages)
            baseDir = target; imagesDir = newImages; storeURL = newStore
            saveNow()
        }
        prepareDirectories()
        if enabled { startWatching() }
    }

    private func copyImages(from src: URL, to dst: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil) else { return }
        for f in files where f.pathExtension == "png" {
            let target = dst.appendingPathComponent(f.lastPathComponent)
            if !fm.fileExists(atPath: target.path) { try? fm.copyItem(at: f, to: target) }
        }
    }

    private func contentKey(_ item: ClipItem) -> String {
        (item.sourceBundleID ?? "") + "|" + payloadKey(item)
    }
    private func payloadKey(_ item:ClipItem) -> String {
        switch item.type {
        case .image: return "img:" + (item.imageHash ?? item.imageFileName ?? item.id.uuidString)
        case .color: return "col:" + (item.colorHex ?? "")
        case .file:  return "file:" + item.fileURLs.joined(separator: "|")
        default:     return "txt:" + (item.text ?? "")
        }
    }

    private func mergeExternal(_ snap: Snapshot) {
        let before = history.count
        var combined = (history + snap.history).sorted { $0.createdAt > $1.createdAt }
        var seen = Set<String>()
        var merged: [ClipItem] = []
        for it in combined where seen.insert(contentKey(it)).inserted { merged.append(it) }
        history = merged
        trimHistory()

        var byID: [UUID: Pinboard] = Dictionary(uniqueKeysWithValues: pinboards.map { ($0.id, $0) })
        for b in snap.pinboards {
            if var existing = byID[b.id] {
                for it in b.items where !existing.items.contains(where: { $0.sameContent(as: it) }) {
                    existing.items.append(it)
                }
                byID[b.id] = existing
            } else {
                byID[b.id] = b
            }
        }
        pinboards = pinboards.map { byID[$0.id] ?? $0 }
            + byID.values.filter { b in !pinboards.contains(where: { $0.id == b.id }) }

        combined.removeAll()
        selectFirst()
        if history.count != before || !snap.history.isEmpty { saveNow() }
    }

    private func startWatching() {
        stopWatching()
        let fd = open(storeURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            if Date() < self.ignoreWatchUntil { return }
            if let data = try? Data(contentsOf: self.storeURL),
               let snap = try? JSONDecoder().decode(Snapshot.self, from: data) {
                self.mergeExternal(snap)
            }
            self.startWatching()
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        fileWatch = src
    }

    private func stopWatching() {
        fileWatch?.cancel()
        fileWatch = nil
    }
}
