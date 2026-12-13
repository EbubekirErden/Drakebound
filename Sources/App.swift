import SwiftUI
import AppKit
import UniformTypeIdentifiers

func tabColor(_ title:String) -> Color {
    switch title {
    case "Combat", "Actions":return coral
    case "Equipment":return gold
    case "Spells":return sky
    case "Journal":return journalTint
    case "Creatures":return leaf
    default:return accent
    }
}
func sectionColor(_ title: String) -> Color {
    switch title { case "Health": return leaf; case "Attacks": return coral; case "Equipment", "Resources": return gold; case "Checks & saves", "Spell slots", "Library": return sky; default: return accent }
}
func healthColor(_ hp: Int,_ maximum: Int) -> Color { let ratio = Double(hp)/Double(max(1,maximum)); return ratio > 0.5 ? leaf : ratio > 0.25 ? gold : coral }


enum AppBrand {
    static var sidebarMark:NSImage? {
        guard let url = Bundle.main.url(forResource:"DrakeboundSidebarMark",withExtension:"png") else { return nil }
        return NSImage(contentsOf:url)
    }
    static var icon:NSImage? {
        guard let url = Bundle.main.url(forResource:"DrakeboundD20",withExtension:"png"),let data = try? Data(contentsOf:url) else { return nil }
        return NSImage(data:data)
    }
    static func showAbout() {
        var options:[NSApplication.AboutPanelOptionKey:Any] = [:]
        if let icon { options[.applicationIcon] = icon }
        NSApplication.shared.orderFrontStandardAboutPanel(options:options)
    }
}
struct BrandMark:View {
    var body:some View {
        Group {
            if let mark = AppBrand.sidebarMark ?? AppBrand.icon { Image(nsImage:mark).resizable().scaledToFit() }
            else { Image(systemName:"hexagon").resizable().scaledToFit().foregroundStyle(gold) }
        }.accessibilityHidden(true)
    }
}
final class DrakeboundAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = AppAppearance.selected.native
        if let icon = AppBrand.icon { NSApplication.shared.applicationIconImage = icon }
    }
}

@main struct DrakeboundApp: App {
    @NSApplicationDelegateAdaptor(DrakeboundAppDelegate.self) private var appDelegate
    @StateObject var store = Store()
    @AppStorage("appAppearance") private var appearance = "dark"
    var body: some Scene {
        WindowGroup {
            RootView(store:store).environment(\.templateSaveAction,{ store.upsertTemplate($0) })
                .environment(\.openURL, OpenURLAction { url in
                    if let formula = DescriptionMarkdown.diceRollFormula(from: url) {
                        store.roll(formula, "Inline roll · \(formula)")
                        return .handled
                    }
                    return .systemAction
                })
                .frame(minWidth:900,maxWidth:.infinity,minHeight:620,maxHeight:.infinity).preferredColorScheme((AppAppearance(rawValue:appearance) ?? .dark).colorScheme)
                .onChange(of:appearance) { _, value in NSApp.appearance = (AppAppearance(rawValue:value) ?? .dark).native }
                .onReceive(NotificationCenter.default.publisher(for:NSWindow.willBeginSheetNotification)) { _ in store.openEditorSheets += 1 }
                .onReceive(NotificationCenter.default.publisher(for:NSWindow.didEndSheetNotification)) { _ in store.openEditorSheets = max(0,store.openEditorSheets-1) }
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in store.save(); store.flushPendingWrites() }
        }.defaultSize(width:1260,height:840).windowResizability(.contentMinSize)
        .commands { DrakeboundCommands(store:store) }
        Window("Play Strip",id:"play-strip") {
            PlayStripView(store:store)
                .frame(minWidth:360,idealWidth:430,minHeight:260,idealHeight:340)
                .preferredColorScheme((AppAppearance(rawValue:appearance) ?? .dark).colorScheme)
        }.defaultSize(width:430,height:340).windowResizability(.contentSize)
    }
}

enum SwipeNavDirection: Equatable { case back, forward }

private struct SwipeIndicator: View {
    var direction: SwipeNavDirection
    var progress: CGFloat
    var isActive: Bool
    var body: some View {
        ZStack {
            Circle()
                .fill(surface)
                .frame(width:40,height:40)
                .shadow(color:.black.opacity(0.22),radius:7,x:direction == .back ? 2 : -2,y:2)
                .overlay(Circle().stroke(isActive ? gold : ink.opacity(0.12),lineWidth:isActive ? 2 : 1))
            Image(systemName:direction == .back ? "arrow.left" : "arrow.right")
                .font(.system(size:14,weight:.bold))
                .foregroundStyle(isActive ? gold : ink.opacity(0.65))
                .offset(x:isActive ? (direction == .back ? -2 : 2) : 0)
                .scaleEffect(isActive ? 1.15 : 1.0)
                .animation(.spring(response:0.2,dampingFraction:0.55),value:isActive)
        }
        .offset(x:direction == .back ? (-28 + progress * 42) : (28 - progress * 42))
        .scaleEffect(0.72 + progress * 0.28)
        .opacity(Double(min(1.0,max(0.0,progress * 1.6))))
        .allowsHitTesting(false)
    }
}

@MainActor final class SwipeMonitor: ObservableObject {
    @Published var direction: SwipeNavDirection?
    @Published var progress: CGFloat = 0
    @Published var isActive: Bool = false

    private var monitor: Any?
    private var accumX: CGFloat = 0
    private var accumY: CGFloat = 0
    private var isIgnoredForCurrentGesture = false
    private let triggerThreshold: CGFloat = 110

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    func start(store: Store) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching:[.scrollWheel,.swipe]) { [weak self,weak store] event in
            guard let self,let store else { return event }
            guard store.canPerformMenuAction,
                  store.spellDetail == nil,
                  store.itemDetail == nil,
                  store.searchDetail == nil,
                  !BannerPanSurfaceTracker.contains(event) else { return event }
            if event.type == .swipe {
                if event.deltaX > 0 && store.canGoBack { store.goBack() }
                else if event.deltaX < 0 && store.canGoForward { store.goForward() }
                return event
            }
            guard event.hasPreciseScrollingDeltas else { return event }

            switch event.phase {
            case .began:
                self.accumX = 0
                self.accumY = 0
                self.isIgnoredForCurrentGesture = false
                if let window = event.window ?? NSApp.keyWindow {
                    let point = event.locationInWindow
                    if let view = window.contentView?.hitTest(point) {
                        var cur: NSView? = view
                        while let v = cur {
                            if let sv = v as? NSScrollView {
                                let docW = sv.documentView?.bounds.width ?? 0
                                let clipW = sv.contentView.bounds.width
                                if docW > clipW + 2 {
                                    self.isIgnoredForCurrentGesture = true
                                    break
                                }
                            }
                            cur = cur?.superview
                        }
                    }
                }
            case .changed:
                guard !self.isIgnoredForCurrentGesture else { break }
                self.accumX += event.scrollingDeltaX
                self.accumY += event.scrollingDeltaY
                if abs(self.accumX) > abs(self.accumY) * 2.0 && abs(self.accumX) > 16 {
                    if self.accumX > 0 && store.canGoBack {
                        let pull = self.accumX - 16
                        let p = min(1.0,max(0.0,pull / (self.triggerThreshold - 16)))
                        let active = pull >= (self.triggerThreshold - 16)
                        if self.direction != .back || abs(self.progress - p) > 0.02 || self.isActive != active {
                            self.direction = .back; self.progress = p; self.isActive = active
                        }
                    } else if self.accumX < 0 && store.canGoForward {
                        let pull = -self.accumX - 16
                        let p = min(1.0,max(0.0,pull / (self.triggerThreshold - 16)))
                        let active = pull >= (self.triggerThreshold - 16)
                        if self.direction != .forward || abs(self.progress - p) > 0.02 || self.isActive != active {
                            self.direction = .forward; self.progress = p; self.isActive = active
                        }
                    } else if self.direction != nil {
                        self.direction = nil; self.progress = 0; self.isActive = false
                    }
                } else if abs(self.accumY) > 22, self.direction != nil {
                    self.direction = nil; self.progress = 0; self.isActive = false
                }
            case .ended, .cancelled:
                if !self.isIgnoredForCurrentGesture, self.isActive {
                    if self.direction == .back && store.canGoBack { store.goBack() }
                    else if self.direction == .forward && store.canGoForward { store.goForward() }
                }
                withAnimation(.easeOut(duration:0.22)) {
                    self.direction = nil; self.progress = 0; self.isActive = false
                }
                self.accumX = 0; self.accumY = 0; self.isIgnoredForCurrentGesture = false
            default: break
            }
            return event
        }
    }
}

