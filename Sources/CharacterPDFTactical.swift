import AppKit
import CoreGraphics
import PDFKit

// MARK: - Tactical Hero & Spell Extraction Helpers

struct TacticalArmorRow {
    var acValue:String
    var label:String
    var detail:String
}

struct TacticalProficiencies {
    var armorKinds:Set<String> // "light", "medium", "heavy", "shield"
    var simpleWeapons:Bool
    var martialWeapons:Bool
    var otherWeapons:[String]
    var languages:[String]
    var tools:[String]
}

struct TacticalFeatureBlock {
    var title:String
    var body:String
}

extension Hero {
    var pdfClassLevelDisplay:String {
        let classes = progressionClasses
        if classes.count > 1 {
            return classes.map { "\($0.level) \($0.name)" }.joined(separator:" / ")
        }
        return "\(level) \(characterClass)"
    }

    var pdfSensesSummary:String {
        var found:[String] = []
        var seen = Set<String>()
        let keywords = ["darkvision","blindsight","tremorsense","truesight"]
        func consider(_ text:String) {
            for raw in text.components(separatedBy:.newlines) {
                let line = raw.trimmingCharacters(in:.whitespacesAndNewlines)
                let lower = line.lowercased()
                guard !line.isEmpty,keywords.contains(where:{ lower.contains($0) }) else { continue }
                if let match = line.range(of:#"(?i)(darkvision|blindsight|tremorsense|truesight)\s*(?:out to\s*)?\d+\s*(?:ft|feet)\.?"#,options:.regularExpression) {
                    let snippet = String(line[match]).replacingOccurrences(of:"out to ",with:"",options:.caseInsensitive)
                    let key = snippet.lowercased()
                    if seen.insert(key).inserted { found.append(snippet) }
                } else if line.count <= 48 && seen.insert(lower).inserted {
                    found.append(line)
                }
            }
        }
        for fact in (ancestryFacts ?? []) + (backgroundFacts ?? []) {
            if fact.name.lowercased().contains("sense") || fact.name.lowercased().contains("vision") || fact.readable.lowercased().contains("vision") {
                consider(fact.readable)
            }
        }
        for feat in featureEntries ?? [] { consider(feat.name + " " + feat.text) }
        if !features.isEmpty { consider(features) }
        return found.isEmpty ? "Normal vision" : found.joined(separator:", ")
    }

    var pdfArmorBreakdown:(rows:[TacticalArmorRow],equippedKind:EquipmentKind?,hasShield:Bool) {
        let equippedItems = items.filter { $0.equipped && $0.quantity > 0 && (!($0.requiresAttunement ?? false) || ($0.attuned ?? false)) }
        let armors = equippedItems.filter { $0.armorBase != nil }
        let bestArmor = armors.max { lhs,rhs in
            let lAC = (lhs.armorBase ?? 10) + ((lhs.armorAddsDexterity ?? false) ? min(modifier(1),lhs.armorDexterityCap ?? 20) : 0)
            let rAC = (rhs.armorBase ?? 10) + ((rhs.armorAddsDexterity ?? false) ? min(modifier(1),rhs.armorDexterityCap ?? 20) : 0)
            return lAC < rAC
        }
        let shields = equippedItems.filter {
            $0.equipmentKind == .shield || ($0.name.lowercased().contains("shield") && ($0.bonuses ?? []).contains(where:{ $0.target == "ac" && $0.enabled }))
        }
        let shieldBonus = shields.flatMap { $0.bonuses ?? [] }.filter { $0.target == "ac" && $0.enabled }.reduce(0) { $0 + $1.amount }
        let shieldNames = shields.map(\.name).joined(separator:", ")
        let totalACBonus = flat(["ac"])
        let miscBonus = totalACBonus - shieldBonus

        var rows:[TacticalArmorRow] = []
        if let armor = bestArmor {
            let base = armor.armorBase ?? 10
            let dexCap = armor.armorDexterityCap ?? 20
            let dexVal = (armor.armorAddsDexterity ?? false) ? min(modifier(1),dexCap) : 0
            rows.append(TacticalArmorRow(acValue:"\(base)",label:"Armor",detail:armor.name))
            rows.append(TacticalArmorRow(acValue:shieldBonus != 0 || !shields.isEmpty ? "\(shieldBonus)" : "",label:"Shield",detail:shieldNames))
            rows.append(TacticalArmorRow(acValue:dexVal != 0 ? "\(dexVal)" : "",label:"Dex",detail:(armor.armorAddsDexterity ?? false) ? (dexCap < 20 ? "Max +\(dexCap)" : "Full Dex") : "No Dex"))
        } else {
            rows.append(TacticalArmorRow(acValue:"\(ac)",label:"Base",detail:"Unarmored / Manual AC"))
            rows.append(TacticalArmorRow(acValue:shieldBonus != 0 || !shields.isEmpty ? "\(shieldBonus)" : "",label:"Shield",detail:shieldNames))
            rows.append(TacticalArmorRow(acValue:"",label:"Dex",detail:"Included in base"))
        }
        if miscBonus != 0 {
            rows.append(TacticalArmorRow(acValue:signed(miscBonus),label:"Magic",detail:"Active AC bonuses"))
        } else {
            rows.append(TacticalArmorRow(acValue:"",label:"Magic",detail:""))
        }
        rows.append(TacticalArmorRow(acValue:"",label:"Misc",detail:""))
        return (rows,bestArmor?.equipmentKind,!shields.isEmpty)
    }

    var pdfProficiencyGroups:TacticalProficiencies {
        var armorKinds = Set<String>()
        var simpleWeapons = false
        var martialWeapons = false
        var otherWeapons:[String] = []
        var languages:[String] = []
        var tools:[String] = []
        var seenLang = Set<String>()
        var seenTool = Set<String>()
        var seenWeapon = Set<String>()

        for grant in allTraining {
            let t = grant.target
            if t == "armor.light" { armorKinds.insert("light") }
            else if t == "armor.medium" { armorKinds.insert("medium") }
            else if t == "armor.heavy" { armorKinds.insert("heavy") }
            else if t == "armor.shield" { armorKinds.insert("shield") }
            else if t == "weapon.simple" { simpleWeapons = true }
            else if t == "weapon.martial" { martialWeapons = true }
            else if t.hasPrefix("weapon.") {
                let w = trainingTargetName(t)
                if seenWeapon.insert(w.lowercased()).inserted { otherWeapons.append(w) }
            } else if !t.hasPrefix("skill.") && !t.hasPrefix("save.") {
                let name = trainingTargetName(t)
                let lower = name.lowercased()
                if lower.contains("language") {
                    if seenLang.insert(lower).inserted { languages.append(name) }
                } else if seenTool.insert(lower).inserted {
                    tools.append(name)
                }
            }
        }

        func splitList(_ raw:String) -> [String] {
            raw.components(separatedBy:CharacterSet(charactersIn:",;\n"))
                .map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }

        for fact in (ancestryFacts ?? []) + (backgroundFacts ?? []) {
            let key = fact.name.lowercased()
            if key.contains("language") {
                for entry in splitList(fact.readable) where seenLang.insert(entry.lowercased()).inserted { languages.append(entry) }
            } else if key.contains("tool") || key.contains("proficiency") {
                for entry in splitList(fact.readable) {
                    let lower = entry.lowercased()
                    if lower.contains("light armor") { armorKinds.insert("light") }
                    else if lower.contains("medium armor") { armorKinds.insert("medium") }
                    else if lower.contains("heavy armor") { armorKinds.insert("heavy") }
                    else if lower.contains("shield") { armorKinds.insert("shield") }
                    else if lower.contains("simple weapon") { simpleWeapons = true }
                    else if lower.contains("martial weapon") { martialWeapons = true }
                    else if seenTool.insert(lower).inserted { tools.append(entry) }
                }
            }
        }

        for feature in featureEntries ?? [] {
            let lower = feature.name.lowercased()
            if lower.contains("language") {
                for entry in splitList(feature.text) {
                    let cleaned = entry.replacingOccurrences(of:#"^(?i)languages?\s*:\s*"#,with:"",options:.regularExpression).trimmingCharacters(in:.whitespacesAndNewlines)
                    if !cleaned.isEmpty && cleaned.count <= 42 && seenLang.insert(cleaned.lowercased()).inserted { languages.append(cleaned) }
                }
            }
        }

        return TacticalProficiencies(
            armorKinds:armorKinds,
            simpleWeapons:simpleWeapons,
            martialWeapons:martialWeapons,
            otherWeapons:otherWeapons,
            languages:languages,
            tools:tools
        )
    }

    var pdfCombatActionColumns:(actions:[String],bonus:[String],reactions:[String]) {
        var acts:[String] = []
        var bonus:[String] = []
        var reacts:[String] = []
        var seenA = Set<String>(), seenB = Set<String>(), seenR = Set<String>()

        func push(_ title:String,timing:ActionTiming) {
            let clean = title.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            let key = clean.lowercased()
            switch timing {
            case .action:
                if seenA.insert(key).inserted { acts.append(clean) }
            case .bonusAction:
                if seenB.insert(key).inserted { bonus.append(clean) }
            case .reaction:
                if seenR.insert(key).inserted { reacts.append(clean) }
            case .legendaryAction,.other:
                break
            }
        }

        for feature in featureEntries ?? [] where feature.timing != nil || feature.counter != nil || feature.resourceCost != nil || !(feature.rolls ?? []).isEmpty {
            let name = feature.name.replacingOccurrences(of:"^Level [0-9]+: ",with:"",options:.regularExpression)
            if let t = feature.timing {
                push(name,timing:t)
            } else {
                let lower = feature.text.lowercased()
                if lower.contains("as a bonus action") { push(name,timing:.bonusAction) }
                else if lower.contains("as a reaction") { push(name,timing:.reaction) }
                else if lower.contains("as an action") { push(name,timing:.action) }
            }
        }
        for spell in spells where spell.prepared || spell.level == 0 {
            let t = ActionTiming.castingTime(spell.time)
            if t == .bonusAction || t == .reaction {
                push(spell.name,timing:t)
            }
        }
        for item in items where item.quantity > 0 && item.timing != nil {
            push(item.name,timing:item.timing!)
        }
        for creature in creatures ?? [] where creature.isActive {
            for cAttack in creature.attacks {
                push("\(creature.name): \(cAttack.name)",timing:cAttack.timing ?? .action)
            }
        }
        if canWildShape && !seenA.contains("wild shape") && !seenB.contains("wild shape") {
            push(wildShape == nil ? "Wild Shape (start)" : "Wild Shape (revert)",timing:edition == "2024" ? .bonusAction : .action)
        }
        return (acts,bonus,reacts)
    }

    var pdfGroupedFeatures:(classAndFeats:[TacticalFeatureBlock],background:[TacticalFeatureBlock],ancestry:[TacticalFeatureBlock]) {
        let omit:Set<String> = [
            "description","languages","languages & training","specialty",
            "suggested characteristics","multiclass features","expanding and replacing a spellbook",
            "ability score improvement"
        ]
        var classBlocks:[TacticalFeatureBlock] = []
        var bgBlocks:[TacticalFeatureBlock] = []
        var ancBlocks:[TacticalFeatureBlock] = []
        var seen = Set<String>()

        func normalizeBody(_ raw:String) -> String {
            raw.components(separatedBy:.newlines)
                .map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator:" ")
        }

        if (featureEntries ?? []).isEmpty {
            for para in features.components(separatedBy:"\n\n") {
                let lines = para.components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }
                guard let first = lines.first else { continue }
                let body = lines.dropFirst().joined(separator:" ")
                classBlocks.append(TacticalFeatureBlock(title:first,body:body))
            }
            return (classBlocks,bgBlocks,ancBlocks)
        }

        for feat in featureEntries ?? [] {
            let cleanTitle = feat.name.replacingOccurrences(of:"^Level [0-9]+: ",with:"",options:.regularExpression).trimmingCharacters(in:.whitespacesAndNewlines)
            let lower = cleanTitle.lowercased()
            guard !cleanTitle.isEmpty,!omit.contains(lower),!lower.hasPrefix("becoming a "),!lower.hasPrefix("multiclass "),!lower.hasPrefix("optional rule:") else { continue }
            guard seen.insert(lower).inserted else { continue }
            let sourceSuffix = (feat.source ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            let title = sourceSuffix.isEmpty ? cleanTitle : "\(cleanTitle) (\(sourceSuffix))"
            let block = TacticalFeatureBlock(title:title,body:normalizeBody(feat.text))
            switch feat.category ?? .classFeature {
            case .background: bgBlocks.append(block)
            case .ancestry: ancBlocks.append(block)
            case .classFeature,.feat,.other: classBlocks.append(block)
            }
        }
        return (classBlocks,bgBlocks,ancBlocks)
    }

    func pdfAttackRange(_ attack:Attack) -> String {
        if let item = linkedEquipment(attack),let r = item.weaponProfile?.range,!r.isEmpty {
            return r
        }
        if let desc = attack.description {
            if let m = desc.range(of:#"(?i)range\s*[:=]?\s*([0-9]+(?:/[0-9]+)?\s*(?:ft|feet)?)"#,options:.regularExpression) {
                return String(desc[m]).replacingOccurrences(of:#"(?i)range\s*[:=]?\s*"#,with:"",options:.regularExpression)
            }
        }
        if attack.isSpell == true,let sp = spells.first(where:{ $0.name.caseInsensitiveCompare(attack.name) == .orderedSame }) {
            return sp.pdfRangeAbbrev
        }
        return "Melee"
    }

    func pdfAttackNotes(_ attack:Attack) -> String {
        if let desc = attack.description?.trimmingCharacters(in:.whitespacesAndNewlines),!desc.isEmpty {
            return desc.replacingOccurrences(of:"\n",with:" · ")
        }
        if let item = linkedEquipment(attack),!item.notes.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            return item.notes.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:"\n",with:" · ")
        }
        if attack.isSpell == true,let sp = spells.first(where:{ $0.name.caseInsensitiveCompare(attack.name) == .orderedSame }) {
            return sp.pdfShortSummary
        }
        return ""
    }
}

