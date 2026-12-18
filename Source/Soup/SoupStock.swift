import Foundation

private func stockCanonicalOrderingString(for value: Any) -> String {
    if let value = value as? String {
        return value
    }
    if let value = value as? NSNumber {
        return value.stringValue
    }
    if let value = value as? Date {
        return String(value.timeIntervalSinceReferenceDate)
    }
    if let value = value as? Data {
        return value.base64EncodedString()
    }
    return String(describing: value)
}

@objc(ILStockEntry)
@objcMembers
open class StockEntry: NSObject, MutableSoupEntry {
    private let storage: [String: Any]
    private var mutations: [String: Any] = [:]

    public required override init() {
        let identity = UUID().uuidString
        storage = [
            ILSoupEntryIdentityUUID: identity,
            ILSoupEntryCreationDate: Date(),
            ILSoupEntryClassName: NSStringFromClass(Self.self)
        ]
        storageHash = SoupDigest.alias(for: SoupDigest.allKeysAndValuesDigest(storage))
        super.init()
    }

    public required init(keys: [String: Any]) {
        storage = keys
        storageHash = SoupDigest.alias(for: SoupDigest.allKeysAndValuesDigest(keys))
        super.init()
    }

    public class func soupEntry(withKeys entryKeys: [String: Any]) -> Self {
        self.init(keys: entryKeys)
    }

    open var entryKeys: [String: Any] { storage }

    open var sortedEntryKeys: [String] { storage.keys.sorted() }

    open var keysHash: String {
        SoupDigest.allKeysDigest(storage).base64EncodedString()
    }

    open var dataHash: String {
        let dataKeys = storage
            .filter { key, _ in !key.hasPrefix("soup.entry.") }
            .sorted { $0.key < $1.key }
            .map { $0.value }
        return SoupDigest.allValuesDigest(dataKeys).base64EncodedString()
    }

    /// the storage doesn't change, mutations make a new entry, so the hash is computed once, indexing reads it often,
    /// in the initializer, entries are read across threads
    private let storageHash: SoupAlias

    open var entryHash: SoupAlias {
        storageHash
    }

    open func copy(with zone: NSZone? = nil) -> Any {
        Self.init(keys: storage)
    }

    open func mutableCopy(with zone: NSZone? = nil) -> Any {
        Self.init(keys: storage)
    }

    /// Reads a keyed value, preferring any pending mutation over the original storage.
    open func entryValue(forKey key: String) -> Any? {
        mutations[key] ?? storage[key]
    }

    /// Records a pending mutation for a keyed value; `entryKeys` is unaffected until `entryWithPropertyMutations()` is called.
    open func setEntryValue(_ value: Any?, forKey key: String) {
        mutations[key] = value ?? NSNull()
    }

    open func propertyMutations() -> [String: Any]? {
        mutations.isEmpty ? nil : mutations
    }

    open func entryWithPropertyMutations() -> Self {
        if let mutations = propertyMutations() {
            return mutatedEntry(mutations)
        }
        return Self.init(keys: storage)
    }

    open func mutatedEntry(_ mutatedValues: [String: Any]) -> Self {
        var next = storage
        for (key, value) in mutatedValues {
            next[key] = value
        }
        next[ILSoupEntryAncestorEntryHash] = entryHash
        next[ILSoupEntryMutationDate] = Date()
        next[ILSoupEntryClassName] = NSStringFromClass(Self.self)
        return Self.init(keys: next)
    }

    open func duplicateEntry() -> Self {
        var next = storage
        let previous = (storage[ILSoupEntryIdentityUUID] as? String) ?? UUID().uuidString
        next[ILSoupEntryDuplicateUUID] = previous
        next[ILSoupEntryIdentityUUID] = UUID().uuidString
        next[ILSoupEntryClassName] = NSStringFromClass(Self.self)
        return Self.init(keys: next)
    }

    open func duplicate() -> Self {
        duplicateEntry()
    }
}