private struct DetailSwipeModifier: ViewModifier {
    var canGoPrevious: Bool
    var canGoNext: Bool
    var onNavigate: (Int) -> Void

    @State private var direction: SwipeNavDirection?
    @State private var progress: CGFloat = 0
    @State private var isActive = false
    @State private var accumX: CGFloat = 0
    @State private var accumY: CGFloat = 0
    @State private var ignoredForGesture = false
    @State private var monitor: Any?
    private let triggerThreshold: CGFloat = 85

    func body(content: Content) -> some View {
        content
            .overlay {
                HStack {
                    if direction == .back {
                        SwipeIndicator(direction: .back, progress: progress, isActive: isActive).padding(.leading, 10)
                    }
                    Spacer()
                    if direction == .forward {
                        SwipeIndicator(direction: .forward, progress: progress, isActive: isActive).padding(.trailing, 10)
                    }
                }
                .allowsHitTesting(false)
            }
            .onAppear(perform: start)
            .onDisappear(perform: stop)
    }

    private func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe]) { event in
            guard let win = event.window ?? NSApp.keyWindow, win.attachedSheet == nil else { return event }
            if event.type == .swipe {
                if event.deltaX > 0 && canGoPrevious { onNavigate(-1) }
                else if event.deltaX < 0 && canGoNext { onNavigate(1) }
                return event
            }
            guard event.hasPreciseScrollingDeltas, event.momentumPhase == [] else { return event }
            switch event.phase {
            case .began:
                accumX = 0; accumY = 0; ignoredForGesture = false
                if let view = win.contentView?.hitTest(event.locationInWindow) {
                    var cur: NSView? = view
                    while let v = cur {
                        if let sv = v as? NSScrollView {
                            let docW = sv.documentView?.bounds.width ?? 0
                            if docW > sv.contentView.bounds.width + 2 {
                                ignoredForGesture = true; break
                            }
                        }
                        cur = cur?.superview
                    }
                }
            case .changed:
                guard !ignoredForGesture else { break }
                accumX += event.scrollingDeltaX
                accumY += event.scrollingDeltaY
                if abs(accumX) > abs(accumY) * 2.0 && abs(accumX) > 14 {
                    if accumX > 0 && canGoPrevious {
                        let pull = accumX - 14
                        direction = .back
                        progress = min(1.0, max(0.0, pull / (triggerThreshold - 14)))
                        isActive = pull >= (triggerThreshold - 14)
                    } else if accumX < 0 && canGoNext {
                        let pull = -accumX - 14
                        direction = .forward
                        progress = min(1.0, max(0.0, pull / (triggerThreshold - 14)))
                        isActive = pull >= (triggerThreshold - 14)
                    } else {
                        direction = nil; progress = 0; isActive = false
                    }
                } else if abs(accumY) > 20, direction != nil {
                    direction = nil; progress = 0; isActive = false
                }
            case .ended, .cancelled:
                if !ignoredForGesture, isActive {
                    if direction == .back && canGoPrevious { onNavigate(-1) }
                    else if direction == .forward && canGoNext { onNavigate(1) }
                }
                withAnimation(.easeOut(duration: 0.18)) {
                    direction = nil; progress = 0; isActive = false
                }
                accumX = 0; accumY = 0; ignoredForGesture = false
            default: break
            }
            return event
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
    }
}

extension View {
    func detailSwipeNavigation(canGoPrevious: Bool, canGoNext: Bool, onNavigate: @escaping (Int) -> Void) -> some View {
        modifier(DetailSwipeModifier(canGoPrevious: canGoPrevious, canGoNext: canGoNext, onNavigate: onNavigate))
    }
}

