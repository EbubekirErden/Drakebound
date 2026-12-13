import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum JSONImportConflictPolicy:String,CaseIterable {
    case update = "Update matching characters"
    case duplicate = "Keep as copies"
    case skip = "Skip matching characters"
}
struct PendingJSONImport:Identifiable {
    let id = UUID()
    let data:Data
    let matchingNames:[String]
}
struct PendingLootImport:Identifiable {
    let id = UUID()
    let entries:[CompendiumEntry]
}
struct SnapshotFile:Identifiable,Equatable {
    var id:URL { url }
    let url:URL
    let name:String
    let date:Date
    let kind:String
    let heroCount:Int
    let heroNames:[String]
}

/// Saving, loading companions, imports, and backups for `Store`. Writes are ordered through `ArchiveWriter`.
extension Store {
    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds:350_000_000) } catch { return }
            self?.save(background:true)
        }
    }
    func saveTaskCancellationForGuide() { saveTask?.cancel() }
    /// Waits for queued background writes so the file on disk is current before it is read or replaced.
    func flushPendingWrites() { writer.flush() }
    /// Saves characters. Background saves encode and write off the main thread; foreground saves (quit, import) finish before returning.
    /// Nothing is written when the characters and library are unchanged since the last successful save.
    func save(background:Bool = false) {
        guard !characterArchiveReadFailed else { return }
        do {
            for i in heroes.indices { heroes[i].synchronizeWeaponAttacks(compendium:compendium);heroes[i].reconcileConcentration() }
            captureActivity()
            let archive = Archive(heroes:heroes,library:bundledSRD.userSpells(library)); try validate(archive)
            if let last = lastSavedArchive,last.hasSameContent(as:archive),FileManager.default.fileExists(atPath:file.path) { return }
            if background {
                lastSavedArchive = archive
                writer.enqueue(archive,to:file) { [weak self] failure in
                    guard let failure else { return }
                    Task { @MainActor [weak self] in self?.lastSavedArchive = nil; self?.error = "Could not save: \(failure.localizedDescription)" }
                }
            } else {
                try writer.writeAndWait(archive,to:file); lastSavedArchive = archive
            }
        } catch { lastSavedArchive = nil; self.error = "Could not save: \(error.localizedDescription)" }
    }
    func importCompendium(_ data:Data) {
        guard !importingCompendium else { return }; importingCompendium = true
        Task { @MainActor in
            do {
                let result = try await Task.detached { try CompendiumImport.read(data) }.value
                let before = compendium.count; compendium = CompendiumImport.merged(compendium,result.entries)
                let existingIDs = Set(library.map(\.id))
                for entry in compendium where entry.category == .spell && !existingIDs.contains(entry.id) { if let spell = entry.spell() { library.append(spell) } }
                try saveCompendium(); save(); showCompendium = true
                notify("Imported \(compendium.count-before) compendium entries",detail:"\(Set(result.entries.map(\.category)).count) categories.\(result.repairedAmpersands > 0 ? " Repaired \(result.repairedAmpersands) unescaped ampersand during parsing; your original file is unchanged.":"") Exact duplicates are kept once; distinct versions with the same name are retained. Reference descriptions do not activate rules automatically.")
            } catch { self.error = "Compendium import failed.\n\(error.localizedDescription)" }
            importingCompendium = false
        }
    }
    /// Saves imported and custom compendium entries off the main thread, in order with character saves.
    /// Nothing is written when they are unchanged since the last successful save. A background failure is reported and retried by the next save.
    func saveCompendium() throws {
        let entries = bundledSRD.userEntries(compendium)
        let target = file.deletingLastPathComponent().appendingPathComponent("compendium.json")
        if let last = lastSavedCompendium,last == entries,FileManager.default.fileExists(atPath:target.path) { return }
        lastSavedCompendium = entries
        writer.enqueue(to:target,data:{ try JSONEncoder().encode(entries) }) { [weak self] failure in
            guard let failure else { return }
            Task { @MainActor [weak self] in self?.lastSavedCompendium = nil; self?.error = "Could not save the compendium. Your changes stay in the app and will be saved again on the next change.\n\(failure.localizedDescription)" }
        }
    }
    func exportBackup() {
        UserDefaults.standard.set(true,forKey:"NSNavPanelExpandedStateForSaveMode")
        let panel = NSSavePanel(); panel.allowedContentTypes = [.json]; panel.canCreateDirectories = true; panel.isExtensionHidden = false
        panel.nameFieldStringValue = "Drakebound-all-characters-and-references.json"
        panel.title="Back up all characters & references"
        panel.message="Includes every character and their images, shared spells and compendium references. Activity history and interface preferences are not included."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted]
            try encoder.encode(Archive(heroes:heroes,library:library,compendium:compendium)).write(to:url,options:.atomic)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        catch { self.error = error.localizedDescription }
    }
    func exportCharacter(_ id:UUID) {
        guard let hero=heroes.first(where:{ $0.id == id }) else { return }
        let name=hero.name.components(separatedBy:CharacterSet(charactersIn:"/:\n\r")).joined(separator:"-")
        UserDefaults.standard.set(true,forKey:"NSNavPanelExpandedStateForSaveMode")
        let panel=NSSavePanel();panel.allowedContentTypes=[.json];panel.canCreateDirectories=true;panel.isExtensionHidden=false;panel.nameFieldStringValue=name+"-character.json"
        panel.title="Export \(hero.name)"
        panel.message="This character only, including images, spells, equipment, features, companions and journal. Shared reference libraries are excluded."
        guard panel.runModal() == .OK,let url=panel.url else { return }
        do {
            try CharacterExport.data(for:hero).write(to:url,options:.atomic)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        catch { self.error="Character export failed.\n"+error.localizedDescription }
    }
    func importBackup() {
        guard !characterArchiveReadFailed else { return }
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json,.xml]; panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf:url)
            if url.pathExtension.lowercased() != "xml",
               let archive = try? JSONDecoder().decode(Archive.self,from:data),
               (try? validate(archive)) != nil {
                let existingIDs = Set(heroes.map(\.id))
                let matches = archive.heroes.filter { existingIDs.contains($0.id) }.map(\.name)
                if !matches.isEmpty {
                    pendingJSONImport = PendingJSONImport(data:data,matchingNames:matches)
                    return
                }
            }
            try importBackupData(data,fileExtension:url.pathExtension,promptLootToHero:true)
        } catch { self.error = "Import failed. Choose a Drakebound JSON backup, Lanternkeep exchange JSON, compendium JSON, Fight Club character XML, or compendium XML.\n\(error.localizedDescription)" }
    }
    func importBackupData(_ data:Data,fileExtension:String,conflictPolicy:JSONImportConflictPolicy = .duplicate,promptLootToHero:Bool = false) throws {
        guard !characterArchiveReadFailed else { throw CocoaError(.fileReadCorruptFile) }
        if fileExtension.lowercased() == "xml" {
            if String(data:data.prefix(4096),encoding:.utf8)?.contains("<compendium") == true { importCompendium(data); return }
            var imported = try FightClubImport.read(data)
            imported.heroes = try imported.heroes.map { original in
                var hero = original
                if let portrait = hero.portrait { hero.portrait = try LocalImage.normalize(portrait) }
                if hero.creatures != nil { for i in hero.creatures!.indices { if let image = hero.creatures![i].image { hero.creatures![i].image = try LocalImage.normalize(image) } } }
                return hero
            }
            if !imported.heroes.isEmpty {
                save()
                flushPendingWrites()
                if FileManager.default.fileExists(atPath:file.path) {
                    let backup = file.deletingLastPathComponent().appendingPathComponent("before-import-\(UUID().uuidString).json")
                    try Data(contentsOf:file).write(to:backup,options:.atomic)
                }
                var added = 0
                for hero in imported.heroes where !heroes.contains(where:{ $0.sourceXML == data && $0.name == hero.name }) { heroes.append(hero); selected = hero.id; added += 1 }
                save()
                notify("Imported \(added) character(s)",detail:"Portraits, spells, equipment, features, counters, and creatures are included. Read ‘Fight Club import review’ in Journal for mappings and fields to verify. Existing characters were backed up before import.",heroID:selected,reviewImport:added > 0)
            } else {
                var added = 0
                for var spell in imported.spells where !library.contains(where:{ $0.name.caseInsensitiveCompare(spell.name) == .orderedSame }) { spell.id = UUID(); library.append(spell); added += 1 }
                save(); notify("Imported \(added) spells",detail:"Custom roll formulas are included.")
            }
        } else {
            if let archive = try? JSONDecoder().decode(Archive.self,from:data) {
                try validate(archive)
                var added = 0, updated = 0, skipped = 0
                var lastHeroID:UUID?
                for var hero in archive.heroes {
                    hero.migrateContent()
                    if let existingIndex = heroes.firstIndex(where:{ $0.id == hero.id }) {
                        switch conflictPolicy {
                        case .update:
                            heroes[existingIndex] = hero
                            lastHeroID = hero.id
                            updated += 1
                        case .duplicate:
                            hero.id = UUID()
                            heroes.append(hero)
                            lastHeroID = hero.id
                            added += 1
                        case .skip:
                            skipped += 1
                        }
                    } else {
                        heroes.append(hero)
                        lastHeroID = hero.id
                        added += 1
                    }
                }
                for var spell in archive.library where !library.contains(where:{ $0.name == spell.name }) { spell.id = UUID(); library.append(spell) }
                if let rawEntries = archive.compendium {
                    let entries = CompendiumImport.hydrateLanternkeepMetadata(rawEntries,from:data)
                    compendium = CompendiumImport.merged(compendium,entries)
                    let ids = Set(library.map(\.id))
                    for entry in compendium where !ids.contains(entry.id) { if let spell = entry.spell() { library.append(spell) } }
                    try saveCompendium()
                }
                if let lastHeroID { selected = lastHeroID }
                save()
                let totalProcessed = added + updated
                if totalProcessed == 0 && archive.compendium != nil {
                    notify("Imported references",detail:"\(skipped > 0 ? "\(skipped) matching character(s) skipped. ":"")References were merged into your compendium.")
                } else {
                    var summaryParts:[String] = []
                    if added > 0 { summaryParts.append("\(added) added") }
                    if updated > 0 { summaryParts.append("\(updated) updated") }
                    if skipped > 0 { summaryParts.append("\(skipped) skipped") }
                    let detailText = summaryParts.isEmpty ? "Characters and references were added to your existing library." : summaryParts.joined(separator:" · ") + ". References were merged into your library."
                    notify("Imported \(totalProcessed) character(s)",detail:detailText,heroID:selected)
                }
                return
            }
            let rawEntries = try JSONDecoder().decode([CompendiumEntry].self,from:data)
            guard !rawEntries.isEmpty, rawEntries.allSatisfy({ !$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let entries = CompendiumImport.hydrateLanternkeepMetadata(rawEntries,from:data)
            let before = compendium.count
            compendium = CompendiumImport.merged(compendium,entries)
            let existingIDs = Set(library.map(\.id))
            for entry in compendium where entry.category == .spell && !existingIDs.contains(entry.id) {
                if let spell = entry.spell() { library.append(spell) }
            }
            try saveCompendium(); save(); showCompendium = true
            let lootEntries = entries.filter { $0.category == .item }
            if promptLootToHero && !lootEntries.isEmpty && !heroes.isEmpty {
                pendingLootImport = PendingLootImport(entries:lootEntries)
            }
            notify("Imported \(compendium.count - before) compendium entries",detail:"\(entries.count) JSON entries processed. Exact duplicates are kept once; distinct versions with the same name are retained.")
        }
    }
    func addLootItems(_ entries:[CompendiumEntry],toHero heroID:UUID) {
        guard let i = heroes.firstIndex(where:{ $0.id == heroID }) else { return }
        for entry in entries where entry.category == .item {
            let item = entry.item()
            if let existing = heroes[i].items.firstIndex(where:{ $0.name.caseInsensitiveCompare(item.name) == .orderedSame && $0.kind == item.kind }) {
                heroes[i].items[existing].quantity = min(9999,heroes[i].items[existing].quantity + max(1,item.quantity))
            } else {
                heroes[i].items.append(item)
            }
        }
        heroes[i].synchronizeWeaponAttacks(compendium:compendium)
        save()
        notify("Added \(entries.count) item(s) to \(heroes[i].name)",heroID:heroID)
    }
    func availableSnapshots() -> [SnapshotFile] {
        let dir = file.deletingLastPathComponent()
        guard let urls = try? FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.contentModificationDateKey],options:[.skipsHiddenFiles]) else { return [] }
        let decoder = JSONDecoder()
        return urls.compactMap { url -> SnapshotFile? in
            let name = url.lastPathComponent
            guard url.pathExtension.lowercased() == "json", name.hasPrefix("before-") || name.hasPrefix("snapshot-") else { return nil }
            guard let data = try? Data(contentsOf:url), let archive = try? decoder.decode(Archive.self,from:data), (try? validate(archive)) != nil else { return nil }
            let date = (try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let kind = name.hasPrefix("before-level-up") ? "Before Level Up" : name.hasPrefix("before-import") ? "Before Import" : name.hasPrefix("before-restore") ? "Before Restore" : "Manual Snapshot"
            return SnapshotFile(url:url,name:name,date:date,kind:kind,heroCount:archive.heroes.count,heroNames:archive.heroes.map(\.name))
        }.sorted { $0.date > $1.date }
    }
    @discardableResult
    func createManualSnapshot(label:String = "snapshot") throws -> SnapshotFile {
        guard !characterArchiveReadFailed else { throw CocoaError(.fileReadCorruptFile) }
        save(); flushPendingWrites()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate,.withTime,.withDashSeparatorInDate]
        let stamp = formatter.string(from:Date()).replacingOccurrences(of:":",with:"-")
        let target = file.deletingLastPathComponent().appendingPathComponent("\(label)-\(stamp)-\(UUID().uuidString.prefix(6)).json")
        let archive = Archive(heroes:heroes,library:bundledSRD.userSpells(library))
        try validate(archive)
        try JSONEncoder().encode(archive).write(to:target,options:.atomic)
        return SnapshotFile(url:target,name:target.lastPathComponent,date:Date(),kind:label.hasPrefix("before-restore") ? "Before Restore":"Manual Snapshot",heroCount:archive.heroes.count,heroNames:archive.heroes.map(\.name))
    }
    func restoreSnapshot(_ snapshot:SnapshotFile) throws {
        guard !characterArchiveReadFailed else { throw CocoaError(.fileReadCorruptFile) }
        let data = try Data(contentsOf:snapshot.url)
        let archive = try JSONDecoder().decode(Archive.self,from:data)
        try validate(archive)
        _ = try? createManualSnapshot(label:"before-restore")
        heroes = archive.heroes.map { var h = $0; h.migrateContent(); h.reconcileConcentration(); return h }
        for var spell in archive.library where !library.contains(where:{ $0.id == spell.id || $0.name.caseInsensitiveCompare(spell.name) == .orderedSame }) {
            spell.id = UUID()
            library.append(spell)
        }
        selected = heroes.first?.id
        for i in heroes.indices { heroes[i].synchronizeWeaponAttacks(compendium:compendium) }
        save()
        notify("Restored snapshot",detail:"\(archive.heroes.count) character(s) loaded from \(snapshot.kind). A safety backup of your previous state was saved automatically.",heroID:selected)
    }
}