@objc(ILSoupCursor)
public protocol SoupCursor: AnyObject {
    var entries: [SoupEntry] { get }
    var index: UInt { get }
    var count: Int { get }
    func nextEntry() -> SoupEntry?
    func resetCursor()
    func entry(at entryIndex: UInt) -> SoupEntry
    func entries(in entryRange: NSRange) -> [SoupEntry]
}

@objc(ILStockCursor)
@objcMembers
open class StockCursor: NSObject, SoupCursor {
    public static let sharedEmpty = StockCursor(entries: [])
    public private(set) var entries: [SoupEntry]
    public private(set) var index: UInt = 0
    public var count: Int { entries.count }

    public class func emptyCursor() -> Self {
        self.init(entries: [])
    }

    public required init(entries: [SoupEntry]) {
        self.entries = entries
        super.init()
    }

    open func nextEntry() -> SoupEntry? {
        let i = Int(index)
        guard i < entries.count else { return nil }
        defer { index += 1 }
        return entries[i]
    }

    open func resetCursor() {
        index = 0
    }

    open func entry(at entryIndex: UInt) -> SoupEntry {
        entries[Int(entryIndex)]
    }

    open func entries(in entryRange: NSRange) -> [SoupEntry] {
        guard entryRange.location < entries.count else { return [] }
        let end = min(entries.count, entryRange.location + entryRange.length)
        return Array(entries[entryRange.location..<end])
    }
}

@objc(ILStockAliasCursor)
@objcMembers
open class StockAliasCursor: NSObject, SoupCursor {
    private let aliases: [SoupAlias]
    private weak var sourceSoup: Soup?
    public private(set) var index: UInt = 0
    public var count: Int { aliases.count }
    public var entries: [SoupEntry] {
        aliases.compactMap { sourceSoup?.gotoAlias($0) }
    }

    public init(aliases: [SoupAlias], inSoup sourceSoup: Soup?) {
        self.aliases = aliases
        self.sourceSoup = sourceSoup
        super.init()
    }

    public func nextAlias() -> SoupAlias? {
        let i = Int(index)
        guard i < aliases.count else { return nil }
        defer { index += 1 }
        return aliases[i]
    }

    open func nextEntry() -> SoupEntry? {
        if let alias = nextAlias() {
            return sourceSoup?.gotoAlias(alias)
        }
        return nil
    }

    open func resetCursor() {
        index = 0
    }

    open func entry(at entryIndex: UInt) -> SoupEntry {
        entries[Int(entryIndex)]
    }

    open func entries(in entryRange: NSRange) -> [SoupEntry] {
        let currentEntries = entries
        guard entryRange.location < currentEntries.count else { return [] }
        let end = min(currentEntries.count, entryRange.location + entryRange.length)
        return Array(currentEntries[entryRange.location..<end])
    }
}
@objc(ILStockSequenceSource)
@objcMembers
open class StockSequenceSource: NSObject, SoupSequenceSource {
    public let sampleDates: [Date]
    private let sequenceValues: [NSNumber]

    public init(times: [Date], andValues values: [NSNumber]) {
        sampleDates = times
        sequenceValues = values
    }

    public class func sequenceSource(withTimes times: [Date], andValues values: [NSNumber]) -> StockSequenceSource {
        StockSequenceSource(times: times, andValues: values)
    }

    public func sampleValue(at index: UInt) -> CGFloat {
        guard Int(index) < sequenceValues.count else { return 0 }
        return CGFloat(sequenceValues[Int(index)].doubleValue)
    }
}

@objc(ILStockSequence)
@objcMembers
open class StockSequence: NSObject, SoupSequence {
    public let sequencePath: String

    /// a key path of the entry with the Date of the value, e.g. a sample date, the time the entry is sequenced if nil
    public var timeKeyPath: String?

    /// the most values kept for each entry, the oldest are dropped first, 0 keeps all of them
    public var maximumValues: Int = 0

    /// the oldest value kept for each entry, in seconds before its newest value, the older values are dropped, 0 keeps all of them
    public var maximumAge: TimeInterval = 0

    /// values are sequenced by entry identity, so every version of an entry adds to the same timeline
    private var timelineByAlias: [String: [(Date, NSNumber)]] = [:]

    public required init(path: String) {
        self.sequencePath = path
    }