struct RootView: View {
    @ObservedObject var store: Store
    var tab:String { store.activeTab }
    @Namespace var tabs
    @AppStorage("sidebarCompact") private var sidebarCompact = false
    @AppStorage("sidebarWidth") private var sidebarWidth = 248.0
    @State private var resizeStart: Double?
    @StateObject private var swipeMonitor = SwipeMonitor()
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    let sections = CharacterTabs.all
    var body: some View {
        Group {
            if store.characterArchiveReadFailed || (store.heroes.isEmpty && !store.showCompendium) { WelcomeView(store:store) }
            else { workspace }
        }.background(paper).foregroundStyle(ink).tint(accent).accessibilityHidden(store.characterGuide != nil)
        .overlay {
            if let detail = store.spellDetail, let i = store.heroes.firstIndex(where:{ $0.id == detail.heroID }) {
                DismissibleDetail(dismiss:{ store.spellDetail = nil }) {
                    SpellDetails(hero:$store.heroes[i],store:store,original:detail.spell,library:detail.library,navigationIDs:detail.ids,onClose:{ store.spellDetail = nil })
                }
            }
        }
        .overlay { if let item = store.itemDetail, let i = store.heroes.firstIndex(where:{ $0.id == item.heroID }) { DismissibleDetail(dismiss:{ store.itemDetail = nil }) { ItemDetails(hero:$store.heroes[i],store:store,presentation:item,close:{ store.itemDetail = nil }) } } }
        .overlay { if let detail=store.searchDetail { DismissibleDetail(dismiss:{ store.searchDetail=nil }) { SearchDetailView(store:store,detail:detail) } } }
        .overlay { if store.importingCompendium { ZStack { Color.black.opacity(0.3); VStack(spacing:14) { ProgressView(); Text("Importing compendium…"); Text("Indexing local references across all categories").font(.caption).foregroundStyle(.secondary) }.padding(28).background(surface).clipShape(RoundedRectangle(cornerRadius:12)) } } }
        .overlay { if let session = store.characterGuide { CharacterGuide(session:session,store:store).id(session.id) } }
        .sheet(item:$store.compendiumAdd) { request in CompendiumDestination(store:store,request:request) }
        .sheet(item:$store.pendingJSONImport) { pending in JSONImportConflictSheet(pending:pending,store:store) }
        .sheet(item:$store.pendingLootImport) { loot in LootImportSheet(pending:loot,store:store) }
        .sheet(isPresented:$store.showSnapshots) { SnapshotHistorySheet(store:store) }
        .sheet(isPresented:$store.showPDFExport) { if let hero = store.heroes.first(where:{ $0.id == store.selected }) { PDFExportView(hero:hero) } }
        .sheet(isPresented:$store.showHelp) { TipsLibrary() }
        .sheet(isPresented:$store.globalSearchOpen,onDismiss:{ store.completeGlobalSearch() }) { GlobalSearchPanel(store:store) }
        .onChange(of:store.selected) { _,_ in store.quickNoteOpen=false; if store.notice?.heroID != store.selected { store.notice = nil } }
        .onChange(of:store.characterGuide?.id) { _,_ in store.quickNoteOpen=false }
        .onChange(of:store.openEditorSheets) { _, count in if count > 0 { store.quickNoteOpen=false } }
        .onChange(of:store.heroes) { _,_ in store.captureActivity(); store.scheduleSave() }
        .overlay(alignment:.bottom) {
            if let notice = store.notice,store.error == nil,store.characterGuide == nil,store.openEditorSheets == 0 {
                PlayNoticeView(store:store,notice:notice).id(notice.id).padding(.horizontal,20).padding(.bottom,80)
            }
        }
        .alert("Drakebound",isPresented:Binding(get:{ store.error != nil },set:{ if !$0 { store.error = nil } })) { Button("OK") { store.error = nil } } message: { Text(store.error ?? "") }
        .onAppear { swipeMonitor.start(store:store) }
    }
    private var workspace:some View {
        GeometryReader { viewport in
            let maximumWidth = min(320.0,max(220.0,Double(viewport.size.width)-660.0))
            let width = min(maximumWidth,max(220.0,sidebarWidth))
            HStack(spacing:0) {
                PartySidebar(store:store,compact:$sidebarCompact).frame(width:sidebarCompact ? 76:width)
                Rectangle().fill(ink.opacity(0.07)).frame(width:5).contentShape(Rectangle())
                    .overlay { Capsule().fill(ink.opacity(0.2)).frame(width:2,height:28) }
                    .onHover { over in if !sidebarCompact { if over { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } } }
                    .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged { value in
                        guard !sidebarCompact else { return }
                        if resizeStart == nil { resizeStart = width }
                        sidebarWidth = min(maximumWidth,max(220,(resizeStart ?? width)+Double(value.translation.width)))
                    }.onEnded { _ in resizeStart = nil })
                    .accessibilityLabel("Sidebar width")
                    .accessibilityValue(sidebarCompact ? "Compact":"\(Int(width)) points")
                    .accessibilityAdjustableAction { direction in
                        guard !sidebarCompact else { return }
                        sidebarWidth = min(maximumWidth,max(220,width+(direction == .increment ? 20:-20)))
                    }.help(sidebarCompact ? "Expand the sidebar to resize":"Drag to resize sidebar")
                VStack(spacing:0) {
                    if !store.showCompendium { HStack(spacing:0) {
                        HStack(spacing:2) {
                            Button { store.goBack() } label: { Image(systemName:"chevron.left").frame(width:24,height:26) }
                                .buttonStyle(.plain).foregroundStyle(store.canGoBack ? ink : ink.opacity(0.28)).disabled(!store.canGoBack)
                                .help("Back (⌘[ or two-finger swipe right)").accessibilityLabel("Back")
                            Button { store.goForward() } label: { Image(systemName:"chevron.right").frame(width:24,height:26) }
                                .buttonStyle(.plain).foregroundStyle(store.canGoForward ? ink : ink.opacity(0.28)).disabled(!store.canGoForward)
                                .help("Forward (⌘] or two-finger swipe left)").accessibilityLabel("Forward")
                        }.padding(.trailing,4)
                        ScrollView(.horizontal) { HStack(spacing:4) {
                        ForEach(sections.filter { store.tabIsVisible($0.0) || tab == $0.0 },id:\.0) { title,icon in
                            Button { store.navigate(to:title) } label: {
                                HStack(spacing:7) { Image(systemName:icon).font(.system(size:11)).foregroundStyle(tabColor(title).opacity(tab == title ? 1:0.6)); Text(title).font(.system(size:12,weight:tab == title ? .semibold:.regular)) }.foregroundStyle(tab == title ? ink:ink.opacity(0.52)).padding(.horizontal,15).padding(.vertical,13)
                                    .background { if tab == title { RoundedRectangle(cornerRadius:7).fill(paper).matchedGeometryEffect(id:"tab",in:tabs) } }
                                    .overlay(alignment:.bottom) { if tab == title { Capsule().fill(tabColor(title)).frame(height:2).padding(.horizontal,14) } }
                            }.buttonStyle(.plain)
                        }
                        Spacer(minLength:2)
                    } }.scrollIndicators(.hidden)
                        CharacterTabsMenu(store:store)
                    }.frame(height:44).padding(.top,8).padding(.horizontal,10).background(surface.opacity(0.65)).animation(reduceMotion ? nil:.easeInOut(duration:0.2),value:tab)
                    Divider().opacity(0.5) }
                    ZStack {
                        if store.showCompendium { CompendiumView(store:store) }
                        else if let i = store.heroes.firstIndex(where:{ $0.id == store.selected }) {
                            HeroView(hero:$store.heroes[i],store:store,tab:tab).id(store.selected)
                        } else {
                            VStack {
                                CenteredEmptyState("Your next adventure",systemImage:"shield",description:Text("Create a character or import a backup."))
                                Button("Create character") { store.addHero() }
                            }
                        }
                        HStack {
                            if swipeMonitor.direction == .back {
                                SwipeIndicator(direction:.back,progress:swipeMonitor.progress,isActive:swipeMonitor.isActive).padding(.leading,14)
                            }
                            Spacer()
                            if swipeMonitor.direction == .forward {
                                SwipeIndicator(direction:.forward,progress:swipeMonitor.progress,isActive:swipeMonitor.isActive).padding(.trailing,14)
                            }
                        }.frame(maxWidth:.infinity,maxHeight:.infinity).allowsHitTesting(false)
                    }
                    Divider()
                    DiceDock(store:store)
                }
            }
        }
    }

}

