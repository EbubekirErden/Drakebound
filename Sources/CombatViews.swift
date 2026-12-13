import SwiftUI

struct CombatPanel:View {
    @Binding var hero:Hero
    @ObservedObject var store:Store
    var width:CGFloat
    var rest:()->Void
    @State private var query = ""
    @State private var favorites = false
    @State private var category = ActionCategory.all
    @State private var timing:ActionTiming?
    @FocusState private var searching:Bool
    var actions:[SheetAction] {
        hero.sheetActions.filter { action in
            category.includes(action.ref) && (!favorites || hero.actionIsFavorite(action.ref)) &&
            (timing == nil || hero.actionTiming(action.ref) == timing) &&
            CompendiumSearch.matches(name:action.name,summary:action.subtitle,classes:"",source:"",query:query)
        }.sorted { first,second in
            let a = hero.actionIsFavorite(first.ref),b = hero.actionIsFavorite(second.ref)
            return a == b ? first.name.localizedStandardCompare(second.name) == .orderedAscending:a
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            CombatVitals(hero:$hero,store:store,rest:rest)
            CombatStatusRow(hero:$hero,store:store)
            if width >= 560 {
                HStack(alignment:.top,spacing:16) {
                    actionList.frame(maxWidth:.infinity)
                    support.frame(width:width >= 850 ? 280:224)
                }
            } else {
                support
                actionList
            }
        }.onReceive(store.$commandRequest) { request in
            if let request,request.action == .search,store.activeTab == "Combat",!store.showCompendium,store.consume(request) { searching = true }
        }
    }
    @ViewBuilder var support:some View {
        VStack(alignment:.leading,spacing:14) { ConcentrationStatus(hero:$hero,store:store);CombatSaves(hero:$hero,store:store);slots;resources }
    }
    @ViewBuilder var slots:some View {
        if hero.slots.contains(where:{ $0 > 0 }) || hero.hasPactMagic { SpellSlotGrid(hero:$hero,manage:nil) }
    }
    @ViewBuilder var resources:some View {
        if !hero.resourceChoices.isEmpty { CombatResources(hero:$hero) }
    }
    var actionList:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:12) {
                Text("Ready actions · \(actions.count)").font(.system(size:12,weight:.semibold)).fixedSize()
                Spacer(minLength:8)
                PageSearchField(title:"Find an attack, spell or ability",query:$query,focus:$searching).frame(maxWidth:280)
                Button { favorites.toggle() } label: { Image(systemName:favorites ? "star.fill":"star").foregroundStyle(gold) }.buttonStyle(.plain).frame(width:26,height:30).accessibilityLabel("Show favorite combat actions").accessibilityValue(favorites ? "On":"Off").help("Show favorites")
            }
            ControlFlowLayout(spacing:8) {
                PagePicker(title:"Combat actions",selectionTitle:category.rawValue,selection:$category) {
                    ForEach(ActionCategory.allCases,id:\.self) { Text($0 == .creatures ? "Companions":$0.rawValue).tag($0) }
                }
                PagePicker(title:"Action timing",selectionTitle:timing?.rawValue ?? "All timings",selection:$timing) {
                    Text("All timings").tag(Optional<ActionTiming>.none)
                    ForEach(ActionTiming.allCases,id:\.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                if !query.isEmpty || favorites || timing != nil || category != .all {
                    Button("Clear") { query="";favorites=false;timing=nil;category = .all }.buttonStyle(.plain).font(.system(size:12)).foregroundStyle(accent)
                }
            }
            VStack(spacing:0) {
                ForEach([ActionCategory.attacks,.spells,.features,.items,.creatures],id:\.self) { group in
                    let members = actions.filter { group == .creatures ? $0.ref.kind.isCreature:!$0.ref.kind.isCreature && group.includes($0.ref) }
                    if !members.isEmpty {
                        CombatSectionHeading(title:group == .creatures ? "Companions":group.rawValue,count:members.count,color:group == .attacks ? coral:group == .spells ? sky:group == .items ? gold:accent)
                        if group == .spells {
                            ForEach(0...9,id:\.self) { level in
                                let spells = members.filter { action in hero.spells.first(where:{ $0.id == action.ref.sourceID })?.level == level }
                                if !spells.isEmpty {
                                    CombatSectionHeading(title:level == 0 ? "Cantrips":"Level \(level)",count:spells.count,color:sky)
                                    actionRows(spells)
                                }
                            }
                        } else { actionRows(members) }
                    }
                }
                if actions.isEmpty {
                    VStack(spacing:8) {
                        Text(favorites ? "No matching favorites":"No ready actions found").font(.system(size:13,weight:.semibold))
                        Text("Equip weapons, prepare spells, or add a feature with uses or rolls. Clear filters to see everything ready.").font(.system(size:12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }.frame(maxWidth:.infinity).padding(24)
                }
            }.background(surface,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).stroke(ink.opacity(0.07)))
        }
    }
    @ViewBuilder func actionRows(_ members:[SheetAction])->some View {
        ForEach(members) { action in
            CombatActionRow(hero:$hero,store:store,action:action)
            Divider().opacity(0.4).padding(.horizontal,12)
        }
    }

}