    public class func sequence(withPath sequencePath: String) -> Self {
        self.init(path: sequencePath)
    }

    public func sequenceEntry(_ entry: SoupEntry, atTime timeIndex: Date = Date()) {
        guard let value = entry.entryKeys[sequencePath] as? NSNumber else { return } // no value, or NSNull
        let time = timeKeyPath.flatMap { entry.entryKeys[$0] as? Date } ?? timeIndex
        let key = sequenceKey(for: entry)
        var timeline = timelineByAlias[key, default: []]
        if let last = timeline.last, last.0 == time { // the same sample from another version of the entry
            timeline[timeline.count - 1] = (time, value)
        }
        else {
            timeline.append((time, value))
        }
        if maximumValues > 0 && timeline.count > maximumValues {
            timeline.removeFirst(timeline.count - maximumValues)
        }
        if maximumAge > 0, let newest = timeline.last?.0, let kept = timeline.firstIndex(where: { newest.timeIntervalSince($0.0) <= maximumAge }), kept > 0 {
            timeline.removeFirst(kept)
        }
        timelineByAlias[key] = timeline
    }

    public func removeEntry(_ entry: SoupEntry) {
        timelineByAlias.removeValue(forKey: sequenceKey(for: entry))
    }

    public func includesEntry(_ entry: SoupEntry) -> Bool {
        timelineByAlias[sequenceKey(for: entry)] != nil
    }

    @nonobjc public func fetchSequence(for entry: SoupEntry, times: inout [Date], values: inout [NSNumber]) -> Bool {
        guard let sequence = timelineByAlias[sequenceKey(for: entry)] else { return false }
        times = sequence.map { $0.0 }
        values = sequence.map { $0.1 }
        return true
    }

    @objc(fetchSequenceFor:times:values:)
    public func fetchSequence(for entry: SoupEntry, times: NSMutableArray, values: NSMutableArray) -> Bool {
        var sequenceTimes: [Date] = []
        var sequenceValues: [NSNumber] = []
        guard fetchSequence(for: entry, times: &sequenceTimes, values: &sequenceValues) else { return false }
        times.addObjects(from: sequenceTimes)
        values.addObjects(from: sequenceValues)
        return true
    }

    public func fetchSequenceSource(for entry: SoupEntry) -> SoupSequenceSource? {
        var times: [Date] = []
        var values: [NSNumber] = []
        guard fetchSequence(for: entry, times: &times, values: &values) else { return nil }
        return StockSequenceSource(times: times, andValues: values)
    }

    /// the identities of the entries with values, which a soup's file saves with their timelines
    @nonobjc public var timelineIdentities: [String] {
        Array(timelineByAlias.keys)
    }

    /// the values of the entry identity, oldest first
    @nonobjc public func timeline(for identity: String) -> [(date: Date, value: NSNumber)] {
        (timelineByAlias[identity] ?? []).map { (date: $0.0, value: $0.1) }
    }

    /// replace the values of the entry identity, oldest first, e.g. the history of versions pruned before a soup was saved
    @nonobjc public func setTimeline(_ timeline: [(date: Date, value: NSNumber)], for identity: String) {
        timelineByAlias[identity] = timeline.map { ($0.date, $0.value) }
    }

    /// the identity of the entry, which mutated versions keep, or its hash if it doesn't have one
    private func sequenceKey(for entry: SoupEntry) -> String {
        (entry.entryKeys[ILSoupEntryIdentityUUID] as? String) ?? entry.entryHash.absoluteString
    }
}
@objc(ILStockIndex)
@objcMembers
open class StockIndex: NSObject, SoupIndex {
    public let indexPath: String
    public weak var containingSoup: Soup?
    fileprivate var entriesByAlias: [SoupAlias: SoupEntry] = [:]
    fileprivate var aliasesByValue: [String: [SoupAlias]] = [:]
    fileprivate var valueByAlias: [SoupAlias: Any] = [:]
    fileprivate var keyByAlias: [SoupAlias: String] = [:]

    public required init(path indexPath: String, inSoup containingSoup: Soup) {
        self.indexPath = indexPath
        self.containingSoup = containingSoup
    }

