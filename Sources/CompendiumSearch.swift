import Foundation

enum CompendiumSearch {
    private struct CachedEntry {
        let name:String
        let fields:[ReferenceField]
        let template:CompendiumTemplate?
        let classes:[String]
        let baseHaystack:String
        var descriptionHaystack:String?
    }
    private static let cacheLock = NSLock()
    private static var cache:[UUID:CachedEntry] = [:]

    static func normalized(_ text:String) -> String {
        guard !text.isEmpty else { return "" }
        return text.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"en_US_POSIX")).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    private static func prepared(for entry:CompendiumEntry,needDescription:Bool) -> CachedEntry {
        cacheLock.lock()
        if let existing = cache[entry.id], existing.name == entry.name, existing.fields == entry.fields, existing.template == entry.template {
            if needDescription && existing.descriptionHaystack == nil {
                cacheLock.unlock()
                let desc = normalized(entry.text)
                cacheLock.lock()
                if var updated = cache[entry.id], updated.name == entry.name, updated.fields == entry.fields, updated.template == entry.template {
                    updated.descriptionHaystack = desc
                    cache[entry.id] = updated
                    cacheLock.unlock()
                    return updated
                }
            }
            cacheLock.unlock()
            return existing
        }
        cacheLock.unlock()

        let classes = computeClassNames(entry)
        let base = normalized([entry.name,entry.summary,classes.joined(separator:", "),entry.sourceDescription].joined(separator:" "))
        let desc = needDescription ? normalized(entry.text) : nil
        let built = CachedEntry(name:entry.name,fields:entry.fields,template:entry.template,classes:classes,baseHaystack:base,descriptionHaystack:desc)

        cacheLock.lock()
        cache[entry.id] = built
        cacheLock.unlock()
        return built
    }
    static func clearCache() {
        cacheLock.lock()
        cache.removeAll()
        cacheLock.unlock()
    }
    private static func computeClassNames(_ entry:CompendiumEntry) -> [String] {
        (entry.template?.spell?.classes ?? entry.value("classes")).components(separatedBy:",").map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    static func classNames(_ entry:CompendiumEntry) -> [String] {
        prepared(for:entry,needDescription:false).classes
    }
    static func matches(name:String,summary:String,classes:String,source:String,description:String = "",query:String,includeDescription:Bool = false) -> Bool {
        let terms = normalized(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return true }
        let haystack = normalized([name,summary,classes,source,includeDescription ? description:""].joined(separator:" "))
        return terms.allSatisfy { haystack.contains($0) }
    }
    static func matches(_ entry:CompendiumEntry,query:String,includeDescription:Bool = false) -> Bool {
        let terms = normalized(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return true }
        let idx = prepared(for:entry,needDescription:includeDescription)
        if includeDescription, let desc = idx.descriptionHaystack {
            return terms.allSatisfy { idx.baseHaystack.contains($0) || desc.contains($0) }
        }
        return terms.allSatisfy { idx.baseHaystack.contains($0) }
    }
    static func precedes(_ a:CompendiumEntry,_ b:CompendiumEntry,query:String) -> Bool {
        let query = normalized(query)
        func rank(_ name:String) -> Int {
            let name = normalized(name)
            if query.isEmpty { return 3 }
            if name == query { return 0 }
            if name.hasPrefix(query) { return 1 }
            return query.split(whereSeparator: \.isWhitespace).allSatisfy { name.contains($0) } ? 2:3
        }
        let first=rank(a.name),second=rank(b.name)
        return first == second ? a.name.localizedStandardCompare(b.name) == .orderedAscending:first < second
    }
}