extension Spell {
    var pdfShortSummary:String {
        let cleaned = text
            .replacingOccurrences(of:"\r",with:"")
            .components(separatedBy:.newlines)
            .map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator:" ")
        guard !cleaned.isEmpty else { return "" }
        if cleaned.count <= 110 { return cleaned }
        let idx = cleaned.index(cleaned.startIndex,offsetBy:107)
        if let space = cleaned[..<idx].lastIndex(of:" ") {
            return String(cleaned[..<space]) + "…"
        }
        return String(cleaned[..<idx]) + "…"
    }

    var pdfSaveCode:String {
        let lower = text.lowercased()
        let checks:[(String,String)] = [
            ("strength saving throw","Str"),("str saving throw","Str"),("str save","Str"),
            ("dexterity saving throw","Dex"),("dex saving throw","Dex"),("dex save","Dex"),
            ("constitution saving throw","Con"),("con saving throw","Con"),("con save","Con"),
            ("intelligence saving throw","Int"),("int saving throw","Int"),("int save","Int"),
            ("wisdom saving throw","Wis"),("wis saving throw","Wis"),("wis save","Wis"),
            ("charisma saving throw","Cha"),("cha saving throw","Cha"),("cha save","Cha")
        ]
        for (needle,code) in checks where lower.contains(needle) { return code }
        return "—"
    }

    var pdfSchoolAbbrev:String {
        let s = school.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        if s.hasPrefix("abj") { return "Abjur" }
        if s.hasPrefix("con") { return "Conj" }
        if s.hasPrefix("div") { return "Div" }
        if s.hasPrefix("enc") { return "Ench" }
        if s.hasPrefix("evo") { return "Evoc" }
        if s.hasPrefix("ill") { return "Illus" }
        if s.hasPrefix("nec") { return "Necro" }
        if s.hasPrefix("tra") { return "Trans" }
        return String(school.prefix(5))
    }

    var pdfTimeAbbrev:String {
        let t = time.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        if t.contains("bonus") { return "1 bns" }
        if t.contains("reaction") { return "1 rea" }
        if t == "1 action" || t == "action" { return "1 a" }
        if t.hasPrefix("1 minute") { return "1 min" }
        if t.hasPrefix("10 minutes") { return "10 min" }
        if t.hasPrefix("1 hour") { return "1 h" }
        if t.hasPrefix("8 hours") { return "8 h" }
        if t.hasPrefix("12 hours") { return "12 h" }
        if t.hasPrefix("24 hours") { return "24 h" }
        return time.replacingOccurrences(of:"minutes",with:"min").replacingOccurrences(of:"minute",with:"min").replacingOccurrences(of:"hours",with:"h").replacingOccurrences(of:"hour",with:"h")
    }

    var pdfRangeAbbrev:String {
        let r = range.trimmingCharacters(in:.whitespacesAndNewlines)
        if r.isEmpty { return "—" }
        return r
            .replacingOccurrences(of:"Self (",with:"S:")
            .replacingOccurrences(of:")",with:"")
            .replacingOccurrences(of:" feet",with:" ft",options:.caseInsensitive)
            .replacingOccurrences(of:" foot",with:" ft",options:.caseInsensitive)
            .replacingOccurrences(of:"-foot",with:"-ft",options:.caseInsensitive)
            .replacingOccurrences(of:"radius",with:"rad",options:.caseInsensitive)
    }

    var pdfCompAbbrev:String {
        let parsed = SpellComponents(components)
        var codes:[String] = []
        if parsed.contains("V") { codes.append("V") }
        if parsed.contains("S") { codes.append("S") }
        if parsed.contains("M") {
            let mat = parsed.material.lowercased()
            let costly = mat.contains("gp") || mat.contains("sp") || mat.contains("cp") || mat.contains("worth") || mat.contains("consume")
            codes.append(costly ? "M†" : "M")
        }
        return codes.isEmpty ? components : codes.joined(separator:",")
    }

    var pdfDurationAbbrev:String {
        var d = duration.trimmingCharacters(in:.whitespacesAndNewlines)
        if d.lowercased() == "instantaneous" { return "Instant." }
        let isConc = d.lowercased().hasPrefix("concentration")
        if isConc {
            d = d.replacingOccurrences(of:#"(?i)^concentration,\s*(?:up to\s*)?"#,with:"",options:.regularExpression)
        }
        d = d
            .replacingOccurrences(of:"minutes",with:"min",options:.caseInsensitive)
            .replacingOccurrences(of:"minute",with:"min",options:.caseInsensitive)
            .replacingOccurrences(of:"hours",with:"h",options:.caseInsensitive)
            .replacingOccurrences(of:"hour",with:"h",options:.caseInsensitive)
            .replacingOccurrences(of:"rounds",with:"rnd",options:.caseInsensitive)
            .replacingOccurrences(of:"round",with:"rnd",options:.caseInsensitive)
            .replacingOccurrences(of:"days",with:"d",options:.caseInsensitive)
            .replacingOccurrences(of:"day",with:"d",options:.caseInsensitive)
            .replacingOccurrences(of:"Until dispelled",with:"Dispel",options:.caseInsensitive)
        return isConc ? "Conc, \(d)" : d
    }
}

// MARK: - Tactical Sheet Primitives

extension PDFSheetWriter {
    var zebraFill:NSColor { NSColor(calibratedWhite:0.925,alpha:1) }
    var subtleRule:NSColor { NSColor(calibratedWhite:0.84,alpha:1) }