    public class func index(withPath indexPath: String, inSoup containingSoup: Soup) -> Self {
        self.init(path: indexPath, inSoup: containingSoup)
    }

    open var valueCount: Int { aliasesByValue.keys.count }
    open var entryCount: Int { entriesByAlias.count }

    open func allValues() -> [Any] {
        let unique = Set(valueByAlias.values.map { stockCanonicalOrderingString(for: $0) })
        return unique.sorted()
    }

    open func allValues(orderedBy descriptor: NSSortDescriptor) -> [Any] {
        (allValues() as NSArray).sortedArray(using: [descriptor])
    }

    open func indexEntry(_ entry: SoupEntry) {
        removeEntry(entry)
        let alias = entry.entryHash
        entriesByAlias[alias] = entry
        guard let value = entry.entryKeys[indexPath] else { return }
        let valueKey = stockCanonicalOrderingString(for: value)
        valueByAlias[alias] = value
        keyByAlias[alias] = valueKey
        aliasesByValue[valueKey, default: []].append(alias)
    }

    open func removeEntry(_ entry: SoupEntry) {
        let alias = entry.entryHash
        entriesByAlias.removeValue(forKey: alias)
        valueByAlias.removeValue(forKey: alias)
        if let valueKey = keyByAlias.removeValue(forKey: alias) {
            aliasesByValue[valueKey] = aliasesByValue[valueKey]?.filter { $0 != alias }
            if aliasesByValue[valueKey]?.isEmpty == true {
                aliasesByValue.removeValue(forKey: valueKey)
            }
        }
    }

    open func includesEntry(_ entry: SoupEntry) -> Bool {
        entriesByAlias[entry.entryHash] != nil
    }

    open func allEntries() -> SoupCursor {
        StockCursor(entries: Array(entriesByAlias.values))
    }

    open func entries(withValue value: Any?) -> SoupCursor {
        guard let value else { return StockCursor(entries: []) }
        let valueKey = stockCanonicalOrderingString(for: value)
        let aliases = aliasesByValue[valueKey] ?? []
        let entries = aliases.compactMap { entriesByAlias[$0] }
        return StockCursor(entries: entries)
    }
}

@objc(ILStockIdentityIndex)
@objcMembers
open class StockIdentityIndex: StockIndex, SoupIdentityIndex {
    open func entry(withValue value: Any) -> SoupEntry? {
        entries(withValue: value).entries.last
    }

    override open func indexEntry(_ entry: SoupEntry) {
        removeEntry(entry)
        let alias = entry.entryHash
        entriesByAlias[alias] = entry
        guard let value = entry.entryKeys[indexPath] else { return }
        let valueKey = stockCanonicalOrderingString(for: value)
        valueByAlias[alias] = value
        keyByAlias[alias] = valueKey
        if let oldAliases = aliasesByValue[valueKey] {
            oldAliases.forEach {
                entriesByAlias.removeValue(forKey: $0)
                valueByAlias.removeValue(forKey: $0)
                keyByAlias.removeValue(forKey: $0)
            }
        }
        aliasesByValue[valueKey] = [alias]
    }
}

@objc(ILStockAncestryIndex)
@objcMembers
open class StockAncestryIndex: StockIdentityIndex, SoupAncestryIndex {
    private var rootEntries: [SoupAlias: SoupEntry] = [:]

    override open func indexEntry(_ entry: SoupEntry) {
        guard entry.entryKeys[ILSoupEntryAncestorEntryHash] is SoupAlias else {
            rootEntries[entry.entryHash] = entry
            return
        }
        rootEntries.removeValue(forKey: entry.entryHash)
        super.indexEntry(entry)
    }

    override open func removeEntry(_ entry: SoupEntry) {
        rootEntries.removeValue(forKey: entry.entryHash)
        super.removeEntry(entry)
    }

    open func ancestor(of descendant: SoupEntry) -> SoupEntry? {
        guard let ancestorAlias = descendant.entryKeys[ILSoupEntryAncestorEntryHash] as? SoupAlias else { return nil }
        return containingSoup?.gotoAlias(ancestorAlias)
    }