struct CombatSectionHeading:View {
    var title:String
    var count:Int
    var color:Color
    var body:some View {
        HStack { Text(title.uppercased()).tracking(1);Text("\(count)").foregroundStyle(.secondary);Spacer() }
            .font(.system(size:10,weight:.semibold)).foregroundStyle(color).padding(.horizontal,12).padding(.top,14).padding(.bottom,8)
    }
}

struct CombatVitals:View {
    @Binding var hero:Hero
    @ObservedObject var store:Store
    var rest:()->Void
    @State private var adjustment:HealthAdjustment?
    @State private var hitDice = false
    @State private var breakdown = false
    @State private var defenses = false
    private var totalDefenses: Int { hero.resistances.count + hero.immunities.count + hero.vulnerabilities.count }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            if let ws = hero.wildShape {
                wildShapeBanner(ws)
            }
            HStack(spacing:16) {
                VStack(alignment:.leading,spacing:6) {
                    HStack(alignment:.firstTextBaseline,spacing:5) {
                        Text("\(hero.hp)").font(.system(size:30,weight:.semibold,design:.rounded)).foregroundStyle(healthColor(hero.hp,hero.maximumHP)).monospacedDigit()
                        Text("/ \(hero.maximumHP) HP").font(.system(size:12)).foregroundStyle(.secondary)
                        Button { breakdown=true } label: { Image(systemName:"questionmark.circle").font(.system(size:12)).foregroundStyle(ink.opacity(0.6)) }.buttonStyle(.plain).accessibilityLabel("Maximum HP breakdown")
                            .popover(isPresented:$breakdown) { Text(hero.maximumHPExplanation).font(.system(size:12)).textSelection(.enabled).padding(16).frame(width:280) }
                    }
                    HealthBar(hp:hero.hp,maximum:hero.maximumHP,height:5)
                }.frame(minWidth:130,maxWidth:.infinity)
                BuffedStatTile(hero:$hero,title:"AC",baseValue:"\(hero.armorClass - hero.activeEffectDelta(for:["ac"]))",value:"\(hero.armorClass)",icon:"shield",targets:["ac"],explanation:hero.armorClassExplanation,compact:true)
                RollChoiceButton(explanation:hero.initiativeExplanation) { mode in
                    store.rollTyped(hero.expression("1d20",bonus:hero.initiative,targets:["initiative","checks","check.1"]),"Initiative",hero:hero,kind:.initiative,ability:1,mode:mode)
                } label: { stat("INIT",signed(hero.initiative+hero.testPenalty),explanation:"Roll initiative") }
                BuffedStatTile(hero:$hero,title:"SPEED",baseValue:"\(hero.movement - hero.activeEffectDelta(for:["speed"]))",value:"\(hero.movement)",icon:"figure.walk",targets:["speed"],explanation:"Movement speed: \(hero.movement) ft",compact:true)
            }
            ActiveEffectsBar(hero:$hero,store:store)
            ControlFlowLayout(spacing:8) {
                Button { adjustment = .damage } label: { Label("Damage",systemImage:"minus") }.buttonStyle(PageButtonStyle(color:coral)).foregroundStyle(coral)
                Button { adjustment = .healing } label: { Label("Heal",systemImage:"plus") }.buttonStyle(PageButtonStyle(color:leaf)).foregroundStyle(leaf)
                Button { adjustment = .temporary } label: { Text("Temp HP · \(hero.tempHP)").monospacedDigit() }.buttonStyle(PageButtonStyle()).foregroundStyle(sky)
                Button { hitDice=true } label: { Label("Hit dice · \(max(0,hero.level-hero.hitDiceUsed))/\(hero.level)",systemImage:"dice") }.buttonStyle(PageButtonStyle())
                    .popover(isPresented:$hitDice) { HitDicePopup(hero:$hero,store:store) }
                Button { defenses=true } label: { Label(totalDefenses > 0 ? "Defenses · \(totalDefenses)" : "Defenses",systemImage:"shield.lefthalf.filled") }.buttonStyle(PageButtonStyle())
                    .popover(isPresented:$defenses) { DefensesPopover(hero:$hero) }
                Button { hero.inspiration.toggle() } label: { Image(systemName:hero.inspiration ? "sparkles":"sparkle").foregroundStyle(hero.inspiration ? gold:.secondary) }.buttonStyle(PageButtonStyle()).accessibilityLabel("Inspiration").accessibilityValue(hero.inspiration ? "Available":"Not available")
                Button("Rest…",action:rest).buttonStyle(PageButtonStyle())
            }
            if totalDefenses > 0 {
                ControlFlowLayout(spacing:6) {
                    ForEach(hero.resistances,id:\.self) { d in defenseTag("Resist", d, color: sky) }
                    ForEach(hero.immunities,id:\.self) { d in defenseTag("Immune", d, color: leaf) }
                    ForEach(hero.vulnerabilities,id:\.self) { d in defenseTag("Vuln", d, color: coral) }
                }
            }
            if hero.hp == 0 || hero.deathSuccesses > 0 || hero.deathFailures > 0 { DeathSaveControl(hero:$hero,store:store) }
        }.padding(14).background(surface,in:RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).stroke(ink.opacity(0.08)))
            .popover(item:$adjustment) { HealthAmountPopup(hero:$hero,adjustment:$0) }
    }
    private func defenseTag(_ kind:String,_ type:String,color:Color) -> some View {
        Button { defenses = true } label: {
            Text("\(kind): \(type)").font(.system(size:10,weight:.medium)).padding(.horizontal,7).padding(.vertical,3)
                .background(color.opacity(0.12),in:Capsule()).foregroundStyle(color)
        }.buttonStyle(.plain)
    }
    func wildShapeBanner(_ ws:WildShapeForm)->some View {
        let keepHP = ws.keepsCharacterHP == true
        return VStack(alignment:.leading,spacing:8) {
            HStack(spacing:10) {
                Image(systemName:"pawprint.fill").foregroundStyle(leaf)
                VStack(alignment:.leading,spacing:1) {
                    HStack(spacing:6) {
                        Text("WILD SHAPE · \(ws.name)").font(.system(size:12,weight:.bold)).foregroundStyle(leaf)
                        if let c = hero.wildShapeCounter {
                            Text("Uses \(c.current)/\(c.maximum)").font(.system(size:10,weight:.semibold)).monospacedDigit()
                                .padding(.horizontal,6).padding(.vertical,1).background(leaf.opacity(0.15),in:Capsule()).foregroundStyle(leaf)
                        }
                    }
                    if keepHP {
                        Text("\(ws.type) · 2024 rules · Keeps PC HP · Temp HP \(hero.tempHP) · AC \(ws.ac) · Speed \(ws.speed) ft").font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Text("\(ws.type) · 2014 Form HP \(ws.hp)/\(ws.maxHP) · AC \(ws.ac) · Speed \(ws.speed) ft").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(keepHP ? "2024 Temp HP" : "2014 Form HP") {
                    hero.wildShape?.keepsCharacterHP = keepHP ? nil : true
                }.buttonStyle(.bordered).controlSize(.mini).help("Switch between 2014 Form HP and 2024 Temp HP Wild Shape rules")
                if !keepHP {
                    Button("-1 HP") { hero.damage(1) }.buttonStyle(.bordered).controlSize(.mini).foregroundStyle(coral)
                    Button("+5 HP") { hero.wildShape?.hp = min(ws.maxHP,ws.hp+5) }.buttonStyle(.bordered).controlSize(.mini).foregroundStyle(leaf)
                }
                Button("Revert form") { hero.revertWildShape() }.buttonStyle(.borderedProminent).controlSize(.mini).tint(leaf)
            }
            if !keepHP {
                HealthBar(hp:ws.hp,maximum:ws.maxHP,height:4)
            }
            if !ws.attacks.isEmpty {
                ControlFlowLayout(spacing:6) {
                    ForEach(ws.attacks) { atk in
                        HStack(spacing:4) {
                            Text(atk.name).font(.caption2.weight(.semibold))
                            Button("Hit \(signed(atk.bonus))") {
                                store.roll("1d20\(signed(atk.bonus))","\(ws.name) · \(atk.name)")
                            }.font(.caption2).buttonStyle(.bordered).controlSize(.mini).tint(sky)
                            Button(atk.damage) {
                                store.roll(atk.damage,"\(ws.name) · \(atk.name) damage")
                            }.font(.caption2.monospaced()).buttonStyle(.bordered).controlSize(.mini).tint(coral)
                        }
                        .padding(.horizontal,6).padding(.vertical,3)
                        .background(paper.opacity(0.6),in:RoundedRectangle(cornerRadius:6))
                    }
                }
            }
        }
        .padding(10)
        .background(leaf.opacity(0.10),in:RoundedRectangle(cornerRadius:8))
        .overlay(RoundedRectangle(cornerRadius:8).stroke(leaf.opacity(0.35)))
    }
    func stat(_ title:String,_ value:String,explanation:String)->some View {
        VStack(spacing:4) {
            Text(title).font(.system(size:9,weight:.semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(size:21,weight:.medium,design:.rounded)).monospacedDigit()
        }.frame(minWidth:55).help(explanation)
    }
}

private struct DefensesPopover: View {
    @Binding var hero: Hero
    @State private var category = 0
    @State private var customType = ""
    @Environment(\.dismiss) private var dismiss
    private var currentList: [String] {
        switch category {
        case 0: return hero.resistances
        case 1: return hero.immunities
        default: return hero.vulnerabilities
        }
    }
    private var activeTint: Color { category == 0 ? sky : category == 1 ? leaf : coral }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack { Text("Damage defenses").font(.headline); Spacer(); Button("Done") { dismiss() } }
            Picker("Defense kind",selection:$category) {
                Text("Resistances (\(hero.resistances.count))").tag(0)
                Text("Immunities (\(hero.immunities.count))").tag(1)
                Text("Vulnerabilities (\(hero.vulnerabilities.count))").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            ControlFlowLayout(spacing:6) {
                ForEach(Hero.standardDamageTypes,id:\.self) { dmg in
                    let active = currentList.contains { $0.caseInsensitiveCompare(dmg) == .orderedSame }
                    Button {
                        toggle(dmg)
                    } label: {
                        Text(dmg).font(.system(size:11,weight:active ? .semibold : .regular))
                            .padding(.horizontal,9).padding(.vertical,5)
                            .background((active ? activeTint : ink).opacity(active ? 0.18 : 0.06),in:RoundedRectangle(cornerRadius:6))
                            .foregroundStyle(active ? activeTint : ink)
                    }.buttonStyle(.plain)
                }
            }
            let customs = currentList.filter { item in !Hero.standardDamageTypes.contains { $0.caseInsensitiveCompare(item) == .orderedSame } }
            if !customs.isEmpty {
                ControlFlowLayout(spacing:6) {
                    ForEach(customs,id:\.self) { custom in
                        Button { toggle(custom) } label: {
                            Label(custom,systemImage:"xmark.circle.fill").font(.system(size:11))
                                .padding(.horizontal,8).padding(.vertical,4)
                                .background(activeTint.opacity(0.16),in:Capsule()).foregroundStyle(activeTint)
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing:8) {
                TextField("Custom (e.g. Nonmagical B/P/S, Spells)",text:$customType).textFieldStyle(.roundedBorder).onSubmit(addCustom)
                Button("Add",action:addCustom).disabled(customType.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }.font(.caption)
        }.padding(18).frame(width:390).tint(activeTint)
    }
    private func addCustom() {
        let clean = customType.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 60 else { return }
        if !currentList.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
            setList(currentList + [clean])
        }
        customType = ""
    }
    private func toggle(_ type:String) {
        var list = currentList
        if let idx = list.firstIndex(where: { $0.caseInsensitiveCompare(type) == .orderedSame }) {
            list.remove(at: idx)
        } else {
            list.append(type)
        }
        setList(list)
    }
    private func setList(_ list:[String]) {
        let value = list.isEmpty ? nil : list
        switch category {
        case 0: hero.damageResistances = value
        case 1: hero.damageImmunities = value
        default: hero.damageVulnerabilities = value
        }
    }
}

private struct CombatSpellcastingStats:View {
    var hero:Hero
    @ObservedObject var store:Store
    var ability:Int
    private var caster:Hero {
        var value = hero
        value.castingAbility = ability
        return value
    }
    var body:some View {
        HStack(spacing:12) {
            Label("Spellcasting · "+String(abilities[ability].prefix(3)).uppercased(),systemImage:"sparkles")
                .font(.system(size:11,weight:.medium)).foregroundStyle(sky)
            Text("Save DC \(caster.spellDC)").help(caster.spellDCExplanation)
                .accessibilityLabel(abilities[ability]+" spell save DC \(caster.spellDC)")
            RollChoiceButton(explanation:caster.spellAttackExplanation) { mode in
                store.rollSpellAttack(hero:hero,ability:ability,mode:mode)
            } label: {
                Text("Attack "+signed(caster.spellAttack+caster.testPenalty))
                    .foregroundStyle(sky).padding(.horizontal,7).padding(.vertical,3)
                    .background(sky.opacity(0.08),in:RoundedRectangle(cornerRadius:5))
            }.accessibilityLabel(abilities[ability]+" spell attack bonus "+signed(caster.spellAttack+caster.testPenalty))
        }.font(.system(size:12,weight:.semibold)).monospacedDigit()
            .padding(.horizontal,12).padding(.vertical,7)
            .background(surface,in:RoundedRectangle(cornerRadius:8))
    }
}

struct CombatStatusRow:View {
    @Binding var hero:Hero
    @ObservedObject var store:Store
    @State private var manage = false
    private var castingAbilities:[Int] {
        Set([hero.castingAbility]+hero.spells.compactMap(\.castingAbility)).filter { abilities.indices.contains($0) }.sorted()
    }
    var body:some View {
        ControlFlowLayout(spacing:8) {
            if hero.slots.contains(where:{ $0 > 0 }) || !hero.spells.isEmpty {
                ForEach(castingAbilities,id:\.self) { ability in
                    CombatSpellcastingStats(hero:hero,store:store,ability:ability)
                }
            }
            Button { manage=true } label: { Label("Conditions",systemImage:"waveform.path.ecg") }.buttonStyle(.plain).font(.system(size:12,weight:.medium)).foregroundStyle(accent)
            if hero.conditions.isEmpty && (hero.exhaustionLevel ?? 0) == 0 { Text("None active").font(.system(size:11)).foregroundStyle(.secondary) }
            ForEach(hero.conditions,id:\.self) { name in
                Button { hero.conditions.removeAll { $0 == name } } label: { Label(name,systemImage:"xmark").font(.system(size:11)).padding(.horizontal,8).padding(.vertical,5).background(coral.opacity(0.1),in:Capsule()) }.buttonStyle(.plain).foregroundStyle(coral).help("Remove "+name)
            }
            PagePicker(title:"Exhaustion level",selectionTitle:"Exhaustion · \(hero.exhaustionLevel ?? 0)",selection:Binding(get:{ hero.exhaustionLevel ?? 0 },set:{ hero.exhaustionLevel=$0 })) {
                ForEach(0...6,id:\.self) { Text($0 == 0 ? "None":"Level \($0)").tag($0) }
            }
        }.padding(.horizontal,3).sheet(isPresented:$manage) { ConditionsEditor(hero:$hero) }
    }
}

struct CombatResources:View {
    @Binding var hero:Hero
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("RESOURCES").font(.system(size:10,weight:.semibold)).tracking(1).foregroundStyle(gold)
            ForEach(hero.resourceChoices) { choice in
                HStack(spacing:10) {
                    Text(choice.counter.name).font(.system(size:12)).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:4)
                    Text("\(choice.counter.current)/\(choice.counter.maximum)").font(.system(size:12,weight:.semibold,design:.rounded)).monospacedDigit()
                    Button { change(choice,-1) } label: { Image(systemName:"minus") }.disabled(choice.counter.current == 0).accessibilityLabel("Spend "+choice.counter.name)
                    Button { change(choice,1) } label: { Image(systemName:"plus") }.disabled(choice.counter.current >= choice.counter.maximum).accessibilityLabel("Restore "+choice.counter.name)
                }.buttonStyle(.plain).padding(.vertical,5)
            }
        }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:10)).overlay(RoundedRectangle(cornerRadius:10).stroke(ink.opacity(0.07)))
    }
    func change(_ choice:ResourceChoice,_ amount:Int) {
        guard var counter = hero.resource(choice.ref) else { return }
        counter.current = min(counter.maximum,max(0,counter.current+amount));hero.setResource(choice.ref,counter)
    }
}

struct CombatSaves: View {
    @Binding var hero:Hero
    @ObservedObject var store:Store
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("SAVING THROWS").font(.system(size:10,weight:.semibold)).tracking(1).foregroundStyle(sky)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:3),spacing:6) {
                ForEach(0..<6,id:\.self) { index in
                    RollChoiceButton(explanation:hero.saveExplanation(index)) { mode in
                        store.rollTyped(hero.expression("1d20",bonus:hero.saveBonus(index),targets:["saves","save.\(index)"]),abilities[index]+" saving throw",hero:hero,kind:.save,ability:index,mode:mode)
                    } label: {
                        VStack(spacing:4) {
                            Text(String(abilities[index].prefix(3)).uppercased()).font(.system(size:9,weight:.medium))
                            Text(signed(hero.saveBonus(index)+hero.testPenalty)).font(.system(size:15,weight:.semibold,design:.rounded)).monospacedDigit()
                        }.frame(maxWidth:.infinity).padding(.vertical,8).background(sky.opacity(0.07),in:RoundedRectangle(cornerRadius:6))
                    }.accessibilityLabel(abilities[index]+" saving throw "+signed(hero.saveBonus(index)+hero.testPenalty))
                }
            }
        }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:10))
    }
}