    func drawZebraRow(_ rect:CGRect,shaded:Bool,radius:CGFloat = 1.5) {
        guard shaded else { return }
        zebraFill.setFill()
        NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius).fill()
    }

    func drawMicroHeader(_ text:String,in rect:CGRect,align:NSTextAlignment = .left) {
        drawClassicText(text.uppercased(),in:rect,size:5.0,weight:.bold,align:align,color:classicMuted,singleLine:true)
    }

    func drawCheckboxSquare(center:NSPoint,side:CGFloat,checked:Bool,fieldName:String? = nil) {
        let box = CGRect(x:center.x - side/2,y:center.y - side/2,width:side,height:side)
        NSColor.white.setFill(); NSBezierPath(roundedRect:box,xRadius:1.2,yRadius:1.2).fill()
        classicLine.setStroke()
        let border = NSBezierPath(roundedRect:box,xRadius:1.2,yRadius:1.2)
        border.lineWidth = 0.7; border.stroke()
        if let fieldName,fillable {
            formFields.append(PDFFormFieldSpec(
                pageIndex:max(0,page - 1),
                name:fieldName,
                rect:CGRect(x:center.x - max(8,side)/2,y:center.y - max(8,side)/2,width:max(8,side),height:max(8,side)),
                kind:.checkBox(checked:checked)
            ))
        } else if checked {
            drawClassicText("✓",in:box.insetBy(dx:-1,dy:-1),size:side+1,weight:.bold,align:.center,singleLine:true)
        }
    }

    func drawTacticalBanner(leftTitle:String,leftSubtitle:String,leftFieldName:String,topFields:[(String,String,String)],bottomFields:[(String,String,String)],topY:CGFloat) -> CGFloat {
        let m:CGFloat = 22
        let fullW = size.width - 2*m
        let bannerH:CGFloat = 56
        let leftW = fullW * 0.36
        let rightW = fullW - leftW - 6
        let rx = m + leftW + 6

        drawClassicText("DRAKEBOUND",in:CGRect(x:m+4,y:topY,width:leftW-8,height:11),size:7.0,weight:.bold,serif:true,align:.center,color:classicInk,singleLine:true)
        let ribbon = CGRect(x:m,y:topY+12,width:leftW,height:32)
        drawClassicFrame(ribbon,fill:.white,cut:5,lineWidth:1.1,double:true)
        drawFieldText(leftTitle,fieldName:leftFieldName,in:ribbon.insetBy(dx:8,dy:3),size:13,weight:.bold,serif:true,align:.center,singleLine:true)
        drawClassicText(leftSubtitle.uppercased(),in:CGRect(x:m+8,y:topY+46,width:leftW-16,height:9),size:5.5,weight:.bold,align:.center,color:classicMuted,singleLine:true)

        let metaRect = CGRect(x:rx,y:topY+2,width:rightW,height:bannerH-4)
        drawClassicFrame(metaRect,fill:.white,cut:5,lineWidth:1.0,double:true)
        let rowH = (metaRect.height - 6)/2
        for (rowIdx,rowFields) in [topFields,bottomFields].enumerated() {
            let count = max(1,rowFields.count)
            let colW = (metaRect.width - 14)/CGFloat(count)
            let fy = metaRect.minY + 3 + CGFloat(rowIdx)*rowH
            for (colIdx,field) in rowFields.enumerated() {
                let fx = metaRect.minX + 7 + CGFloat(colIdx)*colW
                drawFieldText(field.1,fieldName:field.2,in:CGRect(x:fx+1,y:fy+1,width:colW-6,height:rowH-10),size:7.6,weight:.medium,singleLine:true)
                let rule = NSBezierPath(); rule.lineWidth = 0.45; classicRule.setStroke()
                rule.move(to:NSPoint(x:fx+1,y:fy+rowH-8.5)); rule.line(to:NSPoint(x:fx+colW-5,y:fy+rowH-8.5)); rule.stroke()
                drawMicroHeader(field.0,in:CGRect(x:fx+1,y:fy+rowH-8,width:colW-6,height:7.5))
            }
        }
        return topY + bannerH + 6
    }

    func drawCompactAbilityShield(_ rect:CGRect,code:String,modifierText:String,score:Int,fieldPrefix:String) {
        let cardRect = CGRect(x:rect.minX,y:rect.minY,width:rect.width,height:rect.height-6)
        drawClassicFrame(cardRect,fill:.white,cut:4.5,lineWidth:0.9)
        drawClassicText(code.uppercased(),in:CGRect(x:cardRect.minX+2,y:cardRect.minY+2.5,width:cardRect.width-4,height:8),size:4.8,weight:.bold,align:.center,singleLine:true)
        drawFieldText(modifierText,fieldName:"\(fieldPrefix)mod",in:CGRect(x:cardRect.minX+2,y:cardRect.minY+9,width:cardRect.width-4,height:cardRect.height-18),size:13.0,weight:.bold,align:.center,singleLine:true)
        let pillW = min(cardRect.width*0.72,30.0), pillH:CGFloat = 13.5
        let pillRect = CGRect(x:cardRect.midX-pillW/2,y:rect.maxY-pillH,width:pillW,height:pillH)
        let pill = NSBezierPath(roundedRect:pillRect,xRadius:pillH/2,yRadius:pillH/2)
        NSColor.white.setFill(); pill.fill()
        classicLine.setStroke(); pill.lineWidth = 0.85; pill.stroke()
        drawFieldText("\(score)",fieldName:fieldPrefix,in:pillRect.insetBy(dx:2,dy:0.5),size:7.6,weight:.semibold,align:.center,singleLine:true)
    }

    // MARK: - Tactical Page 1: Combat & Core Stats

    func tacticalPage1(_ hero:Hero) {
        beginPage("CHARACTER SHEET",runningHeader:false)
        let m:CGFloat = 22
        let fullW = size.width - 2*m
        let contentTop = drawTacticalBanner(
            leftTitle:hero.name,
            leftSubtitle:"Character Name",
            leftFieldName:"CharacterName",
            topFields:[
                ("Level & Class",hero.pdfClassLevelDisplay,"ClassLevel"),
                ("Player Name",hero.playerName ?? "","PlayerName")
            ],
            bottomFields:[
                ("Background",hero.background,"Background"),
                ("Race / Ancestry",hero.ancestry,"Race"),
                ("Experience",hero.experiencePoints ?? "","ExperiencePoints"),
                ("Alignment",hero.alignment,"Alignment")
            ],
            topY:18
        )
        let endY = size.height - 24
        let bodyH = endY - contentTop
        let colGap:CGFloat = 7
        let leftColW = fullW * 0.335
        let rightAreaX = m + leftColW + colGap
        let rightAreaW = fullW - leftColW - colGap

        // --- LEFT COLUMN: Abilities + Saves/Resistances + Skills + Passive/Senses + Consumables ---
        let ammoH:CGFloat = 62
        let sensesH:CGFloat = 52
        let passiveH:CGFloat = 21
        let upperLeftH = bodyH - ammoH - sensesH - passiveH - 15
        let abilW:CGFloat = 46
        let abilGap:CGFloat = 4
        let skillColX = m + abilW + 5
        let skillColW = leftColW - abilW - 5

        let abilTray = CGRect(x:m,y:contentTop,width:abilW,height:upperLeftH)
        classicTray.setFill(); NSBezierPath(roundedRect:abilTray,xRadius:5,yRadius:5).fill()
        let abilCardH = (upperLeftH - 8 - 5*abilGap)/6
        let codes = ["STR","DEX","CON","INT","WIS","CHA"]
        for i in 0..<6 {
            let cy = abilTray.minY + 4 + CGFloat(i)*(abilCardH + abilGap)
            drawCompactAbilityShield(CGRect(x:m+3,y:cy,width:abilW-6,height:abilCardH),code:codes[i],modifierText:signed(hero.modifier(i)),score:hero.effectiveScore(i),fieldPrefix:codes[i])
        }

        // Saving Throws + Resistances
        let savesH:CGFloat = 104
        let savesBox = CGRect(x:skillColX,y:contentTop,width:skillColW,height:savesH)
        drawClassicFrame(savesBox,fill:.white,cut:4.5,lineWidth:0.9)
        let saveHalfW = (savesBox.width - 10)/2
        let saveRowH:CGFloat = 12.2
        for i in 0..<6 {
            let col = i / 3
            let row = i % 3
            let sx = savesBox.minX + 5 + CGFloat(col)*saveHalfW
            let sy = savesBox.minY + 4 + CGFloat(row)*saveRowH
            drawFieldCheck(fieldName:"CheckSave"+codes[i],center:NSPoint(x:sx+4,y:sy+saveRowH/2),radius:2.7,rank:hero.isSaveProficient(i) ? 1:0)
            drawFieldText(signed(hero.saveBonus(i)+hero.testPenalty),fieldName:"Save"+codes[i],in:CGRect(x:sx+9,y:sy,width:16,height:saveRowH),size:6.6,weight:.semibold,align:.center,singleLine:true)
            let u = NSBezierPath(); u.lineWidth = 0.4; classicRule.setStroke()
            u.move(to:NSPoint(x:sx+10,y:sy+saveRowH-1)); u.line(to:NSPoint(x:sx+24,y:sy+saveRowH-1)); u.stroke()
            drawClassicText(codes[i],in:CGRect(x:sx+26,y:sy,width:saveHalfW-27,height:saveRowH),size:6.5,weight:.medium,singleLine:true)
        }
        let resTop = savesBox.minY + 4 + 3*saveRowH + 3
        drawMicroHeader("Resistances / Immunities",in:CGRect(x:savesBox.minX+6,y:resTop,width:savesBox.width-12,height:8))
        let resEntries:[String] = hero.resistances + hero.immunities.map { $0 + " (Imm)" } + hero.vulnerabilities.map { $0 + " (Vuln)" }
        let resRowH:CGFloat = 11.2
        for r in 0..<3 {
            let ry = resTop + 8.5 + CGFloat(r)*resRowH
            let rowRect = CGRect(x:savesBox.minX+5,y:ry,width:savesBox.width-10,height:resRowH-1)
            drawZebraRow(rowRect,shaded:r % 2 == 0)
            let val = r < resEntries.count ? (r == 2 && resEntries.count > 3 ? resEntries.dropFirst(2).joined(separator:", ") : resEntries[r]) : ""
            drawFieldText(val,fieldName:"Resistance\(r+1)",in:rowRect.insetBy(dx:3,dy:0),size:6.4,singleLine:true)
        }
        drawBoxBottomTitle("Saving Throws",in:savesBox)

        // All 18 Skills + 1 Tool Row
        let skillsY = savesBox.maxY + 5
        let skillsBox = CGRect(x:skillColX,y:skillsY,width:skillColW,height:abilTray.maxY - skillsY)
        drawClassicFrame(skillsBox,fill:.white,cut:4.5,lineWidth:0.9)
        let totalSkillRows = skills.count + 1
        let skillRowH = (skillsBox.height - 16)/CGFloat(totalSkillRows)
        for (idx,skill) in skills.enumerated() {
            let ry = skillsBox.minY + 3 + CGFloat(idx)*skillRowH
            let rank = hero.effectiveSkillRank(skill.0)
            let slug = skill.0.replacingOccurrences(of:" ",with:"")
            drawFieldCheck(fieldName:"CheckSkill"+slug,center:NSPoint(x:skillsBox.minX+8.0,y:ry+skillRowH/2),radius:2.4,rank:rank)
            drawFieldText(signed(hero.skillBonus(skill.0,skill.1)+hero.testPenalty),fieldName:"Skill"+slug,in:CGRect(x:skillsBox.minX+12,y:ry,width:18,height:skillRowH),size:6.2,weight:rank > 0 ? .bold:.regular,align:.center,singleLine:true)
            let u = NSBezierPath(); u.lineWidth = 0.4; classicRule.setStroke()
            u.move(to:NSPoint(x:skillsBox.minX+13,y:ry+skillRowH-0.9)); u.line(to:NSPoint(x:skillsBox.minX+29,y:ry+skillRowH-0.9)); u.stroke()
            let ab = String(abilities[skill.1].prefix(3))
            let nameStr = NSMutableAttributedString(string:skill.0 + " ",attributes:[
                .font:classicFont(size:6.3,weight:rank > 0 ? .semibold:.regular,serif:false),
                .foregroundColor:classicInk
            ])
            nameStr.append(NSAttributedString(string:"(\(ab))",attributes:[
                .font:classicFont(size:5.6,weight:.regular,serif:false),
                .foregroundColor:classicMuted
            ]))
            let textH = nameStr.size().height
            let textY = ry + max(0,(skillRowH - textH)/2)
            NSGraphicsContext.saveGraphicsState()
            let textR = CGRect(x:skillsBox.minX+31,y:textY,width:skillsBox.width-35,height:skillRowH)
            NSBezierPath(rect:CGRect(x:skillsBox.minX+31,y:ry,width:skillsBox.width-35,height:skillRowH)).addClip()
            nameStr.draw(in:textR)
            NSGraphicsContext.restoreGraphicsState()
        }
        let toolY = skillsBox.minY + 3 + CGFloat(skills.count)*skillRowH
        drawFieldCheck(fieldName:"CheckSkillTool",center:NSPoint(x:skillsBox.minX+8.0,y:toolY+skillRowH/2),radius:2.4,rank:0)
        drawFieldText("",fieldName:"SkillToolBonus",in:CGRect(x:skillsBox.minX+12,y:toolY,width:18,height:skillRowH),size:6.2,align:.center,singleLine:true)
        drawFieldText("Tool",fieldName:"SkillToolName",in:CGRect(x:skillsBox.minX+31,y:toolY,width:skillsBox.width-35,height:skillRowH),size:6.2,color:classicMuted,singleLine:true)
        drawBoxBottomTitle("Skills",in:skillsBox)

        // Passive Perception + Senses
        let passiveY = abilTray.maxY + 5
        let passiveStrip = CGRect(x:m+12,y:passiveY+1.5,width:leftColW-12,height:passiveH-3)
        drawClassicFrame(passiveStrip,fill:.white,cut:3.5,lineWidth:0.85)
        drawClassicText("PASSIVE WISDOM (PERCEPTION)",in:CGRect(x:passiveStrip.minX+17,y:passiveStrip.minY,width:passiveStrip.width-20,height:passiveStrip.height),size:5.6,weight:.bold,singleLine:true)
        let passOval = NSBezierPath(ovalIn:CGRect(x:m,y:passiveY,width:24,height:passiveH))
        NSColor.white.setFill(); passOval.fill(); classicLine.setStroke(); passOval.lineWidth = 0.9; passOval.stroke()
        drawFieldText("\(hero.passivePerception)",fieldName:"PassivePerception",in:CGRect(x:m+2,y:passiveY+1.5,width:20,height:passiveH-3),size:9.0,weight:.bold,align:.center,singleLine:true)

        let sensesY = passiveY + passiveH + 4
        let sensesBox = CGRect(x:m,y:sensesY,width:leftColW,height:sensesH)
        drawClassicFrame(sensesBox,fill:.white,cut:4.5,lineWidth:0.9)
        let senseRows = hero.pdfSensesSummary.components(separatedBy:", ")
        for r in 0..<3 {
            let ry = sensesBox.minY + 4 + CGFloat(r)*11.5
            let rowR = CGRect(x:sensesBox.minX+5,y:ry,width:sensesBox.width-10,height:10.5)
            drawZebraRow(rowR,shaded:r % 2 == 0)
            let val = r < senseRows.count ? senseRows[r] : ""
            drawFieldText(val,fieldName:"Senses\(r+1)",in:rowR.insetBy(dx:3,dy:0),size:6.5,singleLine:true)
        }
        drawBoxBottomTitle("Senses",in:sensesBox)

        // Consumables / Ammunition Tracker (2 mini columns)
        let ammoY = sensesBox.maxY + 5
        let ammoBox = CGRect(x:m,y:ammoY,width:leftColW,height:endY-ammoY)
        let ammoW = (ammoBox.width - 5)/2
        let ammoItems = hero.items.filter { $0.equipmentKind == .ammunition || $0.equipmentKind == .potion }
        for col in 0..<2 {
            let ax = ammoBox.minX + CGFloat(col)*(ammoW + 5)
            let box = CGRect(x:ax,y:ammoBox.minY,width:ammoW,height:ammoBox.height)
            drawClassicFrame(box,fill:.white,cut:4,lineWidth:0.85)
            drawMicroHeader("NAME",in:CGRect(x:box.minX+5,y:box.minY+3,width:box.width-34,height:7))
            drawMicroHeader("QTY",in:CGRect(x:box.maxX-27,y:box.minY+3,width:22,height:7),align:.right)
            for row in 0..<3 {
                let ry = box.minY + 11 + CGFloat(row)*12.2
                let idx = col*3 + row
                let rowR = CGRect(x:box.minX+4,y:ry,width:box.width-8,height:11)
                drawZebraRow(rowR,shaded:row % 2 == 0)
                let item = idx < ammoItems.count ? ammoItems[idx] : nil
                drawFieldText(item?.name ?? "",fieldName:"AmmoName\(idx+1)",in:CGRect(x:rowR.minX+2,y:ry,width:rowR.width-24,height:11),size:6.1,singleLine:true)
                drawFieldText(item.map { "\($0.quantity)" } ?? "",fieldName:"AmmoQty\(idx+1)",in:CGRect(x:rowR.maxX-21,y:ry,width:19,height:11),size:6.1,weight:.semibold,align:.right,singleLine:true)
            }
            drawBoxBottomTitle("Ammunition",in:box)
        }

        // --- RIGHT AREA (Bands 1–4) ---
        let midColW = rightAreaW * 0.52
        let farRightX = rightAreaX + midColW + colGap
        let farRightW = rightAreaW - midColW - colGap

        // Band 1: Combat Stats Tray + AC Breakdown / Inspiration / Save DC
        let band1H:CGFloat = 174
        let combatTray = CGRect(x:rightAreaX,y:contentTop,width:midColW,height:band1H)
        classicTray.setFill(); NSBezierPath(roundedRect:combatTray,xRadius:6,yRadius:6).fill()
        let pad:CGFloat = 5.5
        let cw = (midColW - 2*pad - 8)/3
        let row1H:CGFloat = 48
        let maxHPBox = CGRect(x:combatTray.minX+pad,y:combatTray.minY+pad,width:cw,height:row1H)
        drawClassicFrame(maxHPBox,fill:.white,cut:4.5,lineWidth:0.95)
        drawFieldText("\(hero.maximumHP)",fieldName:"HPMax",in:CGRect(x:maxHPBox.minX+3,y:maxHPBox.minY+4,width:maxHPBox.width-6,height:26),size:14.5,weight:.bold,align:.center,singleLine:true)
        drawClassicText("MAXIMUM\nHIT POINTS",in:CGRect(x:maxHPBox.minX+2,y:maxHPBox.maxY-17,width:maxHPBox.width-4,height:15),size:4.9,weight:.bold,align:.center,color:classicMuted)

        let profBox = CGRect(x:maxHPBox.maxX+4,y:combatTray.minY+pad,width:cw,height:row1H)
        drawClassicFrame(profBox,fill:.white,cut:4.5,lineWidth:0.95)
        drawFieldText(signed(hero.proficiency),fieldName:"ProfBonus",in:CGRect(x:profBox.minX+3,y:profBox.minY+4,width:profBox.width-6,height:26),size:14.5,weight:.bold,align:.center,singleLine:true)
        drawClassicText("PROFICIENCY\nBONUS",in:CGRect(x:profBox.minX+2,y:profBox.maxY-17,width:profBox.width-4,height:15),size:4.9,weight:.bold,align:.center,color:classicMuted)

        let acShieldRect = CGRect(x:profBox.maxX+4,y:combatTray.minY+pad-1,width:cw,height:row1H+2)
        drawShieldAC(acShieldRect,value:hero.armorClass)

        // Row 2: Current HP (with Temp HP) + Initiative
        let row2Y = maxHPBox.maxY + 4.5
        let row2H:CGFloat = 57
        let curHPBox = CGRect(x:combatTray.minX+pad,y:row2Y,width:cw*2+4,height:row2H)
        drawClassicFrame(curHPBox,fill:.white,cut:4.5,lineWidth:0.95)
        drawClassicText("Temporary Hit Points:",in:CGRect(x:curHPBox.minX+6,y:curHPBox.minY+4,width:68,height:9),size:5.6,color:classicMuted,singleLine:true)
        let tempPill = CGRect(x:curHPBox.minX+72,y:curHPBox.minY+3,width:curHPBox.width-78,height:11)
        zebraFill.setFill(); NSBezierPath(roundedRect:tempPill,xRadius:2,yRadius:2).fill()
        drawFieldText(hero.tempHP > 0 ? "\(hero.tempHP)":"",fieldName:"TempHP",in:tempPill.insetBy(dx:3,dy:0),size:7.2,weight:.semibold,align:.center,singleLine:true)
        drawFieldText("\(hero.hp)",fieldName:"HPCurrent",in:CGRect(x:curHPBox.minX+6,y:curHPBox.minY+16,width:curHPBox.width-12,height:28),size:16.5,weight:.bold,align:.center,singleLine:true)
        drawBoxBottomTitle("Current Hit Points",in:curHPBox)

        let initBox = CGRect(x:curHPBox.maxX+4,y:row2Y,width:cw,height:row2H)
        drawClassicFrame(initBox,fill:.white,cut:4.5,lineWidth:0.95)
        drawFieldText(signed(hero.initiative+hero.testPenalty),fieldName:"Initiative",in:CGRect(x:initBox.minX+3,y:initBox.minY+10,width:initBox.width-6,height:32),size:15.0,weight:.bold,align:.center,singleLine:true)
        drawBoxBottomTitle("Initiative",in:initBox)

        // Row 3: Death Saves | Hit Dice | Speed
        let row3Y = curHPBox.maxY + 4.5
        let row3H = combatTray.maxY - pad - row3Y
        let dsBox = CGRect(x:combatTray.minX+pad,y:row3Y,width:cw,height:row3H)
        drawClassicFrame(dsBox,fill:.white,cut:4,lineWidth:0.9)
        let dsTop = dsBox.minY + 3
        drawMicroHeader("SUCCESSES",in:CGRect(x:dsBox.minX+3,y:dsTop,width:dsBox.width-6,height:6.5),align:.center)
        for c in 0..<3 {
            let cx = dsBox.midX - 11 + CGFloat(c)*11
            let cy = dsTop + 10.5
            if c > 0 { let l = NSBezierPath(); l.lineWidth = 0.6; classicLine.setStroke(); l.move(to:NSPoint(x:cx-8.5,y:cy)); l.line(to:NSPoint(x:cx-2.5,y:cy)); l.stroke() }
            drawFieldCheck(fieldName:"DeathSuccess\(c+1)",center:NSPoint(x:cx,y:cy),radius:2.7,rank:c < hero.deathSuccesses ? 1:0)
        }
        drawMicroHeader("FAILURES",in:CGRect(x:dsBox.minX+3,y:dsTop+17,width:dsBox.width-6,height:6.5),align:.center)
        for c in 0..<3 {
            let cx = dsBox.midX - 11 + CGFloat(c)*11
            let cy = dsTop + 27.5
            if c > 0 { let l = NSBezierPath(); l.lineWidth = 0.6; classicLine.setStroke(); l.move(to:NSPoint(x:cx-8.5,y:cy)); l.line(to:NSPoint(x:cx-2.5,y:cy)); l.stroke() }
            drawFieldCheck(fieldName:"DeathFail\(c+1)",center:NSPoint(x:cx,y:cy),radius:2.7,rank:c < hero.deathFailures ? 1:0)
        }
        drawBoxBottomTitle("Death Saves",in:dsBox)

        let hdBox = CGRect(x:dsBox.maxX+4,y:row3Y,width:cw,height:row3H)
        drawClassicFrame(hdBox,fill:.white,cut:4,lineWidth:0.9)
        drawMicroHeader("TOTAL",in:CGRect(x:hdBox.minX+4,y:hdBox.minY+3,width:hdBox.width-8,height:7),align:.center)
        drawFieldText("\(hero.level)d\(hero.hitDie)",fieldName:"HitDiceTotal",in:CGRect(x:hdBox.minX+3,y:hdBox.minY+10,width:hdBox.width-6,height:11),size:7.2,weight:.semibold,align:.center,singleLine:true)
        drawFieldText(hero.pdfHitDice,fieldName:"HitDice",in:CGRect(x:hdBox.minX+3,y:hdBox.minY+23,width:hdBox.width-6,height:14),size:7.8,weight:.bold,align:.center,singleLine:true)
        drawBoxBottomTitle("Hit Dice",in:hdBox)

        let spdBox = CGRect(x:hdBox.maxX+4,y:row3Y,width:cw,height:row3H)
        drawClassicFrame(spdBox,fill:.white,cut:4,lineWidth:0.9)
        if hero.useVariantEncumbrance == true {
            let encSpeed = max(0,hero.speed + hero.flat(["speed"]) - 10)
            drawMicroHeader("ENCUMBERED",in:CGRect(x:spdBox.minX+3,y:spdBox.minY+3,width:spdBox.width-6,height:7),align:.center)
            drawClassicText("\(encSpeed) ft",in:CGRect(x:spdBox.minX+3,y:spdBox.minY+10,width:spdBox.width-6,height:10),size:7.0,weight:.medium,align:.center,color:classicMuted,singleLine:true)
            drawFieldText("\(hero.movement) ft",fieldName:"Speed",in:CGRect(x:spdBox.minX+3,y:spdBox.minY+21,width:spdBox.width-6,height:18),size:11.5,weight:.bold,align:.center,singleLine:true)
        } else {
            drawFieldText("\(hero.movement) ft",fieldName:"Speed",in:CGRect(x:spdBox.minX+3,y:spdBox.minY+10,width:spdBox.width-6,height:26),size:12.5,weight:.bold,align:.center,singleLine:true)
        }
        drawBoxBottomTitle("Speed",in:spdBox)

        // Far-Right Band 1: Armor Breakdown + Inspiration + Ability/Spell Save DC
        let armorH:CGFloat = 110
        let armorBox = CGRect(x:farRightX,y:contentTop,width:farRightW,height:armorH)
        drawClassicFrame(armorBox,fill:.white,cut:4.5,lineWidth:0.9)
        drawMicroHeader("AC",in:CGRect(x:armorBox.minX+6,y:armorBox.minY+3,width:22,height:7),align:.center)
        drawMicroHeader("DESCRIPTION",in:CGRect(x:armorBox.minX+32,y:armorBox.minY+3,width:armorBox.width-38,height:7))
        let acInfo = hero.pdfArmorBreakdown
        let acRowH:CGFloat = 13.8
        for (idx,row) in acInfo.rows.prefix(5).enumerated() {
            let ry = armorBox.minY + 11 + CGFloat(idx)*acRowH
            let acCell = CGRect(x:armorBox.minX+6,y:ry+1,width:20,height:acRowH-2)
            let descCell = CGRect(x:armorBox.minX+30,y:ry+1,width:armorBox.width-36,height:acRowH-2)
            drawZebraRow(acCell,shaded:true); drawZebraRow(descCell,shaded:true)
            drawFieldText(row.acValue,fieldName:"ACPart\(idx+1)",in:acCell,size:6.8,weight:.bold,align:.center,singleLine:true)
            drawClassicText(row.label,in:CGRect(x:descCell.minX+3,y:ry+1,width:25,height:acRowH-2),size:5.8,color:classicMuted,singleLine:true)
            drawFieldText(row.detail,fieldName:"ACDesc\(idx+1)",in:CGRect(x:descCell.minX+29,y:ry+1,width:descCell.width-31,height:acRowH-2),size:6.5,weight:idx == 0 ? .medium:.regular,singleLine:true)
        }
        let kindStr = acInfo.equippedKind == .lightArmor ? "Light Armor" : acInfo.equippedKind == .mediumArmor ? "Medium Armor" : acInfo.equippedKind == .heavyArmor ? "Heavy Armor" : "Unarmored"
        drawClassicText("Type: \(kindStr)" + (acInfo.hasShield ? " · Shield" : ""),in:CGRect(x:armorBox.minX+8,y:armorBox.maxY-22,width:armorBox.width-16,height:9),size:5.8,color:classicMuted,singleLine:true)
        drawBoxBottomTitle("Armor",in:armorBox)

        let inspY = armorBox.maxY + 5
        let inspH:CGFloat = 21
        let inspStrip = CGRect(x:farRightX+12,y:inspY+1.5,width:farRightW-12,height:inspH-3)
        drawClassicFrame(inspStrip,fill:.white,cut:3.5,lineWidth:0.85)
        drawClassicText("INSPIRATION",in:CGRect(x:inspStrip.minX+14,y:inspStrip.minY,width:inspStrip.width-18,height:inspStrip.height),size:5.8,weight:.bold,singleLine:true)
        let inspCircle = NSBezierPath(ovalIn:CGRect(x:farRightX,y:inspY,width:22,height:inspH))
        NSColor.white.setFill(); inspCircle.fill(); classicLine.setStroke(); inspCircle.lineWidth = 0.9; inspCircle.stroke()
        if fillable {
            formFields.append(PDFFormFieldSpec(pageIndex:max(0,page-1),name:"Inspiration",rect:CGRect(x:farRightX+5,y:inspY+4.5,width:12,height:12),kind:.checkBox(checked:hero.inspiration)))
        } else if hero.inspiration {
            drawClassicText("★",in:CGRect(x:farRightX,y:inspY,width:22,height:inspH),size:9.5,weight:.bold,align:.center,singleLine:true)
        }

        let dcY = inspY + inspH + 5
        let dcH = combatTray.maxY - dcY
        let dcStrip = CGRect(x:farRightX+16,y:dcY+2,width:farRightW-16,height:dcH-4)
        drawClassicFrame(dcStrip,fill:.white,cut:4,lineWidth:0.9)
        let dcBadge = NSBezierPath(ovalIn:CGRect(x:farRightX,y:dcY,width:dcH,height:dcH))
        NSColor.white.setFill(); dcBadge.fill(); classicLine.setStroke(); dcBadge.lineWidth = 1.0; dcBadge.stroke()
        drawFieldText("\(hero.spellDC)",fieldName:"AbilitySaveDC",in:CGRect(x:farRightX+2,y:dcY+2,width:dcH-4,height:dcH-4),size:12.5,weight:.bold,align:.center,singleLine:true)
        drawClassicText("ABILITY\nSAVE DC",in:CGRect(x:dcStrip.minX+18,y:dcStrip.minY+3,width:42,height:dcStrip.height-6),size:5.2,weight:.bold,color:classicMuted)
        drawFieldText(abilities[hero.castingAbility].uppercased(),fieldName:"SaveDCAbility",in:CGRect(x:dcStrip.minX+60,y:dcStrip.minY+3,width:dcStrip.width-66,height:dcStrip.height-6),size:6.8,weight:.bold,align:.center,singleLine:true)

        // Band 2: Limited Features (Center) + Proficiencies (Far Right)
        let band2Y = combatTray.maxY + 6
        let band2H:CGFloat = 146
        let limBox = CGRect(x:rightAreaX,y:band2Y,width:midColW,height:band2H)
        drawClassicFrame(limBox,fill:.white,cut:4.5,lineWidth:0.9)
        let limInner = limBox.insetBy(dx:6,dy:4)
        let lfW1 = limInner.width * 0.50, lfW2 = limInner.width * 0.11, lfW3 = limInner.width * 0.15
        drawMicroHeader("FEATURE",in:CGRect(x:limInner.minX,y:limInner.minY,width:lfW1,height:7))
        drawMicroHeader("MAX",in:CGRect(x:limInner.minX+lfW1,y:limInner.minY,width:lfW2,height:7),align:.center)
        drawMicroHeader("RECOVER",in:CGRect(x:limInner.minX+lfW1+lfW2,y:limInner.minY,width:lfW3,height:7),align:.center)
        drawMicroHeader("USED",in:CGRect(x:limInner.minX+lfW1+lfW2+lfW3,y:limInner.minY,width:limInner.width-lfW1-lfW2-lfW3,height:7),align:.center)

        var limitedRows:[(name:String,max:Int,used:Int,recover:String)] = []
        var seenLimited = Set<String>()
        if hero.hasPactMagic {
            let label = "Pact Magic (Lv\(hero.effectivePactSlotLevel))"
            seenLimited.insert(label.lowercased())
            limitedRows.append((label,hero.pactSlots ?? 0,hero.pactSlotsUsed ?? 0,"SR"))
        }
        for rc in hero.resourceChoices {
            let key = rc.counter.name.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
            guard seenLimited.insert(key).inserted else { continue }
            let r = rc.counter.restEvents
            let rec = r.contains(.shortRest) ? "SR" : r.contains(.longRest) ? "LR" : r.contains(.fullRest) ? "FR" : "Man"
            limitedRows.append((rc.counter.name,rc.counter.maximum,max(0,rc.counter.maximum - rc.counter.current),rec))
        }
        let maxLimRows = 8
        let limRowH:CGFloat = 14.5
        for idx in 0..<maxLimRows {
            let ry = limInner.minY + 8.5 + CGFloat(idx)*limRowH
            let rowR = CGRect(x:limInner.minX,y:ry,width:limInner.width,height:limRowH-1.5)
            drawZebraRow(rowR,shaded:idx % 2 == 0)
            let entry = idx < limitedRows.count ? limitedRows[idx] : nil
            drawFieldText(entry?.name ?? "",fieldName:"LimFeat\(idx+1)",in:CGRect(x:rowR.minX+2,y:ry,width:lfW1-4,height:limRowH-1.5),size:6.3,weight:entry != nil ? .medium:.regular,singleLine:true)
            drawFieldText(entry.map { "\($0.max)" } ?? "",fieldName:"LimMax\(idx+1)",in:CGRect(x:rowR.minX+lfW1,y:ry,width:lfW2,height:limRowH-1.5),size:6.4,weight:.semibold,align:.center,singleLine:true)
            drawFieldText(entry?.recover ?? "",fieldName:"LimRec\(idx+1)",in:CGRect(x:rowR.minX+lfW1+lfW2,y:ry,width:lfW3,height:limRowH-1.5),size:6.1,align:.center,singleLine:true)
            let checkAreaX = rowR.minX + lfW1 + lfW2 + lfW3 + 3
            let boxCount = min(5,entry?.max ?? 0)
            for b in 0..<boxCount {
                let cx = checkAreaX + 4 + CGFloat(b)*8.5
                drawCheckboxSquare(center:NSPoint(x:cx,y:ry+(limRowH-1.5)/2),side:6.2,checked:b < (entry?.used ?? 0),fieldName:"LimUsed\(idx+1)_\(b+1)")
            }
        }
        drawBoxBottomTitle("Limited Features",in:limBox)

        // Far-Right Band 2: Proficiencies
        let profPanel = CGRect(x:farRightX,y:band2Y,width:farRightW,height:band2H)
        drawClassicFrame(profPanel,fill:.white,cut:4.5,lineWidth:0.9)
        let pInner = profPanel.insetBy(dx:6,dy:4)
        let profInfo = hero.pdfProficiencyGroups
        drawMicroHeader("ARMOR",in:CGRect(x:pInner.minX,y:pInner.minY,width:pInner.width,height:7),align:.center)
        let armorLabels = [("Light","light"),("Medium","medium"),("Heavy","heavy"),("Shields","shield")]
        let aCellW = pInner.width / 4
        for (i,(lbl,key)) in armorLabels.enumerated() {
            let ax = pInner.minX + CGFloat(i)*aCellW
            drawFieldCheck(fieldName:"ProfArmor"+lbl,center:NSPoint(x:ax+4,y:pInner.minY+12.5),radius:2.5,rank:profInfo.armorKinds.contains(key) ? 1:0)
            drawClassicText(lbl,in:CGRect(x:ax+8,y:pInner.minY+8,width:aCellW-8,height:9),size:5.8,singleLine:true)
        }
        drawMicroHeader("WEAPONS",in:CGRect(x:pInner.minX,y:pInner.minY+19,width:pInner.width,height:7),align:.center)
        drawFieldCheck(fieldName:"ProfWeapSimple",center:NSPoint(x:pInner.minX+4,y:pInner.minY+31),radius:2.5,rank:profInfo.simpleWeapons ? 1:0)
        drawClassicText("Simple",in:CGRect(x:pInner.minX+9,y:pInner.minY+26.5,width:32,height:9),size:5.8,singleLine:true)
        drawFieldCheck(fieldName:"ProfWeapMartial",center:NSPoint(x:pInner.minX+43,y:pInner.minY+31),radius:2.5,rank:profInfo.martialWeapons ? 1:0)
        drawClassicText("Martial",in:CGRect(x:pInner.minX+48,y:pInner.minY+26.5,width:34,height:9),size:5.8,singleLine:true)
        drawClassicText("Other:",in:CGRect(x:pInner.minX+82,y:pInner.minY+26.5,width:24,height:9),size:5.6,color:classicMuted,singleLine:true)
        let otherWRect = CGRect(x:pInner.minX,y:pInner.minY+37,width:pInner.width,height:11)
        drawZebraRow(otherWRect,shaded:true)
        drawFieldText(profInfo.otherWeapons.joined(separator:", "),fieldName:"ProfWeapOther",in:otherWRect.insetBy(dx:3,dy:0),size:5.7,singleLine:true)

        let langTop = pInner.minY + 51
        let halfP = (pInner.width - 5)/2
        drawMicroHeader("LANGUAGES",in:CGRect(x:pInner.minX,y:langTop,width:halfP,height:7))
        drawMicroHeader("TOOLS & OTHERS",in:CGRect(x:pInner.minX+halfP+5,y:langTop,width:halfP,height:7))
        for r in 0..<5 {
            let ry = langTop + 8 + CGFloat(r)*13.2
            let lR = CGRect(x:pInner.minX,y:ry,width:halfP,height:12)
            let tR = CGRect(x:pInner.minX+halfP+5,y:ry,width:halfP,height:12)
            drawZebraRow(lR,shaded:r % 2 == 0); drawZebraRow(tR,shaded:r % 2 == 0)
            let lVal = r < profInfo.languages.count ? (r == 4 && profInfo.languages.count > 5 ? profInfo.languages.dropFirst(4).joined(separator:", ") : profInfo.languages[r]) : ""
            let tVal = r < profInfo.tools.count ? (r == 4 && profInfo.tools.count > 5 ? profInfo.tools.dropFirst(4).joined(separator:", ") : profInfo.tools[r]) : ""
            drawFieldText(lVal,fieldName:"Lang\(r+1)",in:lR.insetBy(dx:2.5,dy:0),size:5.9,singleLine:true)
            drawFieldText(tVal,fieldName:"Tool\(r+1)",in:tR.insetBy(dx:2.5,dy:0),size:5.9,singleLine:true)
        }
        drawBoxBottomTitle("Proficiencies",in:profPanel)

        // Band 3: Actions / Bonus Actions / Reactions
        let band3Y = band2Y + band2H + 6
        let band3H:CGFloat = 104
        let actBox = CGRect(x:rightAreaX,y:band3Y,width:rightAreaW,height:band3H)
        drawClassicFrame(actBox,fill:.white,cut:4.5,lineWidth:0.9)
        let actCols = hero.pdfCombatActionColumns
        let actInner = actBox.insetBy(dx:6,dy:4)
        let actColW = (actInner.width - 10)/3
        let actLists:[(String,String,[String])] = [
            ("ACTIONS","Act",actCols.actions),
            ("BONUS ACTIONS","Bns",actCols.bonus),
            ("REACTIONS","Rea",actCols.reactions)
        ]
        for (cIdx,(title,prefix,items)) in actLists.enumerated() {
            let ax = actInner.minX + CGFloat(cIdx)*(actColW+5)
            drawMicroHeader(title,in:CGRect(x:ax,y:actInner.minY,width:actColW,height:7))
            for r in 0..<5 {
                let ry = actInner.minY + 8.5 + CGFloat(r)*14.0
                let rowR = CGRect(x:ax,y:ry,width:actColW,height:12.5)
                drawZebraRow(rowR,shaded:r % 2 == 0)
                let val = r < items.count ? items[r] : ""
                drawFieldText(val,fieldName:"\(prefix)\(r+1)",in:rowR.insetBy(dx:3,dy:0),size:6.2,singleLine:true)
            }
        }
        drawBoxBottomTitle("Actions",in:actBox)

        // Band 4: Attacks: Weapons & Cantrips
        let band4Y = actBox.maxY + 6
        let atkBox = CGRect(x:rightAreaX,y:band4Y,width:rightAreaW,height:endY-band4Y)
        drawClassicFrame(atkBox,fill:.white,cut:4.5,lineWidth:0.9)
        let atkInner = atkBox.insetBy(dx:6,dy:4)
        let wName = atkInner.width * 0.27
        let wProf:CGFloat = 20
        let wAbil:CGFloat = 30
        let wRange = atkInner.width * 0.16
        let wHit:CGFloat = 32
        let wDmg = atkInner.width * 0.16
        let wType = atkInner.width - wName - wProf - wAbil - wRange - wHit - wDmg

        var hx = atkInner.minX
        for (lbl,w,align) in [("ATTACK NAME",wName,NSTextAlignment.left),("PROF",wProf,.center),("ABILITY",wAbil,.center),("RANGE",wRange,.center),("TO HIT",wHit,.center),("DAMAGE",wDmg,.center),("DAMAGE TYPE",wType,.left)] {
            drawMicroHeader(lbl,in:CGRect(x:hx,y:atkInner.minY,width:w,height:7),align:align)
            hx += w
        }

        let ready = hero.readyAttacks
        let availAtkH = atkBox.maxY - 15 - (atkInner.minY + 9)
        let atkSlotH:CGFloat = 25.5
        let maxSlots = max(3,min(6,Int(availAtkH / atkSlotH)))
        for idx in 0..<maxSlots {
            let ay = atkInner.minY + 9 + CGFloat(idx)*atkSlotH
            let topR = CGRect(x:atkInner.minX,y:ay,width:atkInner.width,height:13)
            let descR = CGRect(x:atkInner.minX,y:ay+13.5,width:atkInner.width,height:10)
            drawZebraRow(topR,shaded:true)
            if idx < ready.count {
                let atk = ready[idx]
                let isProf = hero.attackIsProficient(atk)
                let abName = String(abilities[atk.ability].prefix(3))
                let rng = hero.pdfAttackRange(atk)
                let hitStr = signed(hero.attackBonus(atk)+hero.testPenalty)
                let dmgStr = hero.expression(atk.damage,bonus:hero.damageBonus(atk),targets:hero.attackTargets(atk,damage:true))
                let noteStr = hero.pdfAttackNotes(atk)

                var cx = topR.minX
                drawFieldText(atk.name,fieldName:"AtkName\(idx+1)",in:CGRect(x:cx+3,y:ay,width:wName-5,height:13),size:7.0,weight:.bold,singleLine:true); cx += wName
                drawClassicText(isProf ? "✓" : "—",in:CGRect(x:cx,y:ay,width:wProf,height:13),size:7.0,weight:.bold,align:.center,singleLine:true); cx += wProf
                drawFieldText(abName,fieldName:"AtkAbil\(idx+1)",in:CGRect(x:cx,y:ay,width:wAbil,height:13),size:6.6,align:.center,singleLine:true); cx += wAbil
                drawFieldText(rng,fieldName:"AtkRange\(idx+1)",in:CGRect(x:cx,y:ay,width:wRange,height:13),size:6.5,align:.center,singleLine:true); cx += wRange
                drawFieldText(hitStr,fieldName:"AtkBonus\(idx+1)",in:CGRect(x:cx,y:ay,width:wHit,height:13),size:7.0,weight:.bold,align:.center,singleLine:true); cx += wHit
                drawFieldText(dmgStr,fieldName:"AtkDamage\(idx+1)",in:CGRect(x:cx,y:ay,width:wDmg,height:13),size:6.8,weight:.semibold,align:.center,singleLine:true); cx += wDmg
                drawFieldText(atk.type,fieldName:"AtkType\(idx+1)",in:CGRect(x:cx+2,y:ay,width:wType-4,height:13),size:6.6,singleLine:true)

                drawFieldText(noteStr,fieldName:"AtkDesc\(idx+1)",in:descR.insetBy(dx:3,dy:0),size:5.8,color:classicMuted,singleLine:true)
            } else {
                drawFieldText("",fieldName:"AtkName\(idx+1)",in:CGRect(x:topR.minX+3,y:ay,width:wName-5,height:13),size:7.0,singleLine:true)
                drawFieldText("",fieldName:"AtkDesc\(idx+1)",in:descR.insetBy(dx:3,dy:0),size:5.8,color:classicMuted,singleLine:true)
            }
            let sep = NSBezierPath(); sep.lineWidth = 0.35; subtleRule.setStroke()
            sep.move(to:NSPoint(x:atkInner.minX,y:ay+atkSlotH-1)); sep.line(to:NSPoint(x:atkInner.maxX,y:ay+atkSlotH-1)); sep.stroke()
        }
        drawBoxBottomTitle("Attacks: Weapons & Cantrips",in:atkBox)
        y = endY
    }

    // MARK: - Tactical Page 2: Features, Roleplay & 3-Column Equipment

    func drawFeatureBlockList(_ blocks:[TacticalFeatureBlock],emptyMessage:String,in rect:CGRect) {
        guard !blocks.isEmpty else {
            drawRuledLines(in:rect,spacing:12,topOffset:0,bottomReserve:2)
            drawClassicText(emptyMessage,in:rect,size:6.5,color:classicMuted,singleLine:true)
            return
        }
        let body = NSMutableAttributedString()
        let p = NSMutableParagraphStyle(); p.lineBreakMode = .byWordWrapping; p.lineSpacing = 1.0; p.paragraphSpacing = 3.0
        for (idx,block) in blocks.enumerated() {
            let prefix = idx == 0 ? "" : "\n"
            body.append(NSAttributedString(string:prefix + "• " + block.title,attributes:[
                .font:classicFont(size:6.6,weight:.bold,serif:false),
                .foregroundColor:classicInk,
                .paragraphStyle:p
            ]))
            if !block.body.isEmpty {
                let capped = block.body.count > 420 ? String(block.body.prefix(417)) + "…" : block.body
                body.append(NSAttributedString(string:"\n" + capped,attributes:[
                    .font:classicFont(size:6.1,weight:.regular,serif:false),
                    .foregroundColor:classicInk,
                    .paragraphStyle:p
                ]))
            }
        }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect:rect).addClip()
        body.draw(with:rect,options:[.usesLineFragmentOrigin,.usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
    }

    func tacticalPage2(_ hero:Hero) {
        beginPage("FEATURES & EQUIPMENT",runningHeader:false)
        let m:CGFloat = 22
        let fullW = size.width - 2*m
        let topY:CGFloat = 18
        let endY = size.height - 24
        let bodyH = endY - topY

        let upperH = bodyH * 0.56
        let eqY = topY + upperH + 7
        let eqH = endY - eqY

        let colGap:CGFloat = 8
        let leftW = fullW * 0.565
        let rightX = m + leftW + colGap
        let rightW = fullW - leftW - colGap

        // Left: Class Features & Feats with descriptions
        let classBox = CGRect(x:m,y:topY,width:leftW,height:upperH)
        drawClassicFrame(classBox,fill:.white,cut:5,lineWidth:0.95)
        let grouped = hero.pdfGroupedFeatures
        let classInner = CGRect(x:classBox.minX+8,y:classBox.minY+7,width:classBox.width-16,height:classBox.height-22)
        drawFeatureBlockList(grouped.classAndFeats,emptyMessage:"No class features recorded.",in:classInner)
        drawBoxBottomTitle("Class Features & Feats",in:classBox)

        // Right: Roleplay Tray + Background Feature + Ancestry Traits
        let rpTrayH = upperH * 0.38
        let rpTray = CGRect(x:rightX,y:topY,width:rightW,height:rpTrayH)
        classicTray.setFill(); NSBezierPath(roundedRect:rpTray,xRadius:6,yRadius:6).fill()
        let rpPad:CGFloat = 5
        let rpGap:CGFloat = 4
        let rpBoxH = (rpTrayH - 2*rpPad - 3*rpGap)/4
        for (idx,(lbl,field,val)) in [
            ("Personality Traits","PersonalityTraits",hero.personalityTraits),
            ("Ideals","Ideals",hero.ideals),
            ("Bonds","Bonds",hero.bonds),
            ("Flaws","Flaws",hero.flaws)
        ].enumerated() {
            let box = CGRect(x:rpTray.minX+rpPad,y:rpTray.minY+rpPad+CGFloat(idx)*(rpBoxH+rpGap),width:rpTray.width-2*rpPad,height:rpBoxH)
            drawClassicFrame(box,fill:.white,cut:3.5,lineWidth:0.85)
            let trimmed = val?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty { drawRuledLines(in:box,spacing:10,topOffset:1,bottomReserve:11) }
            drawFieldText(trimmed,fieldName:field,in:CGRect(x:box.minX+5,y:box.minY+2,width:box.width-10,height:box.height-12),size:6.3)
            drawBoxBottomTitle(lbl,in:box)
        }

        let bgY = rpTray.maxY + 6
        let remainRight = topY + upperH - bgY - 6
        let bgH = remainRight * 0.44
        let bgBox = CGRect(x:rightX,y:bgY,width:rightW,height:bgH)
        drawClassicFrame(bgBox,fill:.white,cut:4.5,lineWidth:0.9)
        let bgBlocks = grouped.background.isEmpty
            ? [TacticalFeatureBlock(title:hero.background,body:"")]
            : grouped.background
        drawFeatureBlockList(bgBlocks,emptyMessage:hero.background,in:CGRect(x:bgBox.minX+7,y:bgBox.minY+6,width:bgBox.width-14,height:bgBox.height-20))
        drawBoxBottomTitle("Background Feature",in:bgBox)

        let ancY = bgBox.maxY + 6
        let ancBox = CGRect(x:rightX,y:ancY,width:rightW,height:(topY+upperH)-ancY)
        drawClassicFrame(ancBox,fill:.white,cut:4.5,lineWidth:0.9)
        let ancBlocks = grouped.ancestry.isEmpty
            ? [TacticalFeatureBlock(title:hero.ancestry,body:"")]
            : grouped.ancestry
        drawFeatureBlockList(ancBlocks,emptyMessage:hero.ancestry,in:CGRect(x:ancBox.minX+7,y:ancBox.minY+6,width:ancBox.width-14,height:ancBox.height-20))
        drawBoxBottomTitle("Racial / Ancestry Traits",in:ancBox)

        // Bottom: 3-Column Equipment Table + Coins & Encumbrance Rail
        let eqBox = CGRect(x:m,y:eqY,width:fullW,height:eqH)
        drawClassicFrame(eqBox,fill:.white,cut:5,lineWidth:0.95)
        let eqInner = eqBox.insetBy(dx:7,dy:6)
        let coinRailW:CGFloat = 90
        let tableAreaW = eqInner.width - coinRailW - 8
        let eqColGap:CGFloat = 6
        let eqColW = (tableAreaW - 2*eqColGap)/3

        // Flatten items grouped by containers
        var gearRows:[(name:String,qty:String,weight:String,lbValue:Double)] = []
        let containers = hero.inventoryContainers
        let loose = hero.items.filter { $0.containerID == nil }.sorted { $0.equipped != $1.equipped ? $0.equipped : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for container in containers {
            let children = hero.items.filter { $0.containerID == container.id }
            let containerSum = children.reduce(0.0) { $0 + Double($1.quantity)*$1.weight }
            gearRows.append((container.name + " (with:)","",containerSum > 0 ? String(format:"%.1f",containerSum):"",0))
            for child in children {
                let wt = Double(child.quantity)*child.weight
                let mark = child.equipped ? "● " : "- "
                gearRows.append((mark + child.name,child.quantity > 1 ? "\(child.quantity)" : "",wt > 0 ? String(format:"%.1f",wt):"",wt))
            }
        }
        for item in loose {
            let wt = Double(item.quantity)*item.weight
            let prefix = item.equipped ? "● " : ""
            let suffix = item.attuned == true ? " [A]" : ""
            gearRows.append((prefix + item.name + suffix,item.quantity > 1 ? "\(item.quantity)" : "",wt > 0 ? String(format:"%.1f",wt):"",wt))
        }

        let eqRowH:CGFloat = 12.2
        let colRowsFull = max(8,Int((eqInner.height - 34)/eqRowH))
        let col3Capacity = max(4,colRowsFull - 5) // reserve bottom rows of col 3 for Attuned Magical Items
        let colCapacities = [colRowsFull,colRowsFull,col3Capacity]
        var cursor = 0
        for col in 0..<3 {
            let cx = eqInner.minX + CGFloat(col)*(eqColW + eqColGap)
            let wQty:CGFloat = 16
            let wLb:CGFloat = 24
            let wGear = eqColW - wQty - wLb
            drawMicroHeader("ADVENTURING GEAR",in:CGRect(x:cx,y:eqInner.minY,width:wGear,height:7))
            drawMicroHeader("#",in:CGRect(x:cx+wGear,y:eqInner.minY,width:wQty,height:7),align:.center)
            drawMicroHeader("LB",in:CGRect(x:cx+wGear+wQty,y:eqInner.minY,width:wLb,height:7),align:.right)

            var subtotal = 0.0
            let cap = colCapacities[col]
            for r in 0..<cap {
                let ry = eqInner.minY + 8.5 + CGFloat(r)*eqRowH
                let rowR = CGRect(x:cx,y:ry,width:eqColW,height:eqRowH-1.2)
                drawZebraRow(rowR,shaded:r % 2 == 0)
                if cursor < gearRows.count {
                    let entry = gearRows[cursor]
                    cursor += 1
                    subtotal += entry.lbValue
                    drawFieldText(entry.name,fieldName:"EqName_\(col)_\(r)",in:CGRect(x:rowR.minX+2,y:ry,width:wGear-3,height:eqRowH-1.2),size:6.1,singleLine:true)
                    drawFieldText(entry.qty,fieldName:"EqQty_\(col)_\(r)",in:CGRect(x:rowR.minX+wGear,y:ry,width:wQty,height:eqRowH-1.2),size:6.0,align:.center,singleLine:true)
                    drawFieldText(entry.weight,fieldName:"EqLb_\(col)_\(r)",in:CGRect(x:rowR.minX+wGear+wQty,y:ry,width:wLb-2,height:eqRowH-1.2),size:6.0,align:.right,singleLine:true)
                }
            }
            if col == 2 {
                let attTop = eqInner.minY + 8.5 + CGFloat(cap)*eqRowH + 4
                drawMicroHeader("ATTUNED MAGICAL ITEMS",in:CGRect(x:cx,y:attTop,width:eqColW,height:7))
                let attuned = hero.items.filter { $0.attuned == true }
                for a in 0..<3 {
                    let ry = attTop + 8.5 + CGFloat(a)*eqRowH
                    let rowR = CGRect(x:cx,y:ry,width:eqColW,height:eqRowH-1.2)
                    drawZebraRow(rowR,shaded:a % 2 == 0)
                    let name = a < attuned.count ? attuned[a].name : ""
                    drawFieldText(name,fieldName:"Attuned\(a+1)",in:rowR.insetBy(dx:2,dy:0),size:6.0,singleLine:true)
                }
            }
            let subY = eqBox.maxY - 24
            drawMicroHeader("SUBTOTAL",in:CGRect(x:cx,y:subY,width:eqColW-30,height:8),align:.right)
            drawClassicText(subtotal > 0 ? String(format:"%.1f",subtotal):"",in:CGRect(x:cx+eqColW-28,y:subY-1,width:26,height:9),size:6.3,weight:.bold,align:.right,singleLine:true)
        }

        // Right Coin & Encumbrance Rail
        let railX = eqInner.maxX - coinRailW
        let coinKeys = ["cp","sp","ep","gp","pp"]
        let balances = hero.currencyBalances
        for (idx,key) in coinKeys.enumerated() {
            let cy = eqInner.minY + CGFloat(idx)*21.5
            let units = balances.first(where:{ $0.id == key })?.minorUnits ?? 0
            let formatted = units % 100 == 0 ? "\(units/100)" : CurrencyBalance.format(units)
            drawCoinBadge(CGRect(x:railX+6,y:cy,width:coinRailW-12,height:18),code:key.uppercased(),amount:formatted)
        }
        var statY = eqInner.minY + 5*21.5 + 6
        let statRows:[(String,String)] = [
            ("WEIGHT CARRIED",String(format:"%.1f lb",hero.carriedWeight)),
            ("ENCUMBERED","\(hero.encumberedThreshold) / \(hero.heavilyEncumberedThreshold) lb"),
            ("CARRY CAPACITY","\(hero.carryCapacity) lb"),
            ("PUSH / DRAG / LIFT","\(hero.carryCapacity * 2) lb")
        ]
        for (title,val) in statRows where statY + 25 <= eqBox.maxY - 14 {
            drawMicroHeader(title,in:CGRect(x:railX+2,y:statY,width:coinRailW-4,height:7),align:.center)
            let pill = CGRect(x:railX+4,y:statY+7.5,width:coinRailW-8,height:14)
            drawClassicFrame(pill,fill:.white,cut:3,lineWidth:0.8)
            drawClassicText(val,in:pill,size:6.5,weight:.bold,align:.center,singleLine:true)
            statY += 25
        }
        drawBoxBottomTitle("Equipment",in:eqBox)
        y = endY
    }

    // MARK: - Conditional Companion Sheet Pages

    func tacticalCompanionPages(_ hero:Hero) {
        let all = hero.creatures ?? []
        guard !all.isEmpty else { return }
        let active = all.filter(\.isActive)
        let targets = active.isEmpty ? all : active
        for (cIdx,creature) in targets.enumerated() {
            beginPage("COMPANION · " + creature.name.uppercased(),runningHeader:false)
            let m:CGFloat = 22
            let fullW = size.width - 2*m
            let contentTop = drawTacticalBanner(
                leftTitle:creature.name,
                leftSubtitle:"Companion Name",
                leftFieldName:"CompName\(cIdx+1)",
                topFields:[
                    ("Kind",creature.kind,"CompKind\(cIdx+1)"),
                    ("Type",creature.type.isEmpty ? creature.kind : creature.type,"CompType\(cIdx+1)")
                ],
                bottomFields:[
                    ("Creator",hero.name,"CompCreator\(cIdx+1)"),
                    ("Status",creature.isActive ? "Active" : "Inactive","CompStatus\(cIdx+1)")
                ],
                topY:18
            )
            let endY = size.height - 24
            let colGap:CGFloat = 8
            let leftW = fullW * 0.34
            let rightX = m + leftW + colGap
            let rightW = fullW - leftW - colGap

            // Left: Ability Shields + Saves/Skills + Portrait/Appearance
            let upperLeftH = (endY - contentTop) * 0.62
            let abilW:CGFloat = 46
            let abilTray = CGRect(x:m,y:contentTop,width:abilW,height:upperLeftH)
            classicTray.setFill(); NSBezierPath(roundedRect:abilTray,xRadius:5,yRadius:5).fill()
            let abilGap:CGFloat = 4
            let abilCardH = (upperLeftH - 8 - 5*abilGap)/6
            let codes = ["STR","DEX","CON","INT","WIS","CHA"]
            for i in 0..<6 {
                let cy = abilTray.minY + 4 + CGFloat(i)*(abilCardH + abilGap)
                drawCompactAbilityShield(CGRect(x:m+3,y:cy,width:abilW-6,height:abilCardH),code:codes[i],modifierText:signed(creature.modifier(i)),score:creature.scores[i],fieldPrefix:"Comp\(cIdx+1)_\(codes[i])")
            }

            let statColX = m + abilW + 5
            let statColW = leftW - abilW - 5
            let savesBox = CGRect(x:statColX,y:contentTop,width:statColW,height:100)
            drawClassicFrame(savesBox,fill:.white,cut:4.5,lineWidth:0.9)
            for i in 0..<6 {
                let ry = savesBox.minY + 4 + CGFloat(i)*13
                drawClassicText(codes[i],in:CGRect(x:savesBox.minX+8,y:ry,width:32,height:12),size:6.6,weight:.medium,singleLine:true)
                drawClassicText(signed(creature.modifier(i)),in:CGRect(x:savesBox.maxX-34,y:ry,width:26,height:12),size:6.8,weight:.bold,align:.right,singleLine:true)
            }
            drawBoxBottomTitle("Saving Throws",in:savesBox)

            let skillsBox = CGRect(x:statColX,y:savesBox.maxY+5,width:statColW,height:abilTray.maxY - (savesBox.maxY+5))
            drawClassicFrame(skillsBox,fill:.white,cut:4.5,lineWidth:0.9)
            let compChecks:[(String,String)] = [
                ("Passive Perc.","\(10 + creature.modifier(4))"),
                ("Perception",signed(creature.modifier(4))),
                ("Stealth",signed(creature.modifier(1))),
                ("Athletics",signed(creature.modifier(0))),
                ("Acrobatics",signed(creature.modifier(1))),
                ("Insight",signed(creature.modifier(4)))
            ]
            for (rIdx,(k,v)) in compChecks.enumerated() {
                let ry = skillsBox.minY + 5 + CGFloat(rIdx)*14.0
                let rowR = CGRect(x:skillsBox.minX+5,y:ry,width:skillsBox.width-10,height:12.5)
                drawZebraRow(rowR,shaded:rIdx % 2 == 0)
                drawClassicText(k,in:CGRect(x:rowR.minX+3,y:ry+1,width:rowR.width-26,height:11),size:6.3,singleLine:true)
                drawClassicText(v,in:CGRect(x:rowR.maxX-24,y:ry+1,width:21,height:11),size:6.4,weight:.bold,align:.right,singleLine:true)
            }
            drawBoxBottomTitle("Key Checks",in:skillsBox)

            let appY = abilTray.maxY + 6
            let appBox = CGRect(x:m,y:appY,width:leftW,height:endY-appY)
            drawClassicFrame(appBox,fill:.white,cut:4.5,lineWidth:0.9)
            if creature.image != nil {
                drawPortraitImage(creature.image,in:CGRect(x:appBox.minX+8,y:appBox.minY+8,width:appBox.width-16,height:appBox.height-24))
            } else {
                drawClassicText("No image set",in:appBox.insetBy(dx:8,dy:16),size:7.2,align:.center,color:classicRule,singleLine:true)
            }
            drawBoxBottomTitle("Companion Appearance",in:appBox)

            // Right: Combat Strip + Attacks + Features & Traits
            let combatH:CGFloat = 112
            let combatTray = CGRect(x:rightX,y:contentTop,width:rightW,height:combatH)
            classicTray.setFill(); NSBezierPath(roundedRect:combatTray,xRadius:6,yRadius:6).fill()
            let pad:CGFloat = 6
            let cCellW = (rightW - 2*pad - 12)/4
            drawShieldAC(CGRect(x:rightX+pad,y:combatTray.minY+pad,width:cCellW,height:48),value:creature.ac)
            for (idx,(title,val)) in [("PROFICIENCY",signed(hero.proficiency)),("MAX HP","\(creature.maximumHP)"),("CURRENT HP","\(creature.hp)")].enumerated() {
                let bx = rightX + pad + CGFloat(idx+1)*(cCellW+4)
                let box = CGRect(x:bx,y:combatTray.minY+pad,width:cCellW,height:48)
                drawClassicFrame(box,fill:.white,cut:4.5,lineWidth:0.9)
                drawClassicText(val,in:CGRect(x:box.minX+3,y:box.minY+5,width:box.width-6,height:26),size:14,weight:.bold,align:.center,singleLine:true)
                drawBoxBottomTitle(title,in:box)
            }
            let r2Y = combatTray.minY + pad + 52
            let r2H = combatTray.maxY - pad - r2Y
            let r2W = (rightW - 2*pad - 4)/2
            let initB = CGRect(x:rightX+pad,y:r2Y,width:r2W,height:r2H)
            drawClassicFrame(initB,fill:.white,cut:4,lineWidth:0.9)
            drawClassicText(signed(creature.modifier(1)),in:CGRect(x:initB.minX+4,y:initB.minY+5,width:initB.width-8,height:24),size:13,weight:.bold,align:.center,singleLine:true)
            drawBoxBottomTitle("Initiative",in:initB)

            let spdB = CGRect(x:initB.maxX+4,y:r2Y,width:r2W,height:r2H)
            drawClassicFrame(spdB,fill:.white,cut:4,lineWidth:0.9)
            drawClassicText("\(creature.speed) ft",in:CGRect(x:spdB.minX+4,y:spdB.minY+5,width:spdB.width-8,height:24),size:12,weight:.bold,align:.center,singleLine:true)
            drawBoxBottomTitle("Speed",in:spdB)

            // Companion Attacks
            let atkY = combatTray.maxY + 6
            let atkH:CGFloat = 152
            let atkBox = CGRect(x:rightX,y:atkY,width:rightW,height:atkH)
            drawClassicFrame(atkBox,fill:.white,cut:4.5,lineWidth:0.9)
            let aInner = atkBox.insetBy(dx:6,dy:4)
            let wN = aInner.width * 0.34, wT = aInner.width * 0.16, wH = aInner.width * 0.18, wD = aInner.width - wN - wT - wH
            drawMicroHeader("ATTACK",in:CGRect(x:aInner.minX,y:aInner.minY,width:wN,height:7))
            drawMicroHeader("TIMING",in:CGRect(x:aInner.minX+wN,y:aInner.minY,width:wT,height:7),align:.center)
            drawMicroHeader("TO HIT",in:CGRect(x:aInner.minX+wN+wT,y:aInner.minY,width:wH,height:7),align:.center)
            drawMicroHeader("DAMAGE",in:CGRect(x:aInner.minX+wN+wT+wH,y:aInner.minY,width:wD,height:7),align:.left)
            for idx in 0..<4 {
                let ay = aInner.minY + 9 + CGFloat(idx)*30
                let topR = CGRect(x:aInner.minX,y:ay,width:aInner.width,height:13)
                drawZebraRow(topR,shaded:true)
                if idx < creature.attacks.count {
                    let atk = creature.attacks[idx]
                    let hitText = atk.resolution == .damage ? "Save / Effect" : signed(atk.bonus)
                    drawClassicText(atk.name,in:CGRect(x:topR.minX+3,y:ay+1.5,width:wN-4,height:11),size:6.8,weight:.bold,singleLine:true)
                    drawClassicText((atk.timing ?? .action).rawValue,in:CGRect(x:topR.minX+wN,y:ay+1.5,width:wT,height:11),size:6.2,align:.center,singleLine:true)
                    drawClassicText(hitText,in:CGRect(x:topR.minX+wN+wT,y:ay+1.5,width:wH,height:11),size:6.6,weight:.bold,align:.center,singleLine:true)
                    drawClassicText(atk.damage,in:CGRect(x:topR.minX+wN+wT+wH+2,y:ay+1.5,width:wD-4,height:11),size:6.6,singleLine:true)
                    if let d = atk.description,!d.isEmpty {
                        drawClassicText(d.replacingOccurrences(of:"\n",with:" "),in:CGRect(x:aInner.minX+3,y:ay+14,width:aInner.width-6,height:14),size:5.8,color:classicMuted)
                    }
                }
            }
            drawBoxBottomTitle("Attacks",in:atkBox)

            // Features & Traits side by side
            let ftY = atkBox.maxY + 6
            let ftH = endY - ftY
            let halfFT = (rightW - 6)/2
            let featBox = CGRect(x:rightX,y:ftY,width:halfFT,height:ftH)
            drawClassicFrame(featBox,fill:.white,cut:4.5,lineWidth:0.9)
            let descBlocks = creature.description.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? [] : [TacticalFeatureBlock(title:"Description",body:creature.description)]
            drawFeatureBlockList(descBlocks,emptyMessage:"No companion notes.",in:CGRect(x:featBox.minX+7,y:featBox.minY+6,width:featBox.width-14,height:featBox.height-20))
            drawBoxBottomTitle("Features",in:featBox)

            let traitBox = CGRect(x:featBox.maxX+6,y:ftY,width:halfFT,height:ftH)
            drawClassicFrame(traitBox,fill:.white,cut:4.5,lineWidth:0.9)
            let traitBlocks = (creature.traits ?? []).map { TacticalFeatureBlock(title:$0.name,body:$0.text) }
            drawFeatureBlockList(traitBlocks,emptyMessage:"No special traits.",in:CGRect(x:traitBox.minX+7,y:traitBox.minY+6,width:traitBox.width-14,height:traitBox.height-20))
            drawBoxBottomTitle("Traits",in:traitBox)
            y = endY
        }
    }

    // MARK: - Dense Tabular Auto-Paginating Spell Sheet

    func tacticalSpellPages(_ hero:Hero) {
        guard !hero.spells.isEmpty else { return }
        let m:CGFloat = 22
        let fullW = size.width - 2*m
        let endY = size.height - 24
        let preparedCount = hero.spells.filter { $0.prepared && $0.level > 0 }.count

        func drawSpellPageHeader(_ pageNum:Int,fullHeader:Bool) -> CGFloat {
            beginPage("SPELL SHEET \(pageNum)",runningHeader:false)
            let topY:CGFloat = 18
            if fullHeader {
                let leftW = fullW * 0.34
                let rightX = m + leftW + 6
                let rightW = fullW - leftW - 6
                drawClassicText("DRAKEBOUND",in:CGRect(x:m+4,y:topY,width:leftW-8,height:11),size:7.0,weight:.bold,serif:true,align:.center,singleLine:true)
                let ribbon = CGRect(x:m,y:topY+12,width:leftW,height:26)
                drawClassicFrame(ribbon,fill:.white,cut:5,lineWidth:1.0,double:true)
                drawFieldText(hero.name,fieldName:"SpellCharName",in:ribbon.insetBy(dx:6,dy:2),size:11.5,weight:.bold,serif:true,align:.center,singleLine:true)
                drawMicroHeader("CHARACTER NAME",in:CGRect(x:m+4,y:topY+40,width:leftW-8,height:8),align:.center)

                // Slot bubble matrix
                let slotFrame = CGRect(x:rightX,y:topY+2,width:rightW,height:46)
                drawClassicFrame(slotFrame,fill:.white,cut:4.5,lineWidth:0.9)
                let colW = (slotFrame.width - 10)/9
                for lvl in 1...9 {
                    let sx = slotFrame.minX + 5 + CGFloat(lvl-1)*colW
                    let ordinal = lvl == 1 ? "1ST" : lvl == 2 ? "2ND" : lvl == 3 ? "3RD" : "\(lvl)TH"
                    drawMicroHeader("\(ordinal) LEVEL",in:CGRect(x:sx,y:slotFrame.minY+3,width:colW,height:7),align:.center)
                    let total = hero.slots[lvl-1] + (hero.hasPactMagic && hero.effectivePactSlotLevel == lvl ? (hero.pactSlots ?? 0) : 0)
                    let used = hero.usedSlots[lvl-1] + (hero.hasPactMagic && hero.effectivePactSlotLevel == lvl ? (hero.pactSlotsUsed ?? 0) : 0)
                    if total > 0 {
                        let shown = min(6,total)
                        for b in 0..<shown {
                            let col = b % 2
                            let row = b / 2
                            let cx = sx + colW/2 - 5 + CGFloat(col)*10
                            let cy = slotFrame.minY + 14 + CGFloat(row)*9
                            let oval = NSBezierPath(ovalIn:CGRect(x:cx-3.2,y:cy-3.2,width:6.4,height:6.4))
                            if b < used { classicInk.setFill(); oval.fill() }
                            else { NSColor.white.setFill(); oval.fill() }
                            classicLine.setStroke(); oval.lineWidth = 0.7; oval.stroke()
                        }
                    } else {
                        drawClassicText("—",in:CGRect(x:sx,y:slotFrame.minY+16,width:colW,height:14),size:7.5,align:.center,color:classicRule,singleLine:true)
                    }
                }

                // Stat ribbon
                let statY = topY + 52
                let statTray = CGRect(x:m,y:statY,width:fullW,height:26)
                drawClassicFrame(statTray,fill:classicTray,cut:4.5,lineWidth:0.9)
                let stats:[(String,String)] = [
                    ("SPELLCASTING",hero.characterClass.uppercased()),
                    ("ABILITY",abilities[hero.castingAbility]),
                    ("PREPARED","\(preparedCount)"),
                    ("ATTACK BONUS",signed(hero.spellAttack + hero.testPenalty)),
                    ("SAVE DC","DC \(hero.spellDC)")
                ]
                let sW = (statTray.width - 12)/CGFloat(stats.count)
                for (i,(k,v)) in stats.enumerated() {
                    let bx = statTray.minX + 6 + CGFloat(i)*sW
                    drawMicroHeader(k,in:CGRect(x:bx,y:statTray.minY+3,width:sW-4,height:7),align:.center)
                    let pill = CGRect(x:bx+2,y:statTray.minY+10.5,width:sW-8,height:12.5)
                    NSColor.white.setFill(); NSBezierPath(roundedRect:pill,xRadius:2,yRadius:2).fill()
                    drawClassicText(v,in:pill,size:6.8,weight:.bold,align:.center,singleLine:true)
                }
                return statTray.maxY + 6
            } else {
                let bar = CGRect(x:m,y:topY,width:fullW,height:20)
                drawClassicFrame(bar,fill:classicTray,cut:4,lineWidth:0.85)
                drawClassicText("\(hero.name) · Spell Sheet \(pageNum) · \(abilities[hero.castingAbility]) · Save DC \(hero.spellDC) · Attack \(signed(hero.spellAttack+hero.testPenalty))",in:bar.insetBy(dx:8,dy:2),size:7.0,weight:.bold,align:.center,singleLine:true)
                return bar.maxY + 6
            }
        }

        // Table column widths
        let wPrep:CGFloat = 20
        let wName:CGFloat = 96
        let wSave:CGFloat = 24
        let wSchool:CGFloat = 28
        let wTime:CGFloat = 28
        let wRange:CGFloat = 44
        let wComp:CGFloat = 32
        let wDur:CGFloat = 48
        let wDesc = fullW - wPrep - wName - wSave - wSchool - wTime - wRange - wComp - wDur

        func drawSpellColumnsHeader(at hy:CGFloat) -> CGFloat {
            var cx = m
            for (lbl,w,align) in [
                ("PREP",wPrep,NSTextAlignment.center),
                ("SPELL",wName,.left),
                ("DESCRIPTION",wDesc,.left),
                ("SAVE",wSave,.center),
                ("SCHOOL",wSchool,.center),
                ("TIME",wTime,.center),
                ("RANGE",wRange,.center),
                ("COMP",wComp,.center),
                ("DURATION",wDur,.left)
            ] {
                drawMicroHeader(lbl,in:CGRect(x:cx+1,y:hy,width:w-2,height:8),align:align)
                cx += w
            }
            return hy + 9.5
        }

        func drawLevelBanner(_ level:Int,cont:Bool,at ly:CGFloat) -> CGFloat {
            let label:String
            if level == 0 { label = "CANTRIPS (0 LEVEL)" + (cont ? " · CONT." : "") }
            else {
                let ord = level == 1 ? "1ST" : level == 2 ? "2ND" : level == 3 ? "3RD" : "\(level)TH"
                label = "\(ord) LEVEL" + (cont ? " · CONT." : "")
            }
            let bW = min(150.0,fullW * 0.30)
            let banner = CGRect(x:m + (fullW - bW)/2,y:ly,width:bW,height:13.5)
            drawClassicFrame(banner,fill:classicHeaderFill,cut:3.5,lineWidth:0.85)
            drawClassicText(label,in:banner,size:6.4,weight:.bold,align:.center,singleLine:true)
            return ly + 15.5
        }

        var spellPageNum = 1
        var sy = drawSpellPageHeader(spellPageNum,fullHeader:true)
        let byLevel = Dictionary(grouping:hero.spells.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },by:\.level)
        let rowH:CGFloat = 12.2

        for level in 0...9 {
            guard let list = byLevel[level],!list.isEmpty else { continue }
            if sy + 15.5 + 9.5 + rowH > endY {
                spellPageNum += 1
                sy = drawSpellPageHeader(spellPageNum,fullHeader:false)
            }
            sy = drawLevelBanner(level,cont:false,at:sy)
            sy = drawSpellColumnsHeader(at:sy)

            for (idx,spell) in list.enumerated() {
                if sy + rowH > endY {
                    spellPageNum += 1
                    sy = drawSpellPageHeader(spellPageNum,fullHeader:false)
                    sy = drawLevelBanner(level,cont:true,at:sy)
                    sy = drawSpellColumnsHeader(at:sy)
                }
                let rowR = CGRect(x:m,y:sy,width:fullW,height:rowH-0.8)
                drawZebraRow(rowR,shaded:idx % 2 == 0,radius:1.0)

                var cx = m
                if level == 0 {
                    drawClassicText("★",in:CGRect(x:cx,y:sy,width:wPrep,height:rowH-0.8),size:6.4,align:.center,color:classicMuted,singleLine:true)
                } else {
                    drawFieldCheck(fieldName:"TacticalSpellPrep_\(level)_\(idx)",center:NSPoint(x:cx+wPrep/2,y:sy+(rowH-0.8)/2),radius:2.5,rank:spell.prepared ? 1:0)
                }
                cx += wPrep

                let spellTitle = spell.name + (spell.ritual == true ? " (R)" : "") + (spell.requiresConcentration ? " [C]" : "")
                drawClassicText(spellTitle,in:CGRect(x:cx+2,y:sy+0.5,width:wName-4,height:rowH-1),size:6.1,weight:spell.prepared || level == 0 ? .semibold:.regular,singleLine:true)
                cx += wName

                drawClassicText(spell.pdfShortSummary,in:CGRect(x:cx+2,y:sy+0.5,width:wDesc-4,height:rowH-1),size:5.7,color:classicInk,singleLine:true)
                cx += wDesc

                drawClassicText(spell.pdfSaveCode,in:CGRect(x:cx,y:sy+0.5,width:wSave,height:rowH-1),size:5.8,align:.center,singleLine:true)
                cx += wSave
                drawClassicText(spell.pdfSchoolAbbrev,in:CGRect(x:cx,y:sy+0.5,width:wSchool,height:rowH-1),size:5.8,align:.center,singleLine:true)
                cx += wSchool
                drawClassicText(spell.pdfTimeAbbrev,in:CGRect(x:cx,y:sy+0.5,width:wTime,height:rowH-1),size:5.8,align:.center,singleLine:true)
                cx += wTime
                drawClassicText(spell.pdfRangeAbbrev,in:CGRect(x:cx,y:sy+0.5,width:wRange,height:rowH-1),size:5.8,align:.center,singleLine:true)
                cx += wRange
                drawClassicText(spell.pdfCompAbbrev,in:CGRect(x:cx,y:sy+0.5,width:wComp,height:rowH-1),size:5.8,align:.center,singleLine:true)
                cx += wComp
                drawClassicText(spell.pdfDurationAbbrev,in:CGRect(x:cx+2,y:sy+0.5,width:wDur-3,height:rowH-1),size:5.8,singleLine:true)

                sy += rowH
            }
            sy += 4
        }
        y = endY
    }

    // MARK: - Player Quick Reference Page

    func drawAOEDiagrams(in box:CGRect) {
        drawClassicFrame(box,fill:.white,cut:5,lineWidth:0.9)
        let inner = box.insetBy(dx:6,dy:3)
        let cellW = inner.width / 5
        let labels = ["LINE","CONE","CUBE","SPHERE","CYLINDER"]
        let shapeTop = inner.minY + 1
        let shapeH:CGFloat = 24

        for (idx,title) in labels.enumerated() {
            let cx = inner.minX + CGFloat(idx)*cellW + cellW/2
            let cy = shapeTop + shapeH/2
            let fillCol = NSColor(calibratedWhite:0.78,alpha:1)

            switch idx {
            case 0: // LINE
                let origin = NSPoint(x:cx-18,y:cy)
                let rect = CGRect(x:origin.x,y:cy-4.5,width:36,height:9)
                fillCol.setFill(); NSBezierPath(rect:rect).fill()
                classicLine.setStroke(); let b = NSBezierPath(rect:rect); b.lineWidth = 0.7; b.stroke()
                let dot = NSBezierPath(ovalIn:CGRect(x:origin.x-2,y:origin.y-2,width:4,height:4))
                classicInk.setFill(); dot.fill()
            case 1: // CONE
                let tip = NSPoint(x:cx-15,y:cy)
                let p = NSBezierPath()
                p.move(to:tip)
                p.line(to:NSPoint(x:cx+15,y:cy-10.5))
                p.line(to:NSPoint(x:cx+15,y:cy+10.5))
                p.close()
                fillCol.setFill(); p.fill()
                classicLine.setStroke(); p.lineWidth = 0.7; p.stroke()
                let dot = NSBezierPath(ovalIn:CGRect(x:tip.x-2,y:tip.y-2,width:4,height:4))
                classicInk.setFill(); dot.fill()
            case 2: // CUBE
                let sq = CGRect(x:cx-9.5,y:cy-9.5,width:19,height:19)
                fillCol.setFill(); NSBezierPath(rect:sq).fill()
                classicLine.setStroke(); let b = NSBezierPath(rect:sq); b.lineWidth = 0.7; b.stroke()
                let dot = NSBezierPath(ovalIn:CGRect(x:sq.minX-2,y:cy-2,width:4,height:4))
                classicInk.setFill(); dot.fill()
            case 3: // SPHERE
                let orb = NSBezierPath(ovalIn:CGRect(x:cx-10.5,y:cy-10.5,width:21,height:21))
                fillCol.setFill(); orb.fill()
                classicLine.setStroke(); orb.lineWidth = 0.7; orb.stroke()
                let arc = NSBezierPath(ovalIn:CGRect(x:cx-10.5,y:cy-3.5,width:21,height:7))
                classicMuted.setStroke(); arc.lineWidth = 0.45; arc.stroke()
                let dot = NSBezierPath(ovalIn:CGRect(x:cx-2,y:cy-2,width:4,height:4))
                classicInk.setFill(); dot.fill()
            default: // CYLINDER
                let body = CGRect(x:cx-9,y:cy-7,width:18,height:15)
                fillCol.setFill(); NSBezierPath(rect:body).fill()
                let topCap = NSBezierPath(ovalIn:CGRect(x:cx-9,y:cy-10.5,width:18,height:7))
                let botCap = NSBezierPath(ovalIn:CGRect(x:cx-9,y:cy+4.5,width:18,height:7))
                fillCol.setFill(); botCap.fill()
                NSColor(calibratedWhite:0.88,alpha:1).setFill(); topCap.fill()
                classicLine.setStroke()
                topCap.lineWidth = 0.7; topCap.stroke()
                botCap.lineWidth = 0.7; botCap.stroke()
                let sides = NSBezierPath(); sides.lineWidth = 0.7
                sides.move(to:NSPoint(x:cx-9,y:cy-7)); sides.line(to:NSPoint(x:cx-9,y:cy+8))
                sides.move(to:NSPoint(x:cx+9,y:cy-7)); sides.line(to:NSPoint(x:cx+9,y:cy+8))
                sides.stroke()
                let dot = NSBezierPath(ovalIn:CGRect(x:cx-2,y:cy-8.5,width:4,height:4))
                classicInk.setFill(); dot.fill()
            }
            drawMicroHeader(title,in:CGRect(x:inner.minX+CGFloat(idx)*cellW,y:shapeTop+shapeH+1,width:cellW,height:7),align:.center)
        }
        drawBoxBottomTitle("Area of Effect",in:box)
    }

    func drawReferenceEntries(_ entries:[(title:String,tag:String,body:String)],in rect:CGRect,fontSize:CGFloat = 6.0) {
        let attr = NSMutableAttributedString()
        let p = NSMutableParagraphStyle(); p.lineBreakMode = .byWordWrapping; p.lineSpacing = 1.0; p.paragraphSpacing = 2.6
        for (idx,e) in entries.enumerated() {
            if idx > 0 { attr.append(NSAttributedString(string:"\n")) }
            attr.append(NSAttributedString(string:e.title,attributes:[
                .font:classicFont(size:fontSize+0.2,weight:.bold,serif:false),
                .foregroundColor:classicInk,
                .paragraphStyle:p
            ]))
            if !e.tag.isEmpty {
                attr.append(NSAttributedString(string:" (\(e.tag))",attributes:[
                    .font:classicFont(size:fontSize-0.5,weight:.semibold,serif:false),
                    .foregroundColor:classicMuted,
                    .paragraphStyle:p
                ]))
            }
            attr.append(NSAttributedString(string:": " + e.body,attributes:[
                .font:classicFont(size:fontSize,weight:.regular,serif:false),
                .foregroundColor:classicInk,
                .paragraphStyle:p
            ]))
        }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect:rect).addClip()
        attr.draw(with:rect,options:[.usesLineFragmentOrigin,.usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
    }

    func tacticalReferencePage(_ hero:Hero) {
        beginPage("PLAYER REFERENCE",runningHeader:false)
        let m:CGFloat = 22
        let fullW = size.width - 2*m
        let topY:CGFloat = 18
        let endY = size.height - 24

        // Header: Title + AOE Diagrams
        let titleW = fullW * 0.34
        let aoeX = m + titleW + 6
        let aoeW = fullW - titleW - 6
        let headerH:CGFloat = 56
        drawClassicText("DRAKEBOUND",in:CGRect(x:m+4,y:topY+2,width:titleW-8,height:11),size:7.5,weight:.bold,serif:true,align:.center,singleLine:true)
        let banner = CGRect(x:m,y:topY+14,width:titleW,height:27)
        drawClassicFrame(banner,fill:.white,cut:5,lineWidth:1.0,double:true)
        drawClassicText("PLAYER REFERENCE",in:banner,size:10.5,weight:.bold,serif:true,align:.center,singleLine:true)
        drawMicroHeader("\(hero.edition) RULES SUMMARY",in:CGRect(x:m+4,y:topY+44,width:titleW-8,height:8),align:.center)
        drawAOEDiagrams(in:CGRect(x:aoeX,y:topY+1,width:aoeW,height:headerH))

        let bodyTop = topY + headerH + 7
        let bodyH = endY - bodyTop
        let colGap:CGFloat = 8
        let leftW = fullW * 0.515
        let rightX = m + leftW + colGap
        let rightW = fullW - leftW - colGap

        // LEFT COLUMN: Combat Actions | Attack Actions & Cover | Movement
        let cActH = bodyH * 0.36
        let cActBox = CGRect(x:m,y:bodyTop,width:leftW,height:cActH)
        drawClassicFrame(cActBox,fill:.white,cut:4.5,lineWidth:0.9)
        let cActLeft:[(String,String,String)] = [
            ("ATTACK","Action","Make one weapon or unarmed strike, or multiple strikes if you have Extra Attack."),
            ("MAGIC / CAST","Varies","Cast a spell, use a magic item, or activate a magical feature requiring an action."),
            ("DASH","Action","Gain extra movement equal to your Speed for the current turn."),
            ("DISENGAGE","Action","Your movement doesn't provoke Opportunity Attacks for the rest of the turn."),
            ("DODGE","Action","Attackers you see have Disadvantage; you have Advantage on Dexterity saves."),
            ("HELP","Action","Grant an ally Advantage on their next ability check or attack roll within 5 ft.")
        ]
        let cActRight:[(String,String,String)] = [
            ("HIDE","Action","Make a Dex (Stealth) check while heavily obscured or behind cover to become hidden."),
            ("READY","Action","Set a trigger to act as a Reaction; readying a spell uses your Concentration."),
            ("SEARCH","Action","Make a Wis (Insight, Medicine, Perception, or Survival) check to discern details."),
            ("STUDY / INFLUENCE","Action","Recall lore with Intelligence or persuade/intimidate/deceive with Charisma."),
            ("UTILIZE / OBJECT","Action","Interact with a second object, drink a potion, or operate adventuring gear."),
            ("ESCAPE GRAPPLE","Action","Win a Str (Athletics) or Dex (Acrobatics) check vs. the grapple's Escape DC.")
        ]
        let innerCW = (cActBox.width - 18)/2
        drawReferenceEntries(cActLeft,in:CGRect(x:cActBox.minX+6,y:cActBox.minY+6,width:innerCW,height:cActBox.height-20),fontSize:5.9)
        drawReferenceEntries(cActRight,in:CGRect(x:cActBox.minX+12+innerCW,y:cActBox.minY+6,width:innerCW,height:cActBox.height-20),fontSize:5.9)
        drawBoxBottomTitle("Combat Actions",in:cActBox)

        let atkRuleY = cActBox.maxY + 6
        let atkRuleH = bodyH * 0.36
        let atkRuleBox = CGRect(x:m,y:atkRuleY,width:leftW,height:atkRuleH)
        drawClassicFrame(atkRuleBox,fill:.white,cut:4.5,lineWidth:0.9)
        let atkRules:[(String,String,String)] = [
            ("MELEE ATTACK","5 ft","Roll d20 + ability mod + proficiency vs. target AC. Unarmed strikes use Strength."),
            ("RANGED ATTACK","Normal / Long","Disadvantage beyond normal range, or when an active hostile is within 5 ft."),
            ("TWO-WEAPON FIGHTING","Light","Light melee off-hand attack as Bonus Action (without adding ability mod to damage)."),
            ("GRAPPLE","Unarmed","Target within reach ≤1 size larger; target makes Str save vs. 8 + Str mod + prof."),
            ("SHOVE","Unarmed","Push target 5 ft away or knock Prone; Str/Dex save vs. 8 + Str mod + prof."),
            ("OPPORTUNITY ATTACK","Reaction","Make one melee strike when a hostile you can see leaves your reach."),
            ("CRITICAL HIT","Nat 20","Roll all of the attack's damage dice twice, then add modifiers once.")
        ]
        drawReferenceEntries(atkRules,in:CGRect(x:atkRuleBox.minX+7,y:atkRuleBox.minY+6,width:atkRuleBox.width-14,height:atkRuleBox.height-50),fontSize:5.9)
        let coverBox = CGRect(x:atkRuleBox.minX+7,y:atkRuleBox.maxY-42,width:atkRuleBox.width-14,height:27)
        drawClassicFrame(coverBox,fill:classicHeaderFill,cut:3,lineWidth:0.75)
        drawClassicText("COVER:  Half (+2 AC & Dex saves)   ·   Three-Quarters (+5 AC & Dex saves)   ·   Total (Cannot be targeted directly)",in:coverBox.insetBy(dx:6,dy:4),size:5.8,weight:.medium)
        drawBoxBottomTitle("Attack Rules & Cover",in:atkRuleBox)

        let moveY = atkRuleBox.maxY + 6
        let moveBox = CGRect(x:m,y:moveY,width:leftW,height:endY-moveY)
        drawClassicFrame(moveBox,fill:.white,cut:4.5,lineWidth:0.9)
        let moveRules:[(String,String,String)] = [
            ("MOVE","Speed","Move up to your Speed each turn; split movement before, between, or after actions."),
            ("DIFFICULT TERRAIN","×2 cost","Every 1 ft of movement in difficult terrain costs 1 extra ft (2 ft total)."),
            ("CLIMB / SWIM","×2 cost","Each 1 ft costs 1 extra ft unless you have a climb or swim speed."),
            ("CRAWL / STAND UP","×2 / ½ Speed","Crawling costs 1 extra ft per ft; standing from Prone costs ½ your Speed."),
            ("HIGH / LONG JUMP","Str","Long jump: Str score ft (10 ft run) or ½. High jump: 3 + Str mod ft or ½."),
            ("CREATURE SPACES","","Move through allies freely; hostile spaces require ≥2 sizes difference (difficult terrain).")
        ]
        drawReferenceEntries(moveRules,in:CGRect(x:moveBox.minX+7,y:moveBox.minY+6,width:moveBox.width-14,height:moveBox.height-20),fontSize:5.9)
        drawBoxBottomTitle("Movement",in:moveBox)

        // RIGHT COLUMN: Conditions + Exhaustion | Light & Vision | Travel, Rests & Survival
        let condH = bodyH * 0.55
        let condBox = CGRect(x:rightX,y:bodyTop,width:rightW,height:condH)
        drawClassicFrame(condBox,fill:.white,cut:4.5,lineWidth:0.9)
        let condLeft:[(String,String,String)] = [
            ("BLINDED","","Fail sight checks. Your attacks Disadv.; attacks vs. you Adv."),
            ("CHARMED","","Can't harm charmer. Charmer has Adv. on social checks with you."),
            ("DEAFENED","","Can't hear; auto-fail ability checks requiring hearing."),
            ("FRIGHTENED","","Disadv. on checks/attacks while source visible; can't approach."),
            ("GRAPPLED","","Speed 0; ends if grappler Incapacitated or moved out of reach."),
            ("INCAPACITATED","","No Actions, Bonus Actions, or Reactions; Concentration ends."),
            ("INVISIBLE","","Unseen; Adv. on Initiative & attacks; attacks vs. you Disadv.")
        ]
        let condRight:[(String,String,String)] = [
            ("PARALYZED","","Incapacitated, Speed 0, fail Str/Dex saves; hits within 5 ft crit."),
            ("PETRIFIED","","Incapacitated, Speed 0, Resist all damage, immune to poison."),
            ("POISONED","","Disadvantage on all attack rolls and ability checks."),
            ("PRONE","","Crawl only; attacks Disadv.; melee ≤5 ft Adv., ranged Disadv."),
            ("RESTRAINED","","Speed 0, Disadv. on Dex saves & attacks; attacks vs. you Adv."),
            ("STUNNED","","Incapacitated, fail Str/Dex saves; attacks vs. you have Adv."),
            ("UNCONSCIOUS","","Incapacitated, Prone, drop held items, fail Str/Dex saves; 5 ft crit.")
        ]
        let cW = (condBox.width - 16)/2
        let exhBoxH:CGFloat = 48
        drawReferenceEntries(condLeft,in:CGRect(x:condBox.minX+6,y:condBox.minY+6,width:cW,height:condBox.height-exhBoxH-22),fontSize:5.7)
        drawReferenceEntries(condRight,in:CGRect(x:condBox.minX+10+cW,y:condBox.minY+6,width:cW,height:condBox.height-exhBoxH-22),fontSize:5.7)

        let exhBox = CGRect(x:condBox.minX+6,y:condBox.maxY-exhBoxH-14,width:condBox.width-12,height:exhBoxH)
        drawClassicFrame(exhBox,fill:classicHeaderFill,cut:3.5,lineWidth:0.8)
        let exhText = hero.edition == "2024"
            ? "EXHAUSTION (2024): Cumulative levels 1–6. Each level gives −2 to all D20 Tests (attacks, checks, saves) and −5 ft to Speed. Level 6 = Death. Long Rest removes 1 level."
            : "EXHAUSTION (2014): 1: Disadv. ability checks · 2: Speed halved · 3: Disadv. attacks & saves · 4: Max HP halved · 5: Speed 0 · 6: Death. Long Rest removes 1 level (with food & water)."
        drawClassicText(exhText,in:exhBox.insetBy(dx:6,dy:4),size:5.7,weight:.medium)
        drawBoxBottomTitle("Conditions & Exhaustion",in:condBox)

        let lightY = condBox.maxY + 6
        let lightH = bodyH * 0.17
        let lightBox = CGRect(x:rightX,y:lightY,width:rightW,height:lightH)
        drawClassicFrame(lightBox,fill:.white,cut:4.5,lineWidth:0.9)
        let lightRules:[(String,String,String)] = [
            ("LIGHTLY OBSCURED","Dim Light","Disadvantage on Wis (Perception) checks relying on sight."),
            ("HEAVILY OBSCURED","Darkness","Creatures trying to see into the area effectively have Blinded."),
            ("DARKVISION","","Treat Dim Light as Bright Light and Darkness as Dim (gray shades)."),
            ("BLINDSIGHT / TRUESIGHT","","Perceive without sight / see through darkness, illusions & invisible.")
        ]
        drawReferenceEntries(lightRules,in:CGRect(x:lightBox.minX+7,y:lightBox.minY+6,width:lightBox.width-14,height:lightBox.height-19),fontSize:5.8)
        drawBoxBottomTitle("Light & Vision",in:lightBox)

        let advY = lightBox.maxY + 6
        let advBox = CGRect(x:rightX,y:advY,width:rightW,height:endY-advY)
        drawClassicFrame(advBox,fill:.white,cut:4.5,lineWidth:0.9)
        let paceR = CGRect(x:advBox.minX+6,y:advBox.minY+6,width:advBox.width-12,height:33)
        drawClassicFrame(paceR,fill:classicHeaderFill,cut:3,lineWidth:0.75)
        drawClassicText("TRAVEL PACE:  Fast (400 ft/min · 4 mi/hr · 30 mi/day · −5 Passive Perc)   |   Normal (300 ft/min · 3 mi/hr · 24 mi/day)   |   Slow (200 ft/min · 2 mi/hr · 18 mi/day · Stealth allowed)",in:paceR.insetBy(dx:6,dy:4),size:5.5,weight:.medium)
        let advRules:[(String,String,String)] = [
            ("SHORT REST","1 hour","Spend Hit Dice (+ Con mod) to regain HP and recover SR features."),
            ("LONG REST","8 hours","Regain all HP and spent Hit Dice (½ in 2014, all in 2024)."),
            ("CONCENTRATION","DC 10 / ½ Dmg","Con save when taking damage; ends if Incapacitated or casting another."),
            ("DEATH SAVES","DC 10","3 successes stabilize; 3 failures kill. Nat 20 = 1 HP; Nat 1 = 2 fails."),
            ("FALLING / SUFFOCATE","","1d6 Bludgeoning per 10 ft (max 20d6) + Prone. Breath = 1 + Con mod min.")
        ]
        drawReferenceEntries(advRules,in:CGRect(x:advBox.minX+7,y:paceR.maxY+5,width:advBox.width-14,height:advBox.maxY-16-(paceR.maxY+5)),fontSize:5.8)
        drawBoxBottomTitle("Adventuring, Rests & Survival",in:advBox)
        y = endY
    }
}