    open func ancestry(of descendant: SoupEntry) -> SoupCursor {
        var chain: [SoupEntry] = [descendant]
        var cursor = descendant
        while let next = ancestor(of: cursor) {
            chain.append(next)
            cursor = next
        }
        return StockCursor(entries: chain)
    }

    open func descendants(of ancestor: SoupEntry) -> SoupCursor {
        let aliases = aliasesByValue[stockCanonicalOrderingString(for: ancestor.entryHash)] ?? []
        return StockCursor(entries: aliases.compactMap { entriesByAlias[$0] })
    }

    open func progenitors() -> SoupCursor {
        StockCursor(entries: Array(rootEntries.values))
    }
}

@objc(ILStockTextIndex)
@objcMembers
open class StockTextIndex: StockIndex, SoupTextIndex {
    open func entries(matching pattern: String) -> SoupCursor {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return StockCursor(entries: []) }
        let matches = entriesByAlias.values.filter { entry in
            guard let string = entry.entryKeys[indexPath] as? String else { return false }
            let range = NSRange(location: 0, length: string.utf16.count)
            return regex.firstMatch(in: string, range: range) != nil
        }
        return StockCursor(entries: matches)
    }
}

@objc(ILStockNumberIndex)
@objcMembers
open class StockNumberIndex: StockIndex, SoupNumberIndex {
    open func entriesBetween(_ min: NSNumber, and max: NSNumber) -> SoupCursor {
        let values = entriesByAlias.values.filter { entry in
            guard let number = entry.entryKeys[indexPath] as? NSNumber else { return false }
            return number.doubleValue >= min.doubleValue && number.doubleValue <= max.doubleValue
        }
        return StockCursor(entries: values)
    }
}

@objc(ILStockDateIndex)
@objcMembers
open class StockDateIndex: StockIndex, SoupDateIndex {
    open func entriesBetween(_ early: Date, and late: Date) -> SoupCursor {
        let values = entriesByAlias.values.filter { entry in
            guard let date = entry.entryKeys[indexPath] as? Date else { return false }
            return date >= early && date <= late
        }
        return StockCursor(entries: values)
    }

    open func entries(in timeRange: SoupTime) -> SoupCursor {
        entriesBetween(timeRange.earliest, and: timeRange.latest)
    }
}

@objc(ILSoupStock)
@objcMembers
open class SoupStock: NSObject, Soup {
    public let soupUUID: UUID = UUID()
    public var soupName: String
    public var soupDescription: String = ""
    public var soupQuery: NSPredicate = NSPredicate(value: true) {
        didSet { _ = resetCursor() }
    }
    public var defaultEntry: [String: Any] = [:]
    public weak var delegate: SoupDelegate?

    private var entriesByAlias: [SoupAlias: MutableSoupEntry] = [:]
    private var indicesByPath: [String: SoupIndex] = [:]
    private var sequencesByPath: [String: SoupSequence] = [:]
    private var defaultCursor: SoupCursor = StockCursor(entries: [])

    /// the default cursor is queried again when it's next used, adding entries doesn't query the whole soup
    private var cursorIsStale = false

    public required init(name soupName: String) {
        self.soupName = soupName
        super.init()
        fillNewSoup()
        _ = resetCursor()
    }

    public class func makeSoup(_ soupName: String) -> Self? {
        self.init(name: soupName)
    }

    open var cursor: SoupCursor {
        if cursorIsStale { resetCursor() }
        return defaultCursor
    }
    open var soupIndices: [SoupIndex] { indicesByPath.values.sorted { $0.indexPath < $1.indexPath } }
    open var soupSequences: [SoupSequence] { sequencesByPath.values.sorted { $0.sequencePath < $1.sequencePath } }

    open func createBlankEntry() -> MutableSoupEntry {
        createBlankEntry(ofClass: StockEntry.self) ?? StockEntry()
    }

