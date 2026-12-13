import AppKit
import PDFKit

@main struct CharacterPDFTests {
    static func main() throws {
        var hero = Hero.sample
        hero.playerName = "Alex"
        hero.experiencePoints = "6,500"
        hero.personalityTraits = "Always asks questions twice before opening a suspicious door."
        hero.ideals = "Knowledge belongs to everyone who respects its risks."
        hero.bonds = "Gundren entrusted me with the Phandalin map."
        hero.flaws = "Easily distracted by arcane runes."
        hero.age = "124"
        hero.height = "5'10\""
        hero.weight = "145 lb"
        hero.eyes = "Amber"
        hero.skin = "Fair"
        hero.hair = "Silver"
        hero.factionName = "Harpers"
        hero.alliesAndOrganizations = "Gundren Rockseeker · Sildar Hallwinter"
        hero.backstory = "Apprenticed in Neverwinter before setting out along the High Road."
        hero.treasure = "Signet ring of tarnished silver (25 gp)"
        hero.pactSlots = 2
        hero.pactSlotsUsed = 1
        hero.pactSlotLevel = 3
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:32,pixelsHigh:32,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        hero.factionSymbol = rep.representation(using:.png,properties:[:])
        if CommandLine.arguments.count > 1 {
            let archive = try JSONDecoder().decode(Archive.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1])))
            hero = archive.heroes.first { $0.name == "Shennie Dia" } ?? archive.heroes[0]
        }
        let before = hero

        // 1. Classic 3-page fillable sheet (default)
        let classicData = try CharacterPDF.data(for:hero)
        guard let classicDoc = PDFDocument(data:classicData) else { fatalError("Invalid classic PDF") }
        assert(classicDoc.pageCount == 3,"Classic sheet must be 3 pages, got \(classicDoc.pageCount)")
        let p0 = classicDoc.page(at:0)!
        let p1 = classicDoc.page(at:1)!
        let p2 = classicDoc.page(at:2)!
        assert((p0.string ?? "").contains("SAVING THROWS") && (p0.string ?? "").contains("SKILLS"))
        assert((p1.string ?? "").contains("CHARACTER APPEARANCE") && (p1.string ?? "").contains("CHARACTER BACKSTORY"))
        assert((p2.string ?? "").contains("SPELLCASTING CLASS") && (p2.string ?? "").contains("CANTRIPS"))
        func fieldValue(_ page:PDFPage,_ name:String) -> String? { page.annotations.first(where:{ $0.fieldName == name })?.widgetStringValue }
        assert(fieldValue(p0,"CharacterName") == hero.name)
        assert(fieldValue(p0,"Equipment")?.isEmpty == false)
        assert((p0.annotations.first(where:{ $0.fieldName == "PersonalityTraits" })?.font?.pointSize ?? 12) <= 8.0,"PersonalityTraits widget must preserve small font size")
        assert((p0.annotations.first(where:{ $0.fieldName == "Equipment" })?.font?.pointSize ?? 12) <= 8.0,"Equipment widget must preserve small font size")
        assert((p0.annotations.first(where:{ $0.fieldName == "FeaturesTraits" })?.font?.pointSize ?? 12) <= 8.0,"FeaturesTraits widget must preserve small font size")
        assert((p0.annotations.first(where:{ $0.fieldName == "HPCurrent" })?.font?.pointSize ?? 0) >= 15.0,"HPCurrent widget must preserve large font size")
        for item in hero.items { assert(fieldValue(p0,"Equipment")!.contains(item.name),"Missing classic fillable item: "+item.name) }
        let p2FieldText = p2.annotations.compactMap(\.widgetStringValue).joined(separator:"\n")
        for spell in hero.spells { assert(p2FieldText.contains(spell.name),"Missing classic fillable spell: "+spell.name) }
        assert(p0.annotations.first(where:{ $0.fieldName == "CheckSaveINT" })?.buttonWidgetState == .onState)
        assert(p0.annotations.first(where:{ $0.fieldName == "CheckSaveSTR" })?.buttonWidgetState == .offState)
        assert(p2.annotations.contains(where:{ ($0.fieldName ?? "").hasPrefix("SpellName_L0_") && ($0.widgetStringValue ?? "").isEmpty }),"Blank fillable spell rows must be present")
        // Verify editing a form field and re-saving preserves user input
        p0.annotations.first(where:{ $0.fieldName == "HPCurrent" })!.widgetStringValue = "19"
        let editedDoc = PDFDocument(data:classicDoc.dataRepresentation()!)!
        assert(editedDoc.page(at:0)!.annotations.first(where:{ $0.fieldName == "HPCurrent" })?.widgetStringValue == "19")
        assert(hero == before)

        // 1b. Classic 3-page flat print sheet
        var flatClassic = CharacterPDFOptions(); flatClassic.fillable = false
        let flatDoc = PDFDocument(data:try CharacterPDF.data(for:hero,options:flatClassic))!
        assert(flatDoc.pageCount == 3)
        for item in hero.items { assert(flatDoc.page(at:0)!.string!.contains(item.name),"Missing flat classic item: "+item.name) }
        for spell in hero.spells { assert(flatDoc.page(at:2)!.string!.contains(spell.name),"Missing flat classic spell: "+spell.name) }

        try FileManager.default.createDirectory(atPath:"output/pdf",withIntermediateDirectories:true)
        try FileManager.default.createDirectory(atPath:"build",withIntermediateDirectories:true)
        try classicData.write(to:URL(fileURLWithPath:"output/pdf/character-sheet.pdf"))
        for i in 0..<classicDoc.pageCount {
            let page = classicDoc.page(at:i)!
            let image = page.thumbnail(of:NSSize(width:900,height:1250),for:.mediaBox)
            let bitmap = NSBitmapImageRep(data:image.tiffRepresentation!)!
            try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/pdf-classic-page-\(i+1).png"))
        }

        // Classic Letter overflow + appendices
        var classicLetter = CharacterPDFOptions(); classicLetter.letter = true
        let classicLetterDoc = PDFDocument(data:try CharacterPDF.data(for:hero,options:classicLetter))!
        assert(classicLetterDoc.pageCount == 3)
        let letterEq = classicLetterDoc.page(at:0)!.annotations.first(where:{ $0.fieldName == "Equipment" })?.widgetStringValue ?? ""
        for item in hero.items { assert(letterEq.contains(item.name),"Classic Letter missing item: "+item.name) }
        let letterSpellText = classicLetterDoc.page(at:2)!.annotations.compactMap(\.widgetStringValue).joined(separator:"\n")
        for spell in hero.spells { assert(letterSpellText.contains(spell.name),"Classic Letter missing spell: "+spell.name) }

        var crowdedClassic = hero; crowdedClassic.spells = (0..<200).map { Spell(name:"Test spell \($0)",level:$0%10) }
        let classicOverflow = PDFDocument(data:try CharacterPDF.data(for:crowdedClassic))!
        assert(classicOverflow.pageCount == 3 && classicOverflow.string!.contains("Spell Reference"))

        // 2. Compact 2-page sheet
        var compactOpts = CharacterPDFOptions(); compactOpts.style = .compact
        let data = try CharacterPDF.data(for:hero,options:compactOpts)
        guard let document = PDFDocument(data:data) else { fatalError("Invalid compact PDF") }
        let text = document.string ?? ""
        assert(document.pageCount == 2 && text.contains(hero.name) && text.contains("SAVING THROWS") && text.contains("SKILLS"))
        if hero.hasPactMagic { assert(text.contains("Pact Lv\(hero.effectivePactSlotLevel)"),"Compact sheet must include Pact Magic slots") }
        for spell in hero.spells { assert(text.contains(spell.name),"Missing spell: "+spell.name) }
        for item in hero.items { assert(text.contains(item.name),"Missing item: "+item.name) }
        assert(document.page(at:1)!.string!.contains("SPELLBOOK"))

        var full = CharacterPDFOptions(); full.style = .compact; full.spellDescriptions = true; full.featureDescriptions = true; full.equipmentDescriptions = true
        let detailed = PDFDocument(data:try CharacterPDF.data(for:hero,options:full))!
        assert(detailed.pageCount > document.pageCount)
        try detailed.dataRepresentation()!.write(to:URL(fileURLWithPath:"build/pdf-full-reference-test.pdf"))

        var letter = CharacterPDFOptions(); letter.style = .compact; letter.letter = true
        let letterPDF = PDFDocument(data:try CharacterPDF.data(for:hero,options:letter))!
        assert(letterPDF.pageCount == 2)
        for item in hero.items { assert(letterPDF.string!.contains(item.name),"Letter missing item: "+item.name) }
        for spell in hero.spells { assert(letterPDF.page(at:1)!.string!.contains(spell.name),"Spell missing from page two") }
        var packed=hero; packed.items=(0..<50).map { Item(name:"Inventory entry \($0)") }; packed.items.append(Item(name:"LastInventoryEntry"))
        var inventoryOptions=CharacterPDFOptions(); inventoryOptions.style = .compact; inventoryOptions.equipmentDescriptions=true
        let inventoryReference=PDFDocument(data:try CharacterPDF.data(for:packed,options:inventoryOptions))!
        assert(inventoryReference.string!.contains("LastInventoryEntry"))
        var crowded=hero; crowded.spells = (0..<200).map { Spell(name:"Test spell \($0)",level:$0%10) }
        let overflow=PDFDocument(data:try CharacterPDF.data(for:crowded,options:compactOpts))!
        assert(overflow.pageCount == 2 && overflow.string!.contains("additional spells"))
        if hero.name == "Shennie Dia" { assert(letterPDF.page(at:0)!.string!.contains("Staff"),"Overview attack spilled from Letter page") }
        var long = hero; long.journalEntries = [JournalEntry(title:"Long note",description:String(repeating:"Long-form text with Unicode: Şennie, déjà vu, dragon. ",count:1500)+"EndOfLongNoteToken")]
        var options = CharacterPDFOptions(); options.journal = true; options.letter = true
        let stress = PDFDocument(data:try CharacterPDF.data(for:long,options:options))!
        assert(stress.string!.contains("EndOfLongNoteToken"))
        assert(stress.pageCount > classicDoc.pageCount)
        try stress.dataRepresentation()!.write(to:URL(fileURLWithPath:"build/pdf-pagination-test.pdf"))
        for i in 0..<document.pageCount {
            let page = document.page(at:i)!
            let image = page.thumbnail(of:NSSize(width:900,height:1250),for:.mediaBox)
            let bitmap = NSBitmapImageRep(data:image.tiffRepresentation!)!
            try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/pdf-page-\(i+1).png"))
        }
        let exportTempDir = FileManager.default.temporaryDirectory.appendingPathComponent("drakebound-pdf-export-\(UUID().uuidString)",isDirectory:true)
        try FileManager.default.createDirectory(at:exportTempDir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:exportTempDir) }
        assert(CharacterPDF.suggestedFilename(for:"Shennie/Dia: Lv5") == "Shennie-Dia- Lv5 - Character sheet.pdf")
        assert(CharacterPDF.suggestedFilename(for:"   ") == "Character - Character sheet.pdf")
        assert(CharacterPDF.defaultDirectoryURL(storedPath:exportTempDir.path)?.standardizedFileURL == exportTempDir.standardizedFileURL)
        assert(CharacterPDF.defaultDirectoryURL(storedPath:"/nonexistent-\(UUID().uuidString)") == FileManager.default.urls(for:.documentDirectory,in:.userDomainMask).first)
        let homeFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Sheet.pdf")
        assert(CharacterPDF.displayPath(for:homeFile) == "~/Documents/Sheet.pdf")
        let exportedURL = exportTempDir.appendingPathComponent(CharacterPDF.suggestedFilename(for:hero.name))
        var revealedURLs:[URL] = []
        try CharacterPDF.export(hero:hero,options:CharacterPDFOptions(),to:exportedURL,reveal:{ revealedURLs = $0 })
        assert(revealedURLs == [exportedURL],"Export must auto-reveal the saved PDF in Finder")
        assert(PDFDocument(url:exportedURL)?.pageCount == 3,"Exported PDF file must be readable at target URL")

        // 3. Tactical Sheet (Combat P1, Features/3-Col Equipment P2, Companion, Tabular Spells, Player Reference)
        var tacticalHero = hero
        tacticalHero.damageResistances = ["Necrotic","Radiant"]
        tacticalHero.counters = [
            ResourceCounter(name:"Wild Shape",current:1,maximum:2,reset:.shortRest),
            ResourceCounter(name:"Arcane Recovery",current:1,maximum:1,reset:.longRest)
        ]
        tacticalHero.featureEntries = [
            CharacterFeature(name:"Spellcasting",text:"Cast prepared spells using your spellcasting ability.",category:.classFeature,source:"Wizard 1"),
            CharacterFeature(name:"Arcane Recovery",text:"Once per day after a short rest, recover spell slots with combined level up to half your level.",counter:ResourceCounter(name:"Arcane Recovery",current:1,maximum:1,reset:.longRest),category:.classFeature,source:"Wizard 1",timing:.other),
            CharacterFeature(name:"Researcher",text:"When you attempt to learn or recall a piece of lore, you know where and from whom you can obtain it.",category:.background,source:"Sage"),
            CharacterFeature(name:"Fey Ancestry",text:"You have advantage on saving throws against being charmed, and magic cannot put you to sleep.",category:.ancestry,source:"High Elf")
        ]
        tacticalHero.creatures = [
            Creature(
                name:"Wildfire Spirit",
                kind:"Summon",
                type:"Elemental",
                hp:45,
                maximumHP:45,
                ac:13,
                speed:30,
                scores:[10,14,14,13,15,11],
                attacks:[
                    CreatureAttack(name:"Flame Seed",bonus:7,damage:"1d6+3 Fire",description:"Ranged spell attack, 60 ft",timing:.action,resolution:.attack),
                    CreatureAttack(name:"Fiery Teleportation",bonus:15,damage:"1d6+3 Fire",description:"Teleport 15 ft; Dex save DC 15 in 5 ft",timing:.action,resolution:.damage)
                ],
                description:"Obeys your commands and acts immediately after your turn.",
                traits:[CharacterFeature(name:"Enhanced Bond",text:"Spells you cast can originate from the spirit's space.")]
            )
        ]
        let tacticalOpts = CharacterPDFOptions(style:.tactical,fillable:true,letter:false,companionSheets:true,playerReference:true)
        let tacticalData = try CharacterPDF.data(for:tacticalHero,options:tacticalOpts)
        guard let tacticalDoc = PDFDocument(data:tacticalData) else { fatalError("Invalid tactical PDF") }
        assert(tacticalDoc.pageCount == 5,"Expected 5 tactical pages (P1, P2, Companion, Spells, Reference), got \(tacticalDoc.pageCount)")
        try tacticalData.write(to:URL(fileURLWithPath:"output/pdf/tactical-sheet.pdf"))
        for i in 0..<tacticalDoc.pageCount {
            let page = tacticalDoc.page(at:i)!
            let image = page.thumbnail(of:NSSize(width:900,height:1250),for:.mediaBox)
            let bitmap = NSBitmapImageRep(data:image.tiffRepresentation!)!
            try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/pdf-tactical-page-\(i+1).png"))
        }
        let tp0 = tacticalDoc.page(at:0)!
        let tp1 = tacticalDoc.page(at:1)!
        let tp2 = tacticalDoc.page(at:2)!
        let tp3 = tacticalDoc.page(at:3)!
        let tp4 = tacticalDoc.page(at:4)!
        assert((tp0.annotations.first(where:{ $0.fieldName == "Resistance1" })?.font?.pointSize ?? 12) <= 8.0,"Tactical widgets must preserve small font size")
        assert((tp0.annotations.first(where:{ $0.fieldName == "SkillMedicine" })?.font?.pointSize ?? 12) <= 8.0,"Wrapped /DA widget SkillMedicine must preserve small font size")
        assert((tp0.string ?? "").contains("LIMITED FEATURES") && (tp0.string ?? "").contains("ACTIONS") && (tp0.string ?? "").contains("PROFICIENCIES"))
        assert((tp1.string ?? "").contains("CLASS FEATURES & FEATS") && (tp1.string ?? "").contains("ADVENTURING GEAR") && (tp1.string ?? "").contains("ATTUNED MAGICAL ITEMS"))
        let tp2Widgets = tp2.annotations.compactMap(\.widgetStringValue).joined(separator:"\n")
        assert(((tp2.string ?? "") + "\n" + tp2Widgets).contains("Wildfire Spirit") && (tp2.string ?? "").contains("Flame Seed"))
        for spell in tacticalHero.spells {
            assert((tp3.string ?? "").contains(spell.name),"Tactical spell sheet missing spell: "+spell.name)
        }
        assert((tp4.string ?? "").contains("COMBAT ACTIONS") && (tp4.string ?? "").contains("CONDITIONS") && (tp4.string ?? "").contains("EXHAUSTION") && (tp4.string ?? "").contains("AREA OF EFFECT") && (tp4.string ?? "").contains("TRAVEL PACE"))

        // Multi-page spell pagination + US Letter flat tactical export
        var manySpellHero = tacticalHero
        manySpellHero.spells = (0..<65).map { idx in
            Spell(name:"Arcane Test Spell \(String(format:"%02d",idx))",level:idx % 6,school:"Evocation",time:"1 action",range:"60 feet",duration:"Concentration, up to 1 minute",components:"V, S",text:"Deals 2d6 fire damage on a failed Dexterity saving throw.")
        }
        let manySpellOpts = CharacterPDFOptions(style:.tactical,fillable:false,letter:true,companionSheets:false,playerReference:true)
        let manySpellDoc = PDFDocument(data:try CharacterPDF.data(for:manySpellHero,options:manySpellOpts))!
        assert(manySpellDoc.pageCount >= 5,"65 spells must auto-paginate across multiple spell pages")
        let allManyText = manySpellDoc.string ?? ""
        for spell in manySpellHero.spells {
            assert(allManyText.contains(spell.name),"Paginated tactical spellbook omitted: "+spell.name)
        }
        print("PASS: Tactical (\(tacticalDoc.pageCount)p), Classic (3p) & Compact (2p) PDF; widget font sizes, companion, paginated spellbook, reference sheet, A4/Letter, and long-note pagination (\(stress.pageCount) pages)")
    }
}