struct RollHistory: View {
    var rolls: [RollResult]
    @State var show = false
    var body: some View {
        Button { show.toggle() } label: { Image(systemName:"clock.arrow.circlepath") }.buttonStyle(.plain).help("Roll history")
            .popover(isPresented:$show) {
                ScrollView { VStack(alignment:.leading,spacing:16) { Text("ROLL HISTORY").font(.headline); if rolls.isEmpty { Text("Roll a check, attack, or die to begin.") }; ForEach(rolls) { r in HStack { VStack(alignment:.leading) { Text(r.label).bold(); Text("\(r.expression) · \(r.detail ?? r.dice.map(String.init).joined(separator:", "))").font(.caption).foregroundStyle(.secondary) }; Spacer(); Text(r.event ? "✓":"\(r.total)").font(.title2).bold().foregroundStyle(accent) } } }.padding(22) }.frame(width:340,height:400)
            }
    }
}

struct Card<Content:View>: View {
    var title: String
    var tip:HelpTopic? = nil
    @ViewBuilder var content: Content
    var body: some View { VStack(alignment:.leading,spacing:10) { HStack { Text(title.uppercased()).font(.system(size:10,weight:.bold)).tracking(1.2).foregroundStyle(sectionColor(title)); Spacer(); if let tip { TipButton(topic:tip) } }; content }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(surface).clipShape(RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).stroke(ink.opacity(0.08),lineWidth:1)) }
}