    open func createBlankEntry(ofClass conformsToMutableSoupEntry: MutableSoupEntry.Type) -> MutableSoupEntry? {
        var values = defaultEntry
        values[ILSoupEntryIdentityUUID] = UUID().uuidString
        values[ILSoupEntryCreationDate] = Date()
        values[ILSoupEntryClassName] = String(describing: conformsToMutableSoupEntry)
        let entry = conformsToMutableSoupEntry.init(keys: values)
        delegate?.soup(self, createdEntry: entry)
        return entry
    }

    open func add(_ entry: SoupEntry) -> SoupAlias {
        addEntry(entry)
    }

    @nonobjc open func add(_ entry: Any) -> SoupAlias {
        if let soupEntry = entry as? SoupEntry {
            return addEntry(soupEntry)
        }
        preconditionFailure("Entry must conform to SoupEntry")
    }

    open func addEntry(_ entry: SoupEntry) -> SoupAlias {
        let alias = entryAlias(entry)
        if let mutable = entry as? MutableSoupEntry {
            entriesByAlias[alias] = mutable
        } else if let copied = entry.mutableCopy() as? MutableSoupEntry {
            entriesByAlias[alias] = copied
        }
        indexEntry(entry)
        sequenceEntry(entry)
        delegate?.soup(self, addedEntry: entry)
        cursorIsStale = true
        return alias
    }

    open func deleteEntry(_ entry: SoupEntry) {
        let alias = entryAlias(entry)
        entriesByAlias.removeValue(forKey: alias)
        removeFromIndices(entry)
        removeFromSequences(entry)
        delegate?.soup(self, deletedEntry: entry)
        cursorIsStale = true
    }

    /// remove old versions of entries from the soup and its indices, keeping their values in the sequences,
    /// which hold the history of the entry's identity across its versions
    open func pruneEntries(_ entries: [SoupEntry]) {
        for entry in entries {
            entriesByAlias.removeValue(forKey: entryAlias(entry))
            for index in indicesByPath.values {
                index.removeEntry(entry)
            }
            delegate?.soup(self, deletedEntry: entry)
        }
        if !entries.isEmpty {
            indicesByPath.values.forEach { delegate?.soup(self, updatedIndex: $0) }
            cursorIsStale = true
        }
    }

    /// remove the entries which match the predicate, evaluated with their entry keys, e.g. `date < %@` with the oldest date to keep
    open func pruneEntries(matching predicate: NSPredicate) {
        pruneEntries(entriesByAlias.values.filter { predicate.evaluate(with: $0.entryKeys) })
    }

    /// remove the ancestors of the entry, the versions it was mutated from, leaving the entry as its most recent version
    ///
    /// - Parameters:
    ///   - keeping: the nearest ancestors to keep, e.g. an undo limit, 0 keeps none
    ///   - predicate: the ancestors beyond those kept which are removed, evaluated with their entry keys, nil removes all
    open func pruneAncestors(of entry: SoupEntry, keeping: Int = 0, matching predicate: NSPredicate? = nil) {
        let (pruned, _) = ancestors(of: entry, keeping: keeping, matching: predicate)
        pruneEntries(pruned)
    }

    /// remove the ancestors of every entry, leaving the most recent version of each entry
    ///
    /// - Parameters:
    ///   - keeping: the nearest ancestors of each entry to keep, e.g. an undo limit, 0 keeps none
    ///   - predicate: the ancestors beyond those kept which are removed, evaluated with their entry keys, nil removes all
    open func pruneAncestors(keeping: Int = 0, matching predicate: NSPredicate? = nil) {
        let ancestorAliases = Set(entriesByAlias.values.compactMap { $0.entryKeys[ILSoupEntryAncestorEntryHash] as? SoupAlias })
        if keeping <= 0 && predicate == nil {
            pruneEntries(ancestorAliases.compactMap { entriesByAlias[$0] })
            return
        }

        // walk back from each most recent version, an ancestor shared by versions is kept if any of them keeps it
        var pruned: [SoupAlias: SoupEntry] = [:]
        var kept = Set<SoupAlias>()
        for (alias, entry) in entriesByAlias where !ancestorAliases.contains(alias) {
            let chain = ancestors(of: entry, keeping: keeping, matching: predicate)
            chain.pruned.forEach { pruned[entryAlias($0)] = $0 }
            kept.formUnion(chain.kept)
        }
        pruneEntries(pruned.filter { !kept.contains($0.key) }.map { $0.value })
    }

