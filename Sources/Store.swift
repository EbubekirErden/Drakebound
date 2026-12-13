import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Central app state: characters, library, compendium, rolls, and view presentation state.
/// Saving, importing, and backups live in `StorePersistence.swift`.
struct DrakeNavState: Equatable {
    var selected: UUID?
    var activeTab: String
    var showCompendium: Bool
}

@MainActor final class Store: ObservableObject {
    @Published var activity = ActivityLedger()
    @Published var showActivity = false
    var activityBaseline:[UUID:CharacterPlayState] = [:]
    var activityReady = false
    var activityContext:ActivityContext?
    @Published var characterArchiveReadFailed = false
    @Published var heroes: [Hero] = []
    @Published var library = starterSpells
    @Published var selected: UUID? { didSet { if navReady,!restoringNav,oldValue != selected { pushNav(from:DrakeNavState(selected:oldValue,activeTab:activeTab,showCompendium:showCompendium)) } } }
    @Published private(set) var backStack:[DrakeNavState] = []
    @Published private(set) var forwardStack:[DrakeNavState] = []
    private var navReady = false
    private var restoringNav = false
    @Published var rolls: [RollResult] = []
    @Published var animatedRoll: RollResult?
    @Published var rollMode = RollMode.normal
    private let dicePresenter = DicePresenter()
    @Published var error: String?
    @Published var searchNavigation:SearchNavigation?
    @Published var globalSearchOpen = false
    @Published var searchDetail:SearchDetail?
    var pendingSearchResult:GlobalSearchResult?
    @Published var notice: PlayNotice?
    @Published var hiddenTabsByHero:[String:[String]] = [:]
    @Published var compendium:[CompendiumEntry] = []
    @Published var compendiumRevision = 0
    @Published var showPDFExport = false
    @Published var pendingJSONImport:PendingJSONImport?
    @Published var pendingLootImport:PendingLootImport?
    @Published var showSnapshots = false
    @Published var compendiumAdd:CompendiumAddRequest?
    var quickNoteDrafts:[UUID:QuickNoteDraft] = [:]
    @Published var quickNoteHeroID:UUID?
    @Published var quickNoteOpen = false
    @Published var showHelp = false
    @Published var showCompendium = false { didSet { if navReady,!restoringNav,oldValue != showCompendium { pushNav(from:DrakeNavState(selected:selected,activeTab:activeTab,showCompendium:oldValue)) } } }
    @Published var activeTab = "Sheet" { didSet { if navReady,!restoringNav,oldValue != activeTab { pushNav(from:DrakeNavState(selected:selected,activeTab:oldValue,showCompendium:showCompendium)) } } }
    @Published var commandRequest:UICommandRequest?
    var consumedCommandID:UUID?
    @Published var openEditorSheets = 0
    @Published var importingCompendium = false
    @Published var spellDetail:SpellPresentation?
    @Published var itemDetail:ItemPresentation?
    @Published var characterGuide:CharacterGuideSession?
    var saveTask: Task<Void,Never>?
    let writer = ArchiveWriter()
    var lastSavedArchive:Archive?
    var lastSavedCompendium:[CompendiumEntry]?
    var bundledSRD=BundledSRD.empty
    let file: URL
    /// The live character archive in Application Support. Only the shipping app should use this default.
    static var liveFile:URL { FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Fellowship5e/characters.json") }
    /// Pass an explicit `file` (for example in a temporary directory) so previews and tests never touch live data.
    /// Companion files (compendium, activity, backups) are always stored beside `file`.
    init(file location:URL? = nil) {
        file = location ?? Store.liveFile
        if file.standardizedFileURL == Store.liveFile.standardizedFileURL {
            hiddenTabsByHero = UserDefaults.standard.dictionary(forKey:"hiddenTabsByHero") as? [String:[String]] ?? [:]
        }
        if FileManager.default.fileExists(atPath:file.path) {
            do { let a = try JSONDecoder().decode(Archive.self,from:Data(contentsOf:file)); try validate(a); heroes = a.heroes; library = a.library }
            catch { characterArchiveReadFailed = true; self.error = "Your saved file could not be read. It has been left untouched. Restore a verified backup in the data folder, then choose Try again.\n\(error.localizedDescription)" }
        }
        for i in heroes.indices { heroes[i].migrateContent(); heroes[i].reconcileConcentration() }
        let compendiumFile = file.deletingLastPathComponent().appendingPathComponent("compendium.json")
        if FileManager.default.fileExists(atPath:compendiumFile.path) {
            do { compendium = try JSONDecoder().decode([CompendiumEntry].self,from:Data(contentsOf:compendiumFile)) }
            catch { self.error = "The compendium could not be read. Its file was left untouched.\n\(error.localizedDescription)" }
        }
        do { bundledSRD=try BundledSRD.load();compendium=bundledSRD.merging(entries:compendium);library=bundledSRD.merging(spells:library) }
        catch { self.error="The included SRD library could not be loaded. Your characters and imported references are unchanged. Reinstall the complete app bundle to restore the included library." }
        let lists = Dictionary(compendium.filter { $0.category == .spell }.map { ($0.id,$0.value("classes")) },uniquingKeysWith:{ first,_ in first })
        for i in library.indices where library[i].classes == nil { library[i].classes = lists[library[i].id] }
        for i in heroes.indices { heroes[i].synchronizeWeaponAttacks(compendium:compendium) }
        selected = heroes.first?.id
        loadActivity()
        navReady = true
    }
    var currentNav: DrakeNavState { DrakeNavState(selected:selected,activeTab:activeTab,showCompendium:showCompendium) }
    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    private func pushNav(from previous:DrakeNavState) {
        guard previous != currentNav else { return }
        if backStack.last != previous {
            backStack.append(previous)
            if backStack.count > 50 { backStack.removeFirst(backStack.count - 50) }
        }
        forwardStack.removeAll()
    }
    func performNavigation(_ change: () -> Void) {
        let previous = currentNav
        restoringNav = true
        change()
        restoringNav = false
        pushNav(from:previous)
    }
    func goBack() {
        guard let target = backStack.popLast() else { return }
        forwardStack.append(currentNav)
        applyNav(target)
    }
    func goForward() {
        guard let target = forwardStack.popLast() else { return }
        backStack.append(currentNav)
        applyNav(target)
    }
    private func applyNav(_ target:DrakeNavState) {
        restoringNav = true
        defer { restoringNav = false }
        if let targetID = target.selected, heroes.contains(where:{ $0.id == targetID }) {
            selected = targetID
        }
        showCompendium = target.showCompendium
        activeTab = target.activeTab
    }
    func roll(_ expression: String, _ label: String, mode:RollMode? = nil) {
        do { record(try Dice.d20(expression,label:label,mode:mode ?? rollMode)) }
        catch { self.error = "Use dice notation such as 1d20+5 or 2d6+3. Up to 100 dice per term, with 2–1000 sides." }
    }
    func rollTyped(_ expression:String,_ label:String,hero:Hero,kind:D20Kind,ability:Int? = nil,mode:RollMode? = nil) {
        do { record(try hero.performD20(expression,label:label,kind:kind,ability:ability,manual:mode ?? rollMode)) } catch { self.error = error.localizedDescription }
    }
    func rollSpellAttack(hero:Hero,spell:Spell? = nil,ability:Int? = nil,mode:RollMode? = nil) {
        do { record(try hero.performSpellAttack(spell:spell,ability:ability,manual:mode ?? rollMode)) } catch { self.error = error.localizedDescription }
    }
    func record(_ result: RollResult) {
        if let selected { activityContext = ActivityContext(heroID:selected,title:result.label) }
        rolls.insert(result,at:0); rolls = Array(rolls.prefix(50))
        if !result.event { animatedRoll = result; dicePresenter.show(result) { [weak self] in self?.animatedRoll = nil } }
    }
    func addHero() { guard characterGuide == nil,!characterArchiveReadFailed else { return }; characterGuide = CharacterGuideSession() }
    func openSpell(_ spell:Spell,hero:Hero,library:Bool = false,ids:[UUID]) { spellDetail = SpellPresentation(heroID:hero.id,spell:spell,library:library,ids:ids) }
}