struct HeroView: View {
    @Binding var hero: Hero
    @ObservedObject var store: Store
    var tab: String
    @AppStorage("characterBannerSizesByTab") private var bannerSizes=Data()
    var bannerExpanded:Bool { (try? JSONDecoder().decode([String:Bool].self,from:bannerSizes))?[tab] ?? (tab == "Sheet") }
    var bannerSizeBinding:Binding<Bool> { Binding(get:{ bannerExpanded },set:{ value in
        var choices=(try? JSONDecoder().decode([String:Bool].self,from:bannerSizes)) ?? [:]
        choices[tab]=value;bannerSizes=(try? JSONEncoder().encode(choices)) ?? Data()
    }) }
    func resetBannerSize() {
        var choices=(try? JSONDecoder().decode([String:Bool].self,from:bannerSizes)) ?? [:]
        choices.removeValue(forKey:tab);bannerSizes=(try? JSONEncoder().encode(choices)) ?? Data()
    }
    @State var edit = false
    @State var adding: String?
    @State private var browsingSpells = false
    @State var rest = false
    @State var delete = false
    @State var hitDice = false
    @State var search = ""
    @State var preparation = PreparationFilter.all
    @State var spellLevel = -1
    @State var itemEditor: Item?
    @State var attackEditor: Attack?
    @State var managingSlots = false
    @FocusState private var searchFocused:Bool
    var body: some View {
        page
        .onReceive(store.$commandRequest) { request in
            guard let request,request.heroID == hero.id else { return }
            if request.action == .diceInput { return }
            if request.action == .search && (store.activeTab != "Spells" || store.showCompendium) { return }
            guard store.consume(request) else { return }
            switch request.action {
            case .edit: edit = true
            case .addItem: itemEditor = Item(name:"",kind:.gear)
            case .addSpell: browsingSpells = true
            case .rest: rest = true
            case .search: searchFocused = true
            case .diceInput: break
            }
        }
        .sheet(isPresented:$edit) { HeroEditor(hero:$hero) }
        .sheet(item:$attackEditor) { a in AttackEditor(attack:a) { edited in if let i = hero.attacks.firstIndex(where:{ $0.id == edited.id }) { hero.attacks[i] = edited } else { hero.attacks.append(edited) } } }
        .sheet(item:$itemEditor) { item in ItemEditor(item:item,hero:hero) { edited in if let i = hero.items.firstIndex(where:{ $0.id == edited.id }) { hero.items[i] = edited } else { hero.items.append(edited) };hero.synchronizeWeaponAttacks(compendium:store.compendium) } }
        .sheet(item:Binding(get:{ adding.map { AddKind(name:$0) } },set:{ adding = $0?.name })) { kind in SpellEditor(spell:Spell(name:"",level:1),hero:hero,isCompendium:kind.name == "Library spell",classOptions:store.compendium.filter { $0.category == .classEntry }.map(\.name)) { spell in if kind.name == "Library spell" { store.library.append(spell); store.save() } else { hero.spells.append(spell) } } }
        .sheet(isPresented:$managingSlots) { SlotManager(hero:$hero) }
        .sheet(isPresented:$rest) { RestEditor(hero:$hero,store:store) }
        .sheet(isPresented:$hitDice) { HitDicePopup(hero:$hero,store:store) }
        .confirmationDialog("Delete \(hero.name)?",isPresented:$delete,titleVisibility:.visible) { Button("Delete character",role:.destructive) { let id = hero.id; store.selected = store.heroes.first(where:{ $0.id != id })?.id; store.heroes.removeAll { $0.id == id }; store.save() } } message: { Text("This removes the character from this Mac. Export a backup first if you want to keep a copy.") }
    }
    @ViewBuilder var page:some View {
        GeometryReader { viewport in
            let bannerHeight = bannerExpanded ? min(380,max(275,(viewport.size.width-36)/3.5)):min(200,max(160,(viewport.size.width-36)/5))
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment:.leading,spacing:-24) {
                    GeometryReader { position in
                        let y = position.frame(in:.named("heroScroll")).minY
                        CharacterBanner(hero:$hero,expanded:bannerSizeBinding,previewAspectRatio:max(1,(viewport.size.width-36)/bannerHeight),edit:{ edit = true },more:AnyView(Group {
                            if tab == "Sheet" { SheetDisplayMenu();Divider() }
                            Button("Rest & recovery") { rest = true }
                            Button("Hit dice") { hitDice = true }
                            Button("Snapshots & restore…") { store.showSnapshots = true }
                            Divider()
                            Menu("Export this character") {
                                Button("Character JSON…") { store.exportCharacter(hero.id) }
                                Button("Character PDF…") { store.showPDFExport = true }
                            }
                            Button("Duplicate character") { var copy = hero; copy.id = UUID(); copy.name += " copy"; store.heroes.append(copy); store.selected = copy.id; store.save() }
                            Divider(); Button("Delete character…",role:.destructive) { delete = true }.disabled(store.heroes.count <= 1)
                        }),levelUp:{ store.beginLevelUp(hero) },resetSize:resetBannerSize)
                            .overlay(BannerStanceFlair(hero:$hero))
                            .frame(height:bannerHeight).offset(y:max(0,-y*0.65))
                    }.frame(height:bannerHeight).padding(18).zIndex(0)
                    VStack(alignment:.leading,spacing:14) {
                        switch tab {
                        case "Combat", "Actions":
                            CombatPanel(hero:$hero,store:store,width:viewport.size.width-36,rest:{ rest=true })
                        case "Sheet": character(width:viewport.size.width-36)
                        case "Equipment": equipment
                        case "Spells": spellbook
                        case "Journal": JournalPanel(hero:$hero,initialNoteID:store.searchNavigation?.heroID == hero.id ? store.searchNavigation?.entryID:nil,quickNote:{ store.beginQuickNote() }).id(store.searchNavigation?.id)
                        default: CreaturesPanel(hero:$hero,store:store).id(store.searchNavigation?.id)
                        }
                    }.padding(18).frame(maxWidth:.infinity).background(paper).clipShape(UnevenRoundedRectangle(topLeadingRadius:18,topTrailingRadius:18)).zIndex(1)
                }
            }.coordinateSpace(name:"heroScroll")
                .task(id:store.searchNavigation?.id) {
                    guard let destination=store.searchNavigation,destination.heroID == hero.id,let entryID=destination.entryID else { return }
                    try? await Task.sleep(nanoseconds:200_000_000)
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(entryID,anchor:.top)
                }
            }
        }
    }
    func character(width:CGFloat) -> some View {
        VStack(spacing:14) {
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:5),spacing:8) {
                BuffedStatTile(hero:$hero,title:"AC",baseValue:"\(hero.armorClass - hero.activeEffectDelta(for:["ac"]))",value:"\(hero.armorClass)",icon:"shield",targets:["ac"],explanation:hero.armorClassExplanation,compact:false)
                RollChoiceButton(explanation:hero.initiativeExplanation) { mode in store.rollTyped(hero.expression("1d20",bonus:hero.initiative,targets:["initiative","checks","check.1"]),"Initiative",hero:hero,kind:.initiative,ability:1,mode:mode) } label: { sheetStat("INIT",signed(hero.initiative+hero.testPenalty),"bolt") }
                BuffedStatTile(hero:$hero,title:"SPEED",baseValue:"\(hero.movement - hero.activeEffectDelta(for:["speed"]))",value:"\(hero.movement)",icon:"figure.walk",targets:["speed"],explanation:"Movement speed: \(hero.movement) ft",compact:false)
                sheetStat("PROF",signed(hero.proficiency),"star")
                sheetStat("PASSIVE","\(hero.passivePerception)","eye")
            }
            ActiveEffectsBar(hero:$hero,store:store)
            HealthPanel(hero:$hero,store:store,rest:{ rest = true })
            SheetConditionSummary(hero:hero,store:store)
            ConcentrationStatus(hero:$hero,store:store)
            AbilityTable(hero:$hero,store:store)
            AttacksAndResourcesPanel(hero:$hero,store:store,width:width,edit:{ attackEditor = $0 })
            SkillsPanel(hero:$hero,store:store)
            FeaturePanel(hero:$hero,store:store)
            BonusPanel(hero:$hero)
        }
    }
    func sheetStat(_ label:String,_ value:String,_ icon:String)->some View {
        VStack(spacing:5) {
            Label(label,systemImage:icon).font(.system(size:9,weight:.medium)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
            Text(value).font(.system(size:20,weight:.medium,design:.rounded)).lineLimit(1).minimumScaleFactor(0.75)
        }.frame(maxWidth:.infinity).frame(height:60).background(surface,in:RoundedRectangle(cornerRadius:7))
    }
    func stat(_ label: String,_ value: String,_ icon:String) -> some View {
        HStack(spacing:6) { Image(systemName:icon).foregroundStyle(.secondary).font(.system(size:10)); Text(label).font(.system(size:10,weight:.medium)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8); Spacer(minLength:2); Text(value).font(.system(size:20,weight:.medium,design:.rounded)).lineLimit(1).minimumScaleFactor(0.75) }.padding(.horizontal,10).frame(maxWidth:.infinity).frame(height:PageControl.statisticHeight).background(surface).clipShape(RoundedRectangle(cornerRadius:6))
    }
    func check(_ i:Int,_ label:String,mode:RollMode? = nil) { let targets = ["checks","check.\(i)"]; store.rollTyped(hero.expression("1d20",bonus:hero.modifier(i)+hero.flat(targets),targets:targets),label,hero:hero,kind:.check,ability:i,mode:mode) }

    var spellNavigationIDs:[UUID] { hero.spells.enumerated().filter { (spellLevel == -1 || $0.element.level == spellLevel) && preparation.includes($0.element) }.filter { search.isEmpty || $0.element.name.localizedCaseInsensitiveContains(search) }.sorted { $0.element.level == $1.element.level ? $0.offset < $1.offset:$0.element.level < $1.element.level }.map { $0.element.id } }
    var spellbook: some View {
        VStack(spacing:16) {
            PageToolbar(title:"Spells",subtitle:"\(hero.spells.count) spells in your spellbook",color:sky,searchTitle:"Search spells",query:$search,focus:$searchFocused) {
                Menu { Button("Prepare all") { for i in hero.spells.indices { hero.spells[i].prepared=true } };Button("Unprepare all level 1+") { for i in hero.spells.indices where hero.spells[i].level > 0 { hero.spells[i].prepared=false } } } label: { Text("Preparation") }.modifier(PageMenuStyle()).fixedSize().help("Changes your whole spellbook, including spells hidden by filters.")
                Button { browsingSpells = true } label: { Label("Add spell",systemImage:"plus") }.buttonStyle(PageButtonStyle(color:sky,prominent:true))
                    .popover(isPresented:$browsingSpells) {
                        GuideSpellBrowser(catalog:GuideCatalog(compendium:store.compendium,library:store.library),className:hero.characterClass,alreadyKnown:hero.spells,hero:hero,onAdd:{ spell in
                            var copy = spell; copy.id = UUID(); copy.castingAbility = nil; copy.sourceClassID = nil; copy.sourceClassName = nil; copy.prepared = copy.level == 0
                            hero.spells.append(copy)
                        },onCustom:{ browsingSpells = false; adding = "Spell" })
                    }
            }
            HStack(spacing:12) { stat("SPELL SAVE DC","\(hero.spellDC)","shield").help(hero.spellDCExplanation); RollChoiceButton(explanation:hero.spellAttackExplanation) { mode in store.rollSpellAttack(hero:hero,mode:mode) } label: { stat("SPELL ATTACK",signed(hero.spellAttack+hero.testPenalty),"sparkles") }; Button("Manage slots") { managingSlots = true }.buttonStyle(PageButtonStyle(height:PageControl.statisticHeight)) }
            SpellSlotGrid(hero:$hero,manage:{ managingSlots=true })
            VStack(spacing:10) {
                ControlFlowLayout(spacing:10) {
                    HStack(spacing:2) {
                        ForEach(PreparationFilter.allCases,id:\.self) { filter in
                            Button { preparation = filter } label: {
                                Text(filter.rawValue).font(.system(size:11,weight:.medium)).frame(width:94,height:PageControl.height-6)
                                    .foregroundStyle(preparation == filter ? paper:ink.opacity(0.7))
                                    .background(preparation == filter ? accent:Color.clear).clipShape(RoundedRectangle(cornerRadius:6))
                            }.buttonStyle(.plain).accessibilityLabel("\(filter.rawValue) spells").accessibilityAddTraits(preparation == filter ? .isSelected:[])
                        }
                    }.padding(3).background(surface).clipShape(RoundedRectangle(cornerRadius:8))
                    PagePicker(title:"Spell level",selectionTitle:spellLevel < 0 ? "All levels":spellLevel == 0 ? "Cantrips":"Level \(spellLevel)",selection:$spellLevel) { Text("All levels").tag(-1); Text("Cantrips").tag(0); ForEach(1...9,id:\.self) { Text("Level \($0)").tag($0) } }.frame(width:125)
                }
                if !search.isEmpty || preparation != .all || spellLevel >= 0 {
                    ControlFlowLayout(spacing:6) {
                        if !search.isEmpty { ActiveFilterChip(title:"Search: "+search) { search="" } }
                        if preparation != .all { ActiveFilterChip(title:preparation.rawValue) { preparation = .all } }
                        if spellLevel >= 0 { ActiveFilterChip(title:spellLevel == 0 ? "Cantrips":"Level \(spellLevel)") { spellLevel = -1 } }
                        Button("Clear all") { search="";preparation = .all;spellLevel = -1 }.buttonStyle(.plain).font(.system(size:11)).foregroundStyle(accent)
                        Text("\(spellNavigationIDs.count) of \(hero.spells.count) spells").font(.system(size:11)).foregroundStyle(.secondary)
                    }
                }
            }
            VStack(spacing:0) {
                ForEach(0...9,id:\.self) { level in
                    let matching = hero.spells.filter { $0.level == level && (spellLevel == -1 || $0.level == spellLevel) && preparation.includes($0) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
                    if !matching.isEmpty {
                        CombatSectionHeading(title:level == 0 ? "Cantrips":"Level \(level)",count:matching.count,color:sky)
                        ForEach(matching) { spell in
                            SpellbookRow(hero:$hero,store:store,spell:spell,navigationIDs:spellNavigationIDs)
                            Divider().opacity(0.4).padding(.horizontal,12)
                        }
                    }
                }
            }.background(surface,in:RoundedRectangle(cornerRadius:10))
            Button("Browse the compendium") { store.showCompendium = true }.buttonStyle(.plain).foregroundStyle(sky)
            if !hero.spells.isEmpty && !hero.spells.contains(where: { (spellLevel == -1 || $0.level == spellLevel) && preparation.includes($0) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }) {
                CenteredEmptyState("No matching spells",systemImage:"sparkles",description:Text("Try another level, preparation filter, or search."),height:300)
            }
            if hero.spells.isEmpty { CenteredEmptyState("Your spellbook is empty",systemImage:"sparkles",description:Text("Add a custom spell or choose one from the compendium."),height:300) }
        }
    }
    var equipment: some View { EquipmentPanel(hero:$hero,store:store,edit:{ itemEditor = $0 }) }

}

struct JSONImportConflictSheet: View {
    var pending: PendingJSONImport
    @ObservedObject var store: Store
    @State private var policy = JSONImportConflictPolicy.update
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Matching characters found").font(.title2).fontDesign(.serif)
            Text("This file contains \(pending.matchingNames.count == 1 ? "a character" : "\(pending.matchingNames.count) characters") already in Drakebound: \(pending.matchingNames.joined(separator:", ")).").font(.callout).foregroundStyle(.secondary)
            Picker("When character IDs match",selection:$policy) {
                ForEach(JSONImportConflictPolicy.allCases,id:\.self) { option in Text(option.rawValue).tag(option) }
            }.pickerStyle(.radioGroup)
            HStack {
                Button("Cancel") { store.pendingJSONImport = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Import") {
                    let data = pending.data
                    store.pendingJSONImport = nil
                    do { try store.importBackupData(data,fileExtension:"json",conflictPolicy:policy) }
                    catch { store.error = "Import failed.\n\(error.localizedDescription)" }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:460).tint(accent)
    }
}

struct HeroEditor: View {
    @Binding var hero: Hero
    @Environment(\.dismiss) var dismiss
    private func optionalText(_ keyPath:WritableKeyPath<Hero,String?>) -> Binding<String> {
        Binding(get:{ hero[keyPath:keyPath] ?? "" },set:{ let trimmed = $0.trimmingCharacters(in:.whitespacesAndNewlines); hero[keyPath:keyPath] = trimmed.isEmpty ? nil:$0 })
    }
    var body: some View {
        VStack(alignment:.leading) {
            HStack { Text("Edit character").font(.title2).fontDesign(.serif); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }.padding(22)
            Form {
                Section("Portrait") { PictureControls(data:$hero.portrait,label:"Character portrait") }
                Section("Identity") { TextField("Name",text:$hero.name); TextField("Player name",text:optionalText(\.playerName)); TextField("Ancestry",text:$hero.ancestry); TextField("Class / multiclass",text:$hero.characterClass).disabled(hero.classLevels != nil); TextField("Background",text:$hero.background); OptionField(title:"Alignment",value:$hero.alignment,choices:alignmentChoices); TextField("Experience points",text:optionalText(\.experiencePoints)); Stepper("Total level: \(hero.level)",value:$hero.level,in:1...20).disabled(hero.classLevels != nil); if hero.classLevels != nil { Text("Use Level up on the banner to advance class levels.").font(.caption).foregroundStyle(.secondary) } }
                Section("Abilities") { ForEach(0..<6,id:\.self) { i in Stepper("\(abilities[i]): \(hero.scores[i])",value:$hero.scores[i],in:1...30) } }
                Section("Combat") { Stepper("Base maximum HP: \(hero.maxHP)",value:$hero.maxHP,in:1...999); Stepper("Base AC (without equipment): \(hero.ac)",value:$hero.ac,in:0...50); Stepper("Speed: \(hero.speed) ft",value:$hero.speed,in:0...300,step:5); Picker("Hit die",selection:$hero.hitDie) { ForEach([6,8,10,12],id:\.self) { Text("d\($0)").tag($0) } } }
                Section("Spellcasting") {
                    Picker("Casting ability",selection:$hero.castingAbility) { ForEach(0..<6,id:\.self) { Text(abilities[$0]).tag($0) } }
                    Stepper("Pact Magic slots (Warlock): \(hero.pactSlots ?? 0)",value:Binding(get:{ hero.pactSlots ?? 0 },set:{ hero.pactSlots = $0 == 0 ? nil : $0; if $0 == 0 { hero.pactSlotsUsed = nil } }),in:0...6)
                    if hero.hasPactMagic {
                        Stepper("Pact slot level: \(hero.effectivePactSlotLevel)",value:Binding(get:{ hero.effectivePactSlotLevel },set:{ hero.pactSlotLevel = $0 }),in:1...5)
                    }
                    ForEach(0..<9,id:\.self) { i in Stepper("Level \(i+1) slots: \(hero.slots[i])",value:$hero.slots[i],in:0...20) }
                }
                Section("Personality (Sheet)") {
                    EditorField(title:"Personality traits") { BorderedTextEditor(text:optionalText(\.personalityTraits),height:60) }
                    EditorField(title:"Ideals") { BorderedTextEditor(text:optionalText(\.ideals),height:50) }
                    EditorField(title:"Bonds") { BorderedTextEditor(text:optionalText(\.bonds),height:50) }
                    EditorField(title:"Flaws") { BorderedTextEditor(text:optionalText(\.flaws),height:50) }
                }
                Section("Appearance & details (Sheet Page 2)") {
                    HStack { TextField("Age",text:optionalText(\.age)); TextField("Height",text:optionalText(\.height)); TextField("Weight",text:optionalText(\.weight)) }
                    HStack { TextField("Eyes",text:optionalText(\.eyes)); TextField("Skin",text:optionalText(\.skin)); TextField("Hair",text:optionalText(\.hair)) }
                    EditorField(title:"Appearance notes") { BorderedTextEditor(text:optionalText(\.appearanceNotes),height:60) }
                    TextField("Organization / Symbol name",text:optionalText(\.factionName))
                    PictureControls(data:$hero.factionSymbol,label:"Faction / heraldry symbol")
                    EditorField(title:"Allies & organizations") { BorderedTextEditor(text:optionalText(\.alliesAndOrganizations),height:65) }
                    EditorField(title:"Character backstory") { BorderedTextEditor(text:optionalText(\.backstory),height:90) }
                    EditorField(title:"Treasure") { BorderedTextEditor(text:optionalText(\.treasure),height:65) }
                    EditorField(title:"Additional features & traits") { BorderedTextEditor(text:optionalText(\.additionalFeatures),height:65) }
                }
                Section("Weapon & armor training") { EquipmentTrainingEditor(grants:$hero.trainingGrants,source:"Manual character training",expanded:true); ForEach(hero.equipmentTrainingGrants) { grant in Text(trainingTargetName(grant.target)+" · "+grant.source).font(.caption) } }
                Section("Features & traits") { Text("Manage feature descriptions and custom rolls on the Sheet.").font(.caption).foregroundStyle(.secondary) }
            }.formStyle(.grouped).editorBorder()
        }.frame(width:590,height:740).tint(accent)
    }
}
struct AddKind: Identifiable { var name:String; var id:String { name } }
struct AddEntry: View {
    let kind:String
    @Binding var hero: Hero
    @ObservedObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var name = ""
    @State var level = 1
    @State var ability = 0
    @State var damage = "1d8"
    @State var damageType = "Slashing"
    @State var addModifier = true
    @State var spellAttack = false
    @State var quantity = 1
    @State var weight = 0.0
    @State var text = ""
    @State var school = "Evocation"
    @State var time = "1 action"
    @State var range = "60 feet"
    @State var duration = "Instantaneous"
    @State var components = "V, S"
    var isSpell:Bool { kind.contains("spell") || kind == "Spell" }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Add \(kind.lowercased())").font(.title2).fontDesign(.serif)
            Form {
                TextField("Name",text:$name)
                if isSpell { Stepper("Spell level: \(level) (0 = cantrip)",value:$level,in:0...9); TextField("School",text:$school); TextField("Casting time",text:$time); TextField("Range",text:$range); TextField("Duration",text:$duration); SpellComponentButtons(value:$components); SpellMaterialField(components:$components); Text("Description"); TextEditor(text:$text).frame(height:130) }
                else if kind == "Attack" { Picker("Ability",selection:$ability) { ForEach(0..<6,id:\.self) { Text(abilities[$0]).tag($0) } }; DiceFormulaField(value:$damage); OptionField(title:"Damage type",value:$damageType,choices:damageTypeChoices); Toggle("Spell attack",isOn:$spellAttack); Toggle("Add ability modifier to damage",isOn:$addModifier) }
                else { Stepper("Quantity: \(quantity)",value:$quantity,in:1...999); TextField("Weight each (lb)",value:$weight,format:.number); TextField("Notes",text:$text) }
            }.textFieldStyle(.roundedBorder)
            HStack { Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction); Spacer(); Button("Add") { add() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(name.trimmingCharacters(in:.whitespaces).isEmpty || (kind == "Attack" && (try? Dice.roll(damage)) == nil) || weight < 0) }
        }.padding(26).frame(width:500).tint(accent)
    }
    func add() {
        if isSpell { let s = Spell(name:name,level:level,school:school,time:time,range:range,duration:duration,components:components,text:text); if kind == "Library spell" { store.library.append(s); store.save() } else { hero.spells.append(s) } }
        else if kind == "Attack" { hero.attacks.append(Attack(name:name,ability:ability,addDamageModifier:addModifier,damage:damage,type:damageType,isSpell:spellAttack)) }
        else { hero.items.append(Item(name:name,quantity:quantity,weight:weight,notes:text)) }
        dismiss()
    }
}