    /// @returns the ancestors of the entry which are pruned, and the aliases of those which are kept, nearest first
    private func ancestors(of entry: SoupEntry, keeping: Int, matching predicate: NSPredicate?) -> (pruned: [SoupEntry], kept: Set<SoupAlias>) {
        var pruned: [SoupEntry] = []
        var kept = Set<SoupAlias>()
        var visited = Set<SoupAlias>()
        var alias = entry.entryKeys[ILSoupEntryAncestorEntryHash] as? SoupAlias
        while let next = alias, visited.insert(next).inserted, let ancestor = gotoAlias(next) {
            if visited.count > keeping && (predicate?.evaluate(with: ancestor.entryKeys) ?? true) {
                pruned.append(ancestor)
            }
            else {
                kept.insert(next)
            }
            alias = ancestor.entryKeys[ILSoupEntryAncestorEntryHash] as? SoupAlias
        }
        return (pruned, kept)
    }

    open func entryAlias(_ entry: SoupEntry) -> SoupAlias {
        entry.entryHash
    }

    open func gotoAlias(_ alias: SoupAlias) -> MutableSoupEntry? {
        entriesByAlias[alias]
    }

    open func querySoup(_ query: NSPredicate) -> SoupCursor {
        let values = entriesByAlias.values.filter { entry in
            query.evaluate(with: entry.entryKeys)
        }
        return StockCursor(entries: values)
    }

    @discardableResult
    open func resetCursor() -> SoupCursor {
        cursorIsStale = false
        defaultCursor = querySoup(soupQuery)
        return defaultCursor
    }

    open func indexForPath(_ indexPath: String) -> SoupIndex {
        queryIndex(indexPath) ?? createIndex(indexPath)
    }

    @discardableResult
    open func createIndex(_ indexPath: String) -> SoupIndex {
        let index = StockIndex(path: indexPath, inSoup: self)
        indicesByPath[indexPath] = index
        entriesByAlias.values.forEach { index.indexEntry($0) }
        delegate?.soup(self, createdIndex: index)
        return index
    }

    open func queryIndex(_ indexPath: String) -> SoupIndex? {
        indicesByPath[indexPath]
    }

    @discardableResult
    open func createEntryIdentityIndex() -> SoupIdentityIndex {
        if let index = queryIdentityIndex(ILSoupEntryIdentityUUID) { return index }
        let index = StockIdentityIndex(path: ILSoupEntryIdentityUUID, inSoup: self)
        indicesByPath[ILSoupEntryIdentityUUID] = index
        entriesByAlias.values.forEach { index.indexEntry($0) }
        delegate?.soup(self, createdIndex: index)
        return index
    }

    open func queryEntryIdentityIndex(_ entryIdentityUUID: String) -> SoupEntry? {
        queryIdentityIndex(ILSoupEntryIdentityUUID)?.entry(withValue: entryIdentityUUID)
    }

    @discardableResult
    open func createAncestryIndex() -> SoupAncestryIndex {
        if let index = queryAncestryIndex() { return index }
        let index = StockAncestryIndex(path: ILSoupEntryAncestorEntryHash, inSoup: self)
        indicesByPath[ILSoupEntryAncestorEntryHash] = index
        entriesByAlias.values.forEach { index.indexEntry($0) }
        delegate?.soup(self, createdIndex: index)
        return index
    }

    open func queryAncestryIndex() -> SoupAncestryIndex? {
        indicesByPath[ILSoupEntryAncestorEntryHash] as? SoupAncestryIndex
    }

    @discardableResult
    open func createValueIndex(_ indexPath: String) -> SoupIndex {
        if let existing = queryValueIndex(indexPath) { return existing }
        let index = StockIndex(path: indexPath, inSoup: self)
        indicesByPath[indexPath] = index
        entriesByAlias.values.forEach { index.indexEntry($0) }
        delegate?.soup(self, createdIndex: index)
        return index
    }

    open func queryValueIndex(_ indexPath: String) -> SoupIndex? {
        indicesByPath[indexPath]
    }