struct LootImportSheet: View {
    var pending: PendingLootImport
    @ObservedObject var store: Store
    @State private var selectedHeroID: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Add imported items to character?").font(.title2).fontDesign(.serif)
            Text("Your JSON import contained \(pending.entries.count) equipment/loot item(s), which are already merged into the Compendium. Add copies directly to a character's inventory?").font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment:.leading,spacing:6) {
                    ForEach(pending.entries) { e in
                        HStack {
                            Text(e.name).font(.callout.weight(.medium))
                            Spacer()
                            Text(e.summary).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(6).background(surface,in:RoundedRectangle(cornerRadius:6))
                    }
                }
            }.frame(maxHeight:160)
            if !store.heroes.isEmpty {
                Picker("Character",selection:Binding(get:{ selectedHeroID ?? store.selected ?? store.heroes.first?.id },set:{ selectedHeroID = $0 })) {
                    ForEach(store.heroes) { h in Text(h.name).tag(Optional(h.id)) }
                }
            }
            HStack {
                Button("Compendium only") { store.pendingLootImport = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if let targetID = selectedHeroID ?? store.selected ?? store.heroes.first?.id {
                    Button("Add to inventory") {
                        store.addLootItems(pending.entries,toHero:targetID)
                        store.pendingLootImport = nil
                        dismiss()
                    }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24).frame(width:480).background(paper).foregroundStyle(ink).tint(accent)
    }
}

struct SnapshotHistorySheet: View {
    @ObservedObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var snapshots:[SnapshotFile] = []
    @State private var confirmRestore:SnapshotFile?

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                VStack(alignment:.leading,spacing:2) {
                    Text("Snapshots & Restore History").font(.title2).fontDesign(.serif)
                    Text("Automatic pre-import, pre-level-up, and manual point-in-time archive snapshots.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Create Snapshot Now") {
                    do {
                        _ = try store.createManualSnapshot()
                        snapshots = store.availableSnapshots()
                        store.notify("Saved manual snapshot")
                    } catch {
                        store.error = error.localizedDescription
                    }
                }.buttonStyle(.bordered)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if snapshots.isEmpty {
                CenteredEmptyState("No snapshots yet",systemImage:"clock.arrow.circlepath",description:Text("Click Create Snapshot Now or import/level up to record automatic recovery points."),height:220)
            } else {
                ScrollView {
                    VStack(spacing:8) {
                        ForEach(snapshots) { snap in
                            HStack(spacing:12) {
                                VStack(alignment:.leading,spacing:3) {
                                    HStack(spacing:8) {
                                        Text(snap.kind).font(.callout.weight(.semibold))
                                        Text(snap.date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Text("\(snap.heroCount) character(s): \(snap.heroNames.joined(separator:", "))").font(.caption).foregroundStyle(gold).lineLimit(1)
                                }
                                Spacer()
                                Button("Restore…") { confirmRestore = snap }.buttonStyle(.borderedProminent)
                            }
                            .padding(10)
                            .background(surface,in:RoundedRectangle(cornerRadius:8))
                        }
                    }
                }.frame(maxHeight:320)
            }
        }
        .padding(24).frame(width:580).background(paper).foregroundStyle(ink).tint(accent)
        .onAppear { snapshots = store.availableSnapshots() }
        .alert("Restore this snapshot?",isPresented:Binding(get:{ confirmRestore != nil },set:{ if !$0 { confirmRestore = nil } })) {
            Button("Cancel",role:.cancel) { confirmRestore = nil }
            Button("Restore",role:.destructive) {
                guard let target = confirmRestore else { return }
                confirmRestore = nil
                do {
                    try store.restoreSnapshot(target)
                    snapshots = store.availableSnapshots()
                } catch {
                    store.error = "Snapshot restore failed: \(error.localizedDescription)"
                }
            }
        } message: {
            Text("A fresh safety backup of your current characters will be created first before loading the selected snapshot.")
        }
    }
}

struct PlayStripView: View {
    @ObservedObject var store: Store
    @State private var adjustment:HealthAdjustment?
    @State private var rest = false