    @discardableResult
    open func createIdentityIndex(_ indexPath: String) -> SoupIdentityIndex {
        if let existing = queryIdentityIndex(indexPath) { return existing }
        let index = StockIdentityIndex(path: indexPath, inSoup: self)
        indicesByPath[indexPath] = index
        entriesByAlias.values.forEach { index.indexEntry($0) }
        delegate?.soup(self, createdIndex: index)
        return index
    }

    open func queryIdentityIndex(_ indexPath: String) -> SoupIdentityIndex? {
        indicesByPath[indexPath] as? SoupIdentityIndex
    }

    @discardableResult
    open func createTextIndex(_ indexPath: String) -> SoupTextIndex {
        if let existing = queryTextIndex(indexPath) { return existing }
        let index = StockTextIndex(path: indexPath, inSoup: self)
        indicesByPath[indexPath] = index
        entriesByAlias.values.forEach { index.indexEntry($0) }
        delegate?.soup(self, createdIndex: index)
        return index
    }

    open func queryTextIndex(_ indexPath: String) -> SoupTextIndex? {
        indicesByPath[indexPath] as? SoupTextIndex
    }

    @discardableResult
    open func createNumberIndex(_ indexPath: String) -> SoupNumberIndex {
        if let existing = queryNumberIndex(indexPath) { return existing }
        let index = StockNumberIndex(path: indexPath, inSoup: self)
        indicesByPath[indexPath] = index
        entriesByAlias.values.forEach { index.indexEntry($0) }
        delegate?.soup(self, createdIndex: index)
        return index
    }

    open func queryNumberIndex(_ indexPath: String) -> SoupNumberIndex? {
        indicesByPath[indexPath] as? SoupNumberIndex
    }

    @discardableResult
    open func createDateIndex(_ indexPath: String) -> SoupDateIndex {
        if let existing = queryDateIndex(indexPath) { return existing }
        let index = StockDateIndex(path: indexPath, inSoup: self)
        indicesByPath[indexPath] = index
        entriesByAlias.values.forEach { index.indexEntry($0) }
        delegate?.soup(self, createdIndex: index)
        return index
    }

    open func queryDateIndex(_ indexPath: String) -> SoupDateIndex? {
        indicesByPath[indexPath] as? SoupDateIndex
    }

    @discardableResult
    open func createSequence(_ sequencePath: String) -> SoupSequence {
        if let existing = querySequence(sequencePath) { return existing }
        let sequence = StockSequence(path: sequencePath)
        sequencesByPath[sequencePath] = sequence
        entriesByAlias.values.forEach { sequence.sequenceEntry($0, atTime: Date()) }
        delegate?.soup(self, createdSequence: sequence)
        return sequence
    }

    open func querySequence(_ sequencePath: String) -> SoupSequence? {
        sequencesByPath[sequencePath]
    }

    // MARK: -
    
    open func indexEntry(_ entry: SoupEntry) {
        for index in indicesByPath.values {
            index.indexEntry(entry)
            delegate?.soup(self, updatedIndex: index)
        }
    }

    open func removeFromIndices(_ entry: SoupEntry) {
        for index in indicesByPath.values {
            index.removeEntry(entry)
            delegate?.soup(self, updatedIndex: index)
        }
    }

    open func sequenceEntry(_ entry: SoupEntry) {
        for sequence in sequencesByPath.values {
            sequence.sequenceEntry(entry, atTime: Date())
            delegate?.soup(self, updatedSequence: sequence)
        }
    }

    open func removeFromSequences(_ entry: SoupEntry) {
        for sequence in sequencesByPath.values {
            sequence.removeEntry(entry)
            delegate?.soup(self, updatedSequence: sequence)
        }
    }

    open func fillNewSoup() {
        delegate?.soupFilled(self)
    }

    open func doneWithSoup(_ appIdentifier: String) {
        entriesByAlias.removeAll()
        indicesByPath.removeAll()
        sequencesByPath.removeAll()
        delegate?.soupDone(self)
    }
}

@objc(ILMemorySoup)
@objcMembers
open class MemorySoup: SoupStock {}