    private var heroBinding:Binding<Hero>? {
        guard let idx = store.heroes.firstIndex(where:{ $0.id == (store.selected ?? store.heroes.first?.id) }) else { return nil }
        return $store.heroes[idx]
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if let heroBinding {
                let hero = heroBinding.wrappedValue
                HStack(spacing:10) {
                    Picker("",selection:Binding(get:{ store.selected },set:{ store.selected = $0 })) {
                        ForEach(store.heroes) { h in Text(h.name).tag(Optional(h.id)) }
                    }.labelsHidden().frame(maxWidth:170)
                    Spacer()
                    if let ws = hero.wildShape {
                        Button("Revert \(ws.name)") { heroBinding.wrappedValue.revertWildShape() }
                            .font(.caption2.weight(.semibold))
                            .buttonStyle(.bordered).controlSize(.mini).tint(leaf)
                    }
                    Button { rest = true } label: { Image(systemName:"moon.stars") }
                        .buttonStyle(.bordered).controlSize(.small).help("Rest & recovery")
                }

                if let ws = hero.wildShape {
                    HStack {
                        if ws.keepsCharacterHP == true {
                            Label("\(ws.name) · 2024 Temp \(hero.tempHP)",systemImage:"pawprint.fill").font(.caption.weight(.semibold)).foregroundStyle(leaf)
                        } else {
                            Label("\(ws.name) Form HP \(ws.hp)/\(ws.maxHP)",systemImage:"pawprint.fill").font(.caption.weight(.semibold)).foregroundStyle(leaf)
                        }
                        Spacer()
                        Text("PC HP \(hero.hp)/\(hero.maximumHP)").font(.caption2).foregroundStyle(.secondary)
                    }.padding(.horizontal,8).padding(.vertical,5).background(leaf.opacity(0.12),in:RoundedRectangle(cornerRadius:6))
                }

                HStack(spacing:10) {
                    VStack(alignment:.leading,spacing:3) {
                        HStack(alignment:.firstTextBaseline,spacing:4) {
                            Text("\(hero.hp)").font(.system(size:26,weight:.bold,design:.rounded)).foregroundStyle(healthColor(hero.hp,hero.maximumHP)).monospacedDigit()
                            Text("/ \(hero.maximumHP)").font(.caption).foregroundStyle(.secondary)
                            if hero.tempHP > 0 { Text("+\(hero.tempHP) tmp").font(.caption2.weight(.semibold)).foregroundStyle(sky) }
                        }
                        HealthBar(hp:hero.hp,maximum:hero.maximumHP,height:4)
                    }
                    Spacer()
                    pill("AC","\(hero.armorClass)")
                    Button {
                        store.rollTyped(hero.expression("1d20",bonus:hero.initiative,targets:["initiative","checks","check.1"]),"Initiative",hero:hero,kind:.initiative,ability:1)
                    } label: {
                        pill("INIT",signed(hero.initiative+hero.testPenalty))
                    }.buttonStyle(.plain)
                    pill("SPD","\(hero.movement)")
                }

                HStack(spacing:8) {
                    Button("-Dmg") { adjustment = .damage }.buttonStyle(PageButtonStyle(color:coral)).foregroundStyle(coral)
                    Button("+Heal") { adjustment = .healing }.buttonStyle(PageButtonStyle(color:leaf)).foregroundStyle(leaf)
                    Button("Temp") { adjustment = .temporary }.buttonStyle(PageButtonStyle()).foregroundStyle(sky)
                    Spacer()
                    Button {
                        store.roll("1d20","Quick d20")
                    } label: { Label("d20",systemImage:"die.face.5") }.buttonStyle(.borderedProminent)
                }

                if hero.hasPactMagic {
                    HStack(spacing:6) {
                        Text("Pact Lv \(hero.effectivePactSlotLevel):").font(.caption2.weight(.semibold)).foregroundStyle(gold)
                        Text("\(hero.pactSlotsRemaining)/\(hero.pactSlots ?? 0)").font(.caption.monospacedDigit()).foregroundStyle(gold)
                        Button("-") { heroBinding.wrappedValue.expendPactSlot() }.buttonStyle(.bordered).controlSize(.mini).disabled(hero.pactSlotsRemaining == 0)
                        Button("+") { heroBinding.wrappedValue.restorePactSlot() }.buttonStyle(.bordered).controlSize(.mini).disabled((hero.pactSlotsUsed ?? 0) == 0)
                        Spacer()
                    }
                }

                let favorites = hero.sheetActions.filter { hero.actionIsFavorite($0.ref) }.prefix(4)
                if !favorites.isEmpty {
                    ControlFlowLayout(spacing:6) {
                        ForEach(Array(favorites)) { fav in
                            Button(fav.name) {
                                _ = try? heroBinding.wrappedValue.performAction(fav.ref)
                            }.font(.caption).buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                }

                if let last = store.rolls.first {
                    HStack {
                        Text(last.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Text("\(last.total)").font(.system(size:16,weight:.bold,design:.monospaced)).foregroundStyle(gold)
                    }
                    .padding(.horizontal,10).padding(.vertical,6)
                    .background(surface,in:RoundedRectangle(cornerRadius:6))
                }
            } else {
                Text("Select or create a character to use the Play Strip.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(paper)
        .foregroundStyle(ink)
        .tint(accent)
        .popover(item:$adjustment) { adj in
            if let heroBinding { HealthAmountPopup(hero:heroBinding,adjustment:adj) }
        }
        .sheet(isPresented:$rest) {
            if let heroBinding { RestEditor(hero:heroBinding,store:store) }
        }
    }

    func pill(_ label:String,_ value:String)->some View {
        VStack(spacing:1) {
            Text(label).font(.system(size:8,weight:.bold)).foregroundStyle(.secondary)
            Text(value).font(.system(size:14,weight:.bold,design:.rounded)).monospacedDigit()
        }
        .padding(.horizontal,8).padding(.vertical,4)
        .background(surface,in:RoundedRectangle(cornerRadius:6))
    }
}
