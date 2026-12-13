import Foundation

@main struct ModelTests {
    static func main() throws {
        var h = Hero.sample
        assert(h.modifier(0) == -1 && h.modifier(3) == 4)
        assert(h.proficiency == 3 && h.spellDC == 15)
        assert(h.skillBonus("Arcana",3) == 7 && h.passivePerception == 14)
        h.skillRanks["Arcana"] = 2; assert(h.skillBonus("Arcana",3) == 10)
        h.level = 1; assert(h.proficiency == 2)
        h.level = 20; assert(h.proficiency == 6)
        h.hp = 20; h.tempHP = 5; h.damage(3); assert(h.hp == 20 && h.tempHP == 2)
        h.damage(7); assert(h.hp == 15 && h.tempHP == 0)
        h.damage(100); assert(h.hp == 0)
        h.level = 5; h.hitDiceUsed = 5; h.usedSlots = Array(repeating:2,count:9); h.longRest()
        assert(h.hp == h.maxHP && h.hitDiceUsed == 3 && h.usedSlots.allSatisfy { $0 == 0 })
        for _ in 0..<1000 {
            let r = try Dice.roll("2d6+3-1d4")
            assert((1...14).contains(r.total)); assert(r.dice.count == 3)
        }
        let constant = try Dice.roll("5"); assert(constant.total == 5)
        for invalid in ["", "d20", "0d20", "101d6", "1d1", "2d6hello", "1d6++3", "1d6/2", "99999999999999999999999999"] {
            do { _ = try Dice.roll(invalid); fatalError("Accepted invalid roll: \(invalid)") } catch { }
        }
        let a = Archive(heroes:[h],library:starterSpells)
        let roundtrip = try JSONDecoder().decode(Archive.self,from:JSONEncoder().encode(a)); try validate(roundtrip)
        assert(roundtrip.heroes[0].name == h.name && roundtrip.heroes[0].spells.count == 6)
        var corrupt = a; corrupt.heroes[0].scores = [1]
        do { try validate(corrupt); fatalError("Accepted corrupt scores") } catch { }
        corrupt = a; corrupt.heroes[0].skillRanks["Arcana"] = 7
        do { try validate(corrupt); fatalError("Accepted invalid proficiency") } catch { }
        corrupt = a; corrupt.heroes[0].castingAbility = 6
        do { try validate(corrupt); fatalError("Accepted invalid casting ability") } catch { }
        let xml = "<compendium><spell><name>Example spell</name><level>2</level><school>A</school><text>First paragraph.</text><text>Second paragraph.</text></spell><spell><name>Invalid</name><level>99</level></spell></compendium>"
        let reader = SpellXML(); let parser = XMLParser(data:Data(xml.utf8)); parser.delegate = reader
        assert(parser.parse()); assert(reader.spells.count == 1)
        assert(reader.spells[0].school == "Abjuration" && reader.spells[0].text.contains("First paragraph.\nSecond paragraph."))
        var equipped = Hero.sample
        equipped.items = [Item(name:"Leather",quantity:1,equipped:true,armorBase:11,armorAddsDexterity:true),Item(name:"Shield",equipped:true,bonuses:[Bonus(name:"Shield",target:"ac",amount:2)])]
        assert(equipped.armorClass == 15)
        equipped.items[1].equipped = false; assert(equipped.armorClass == 13)
        equipped.items[1].equipped = true; equipped.items[1].requiresAttunement = true
        assert(equipped.armorClass == 13)
        equipped.items[1].attuned = true; assert(equipped.armorClass == 15)
        equipped.items[1].quantity = 0; assert(equipped.armorClass == 13)
        equipped.items[1].quantity = 1
        equipped.bonuses = [Bonus(name:"Dexterity feat",target:"score.1",amount:2),Bonus(name:"Tough",target:"maxHP",amount:10),Bonus(name:"Alert",target:"initiative",amount:5),Bonus(name:"Bless",target:"saves",amount:0,dice:"1d4"),Bonus(name:"Arcana",target:"skill.Arcana",amount:2)]
        assert(equipped.effectiveScore(1) == 16 && equipped.armorClass == 16)
        assert(equipped.initiative == 8 && equipped.maximumHP == 42)
        assert(equipped.skillBonus("Arcana",3) == 9)
        assert(equipped.expression("1d20",bonus:equipped.saveBonus(3),targets:["saves","save.3"]) == "1d20+7+1d4")
        equipped.items[0].armorBase = 14; equipped.items[0].armorDexterityCap = 2
        assert(equipped.armorClass == 18)
        equipped.items[0].equipped = false; equipped.items[1].equipped = false
        assert(equipped.armorClass == equipped.ac)
        let weapon = equipped.attacks[0]; let spell = equipped.attacks[1]
        equipped.bonuses?.append(Bonus(name:"Wand",target:"spellAttack",amount:2))
        equipped.bonuses?.append(Bonus(name:"Weapon",target:"attack.\(weapon.id.uuidString)",amount:1))
        assert(equipped.attackBonus(weapon) == 3 && equipped.attackBonus(spell) == 9)
        equipped.bonuses?.append(Bonus(name:"Weapon damage",target:"damage.\(weapon.id.uuidString)",amount:2))
        assert(equipped.damageBonus(weapon) == 1 && equipped.damageBonus(spell) == 0)
        equipped.bonuses?[0].enabled = false; assert(equipped.effectiveScore(1) == 14)
        equipped.counters = [ResourceCounter(name:"Ki",current:0,maximum:5,reset:.shortRest),ResourceCounter(name:"Luck",current:1,maximum:3,reset:.longRest),ResourceCounter(name:"Arrows",current:12,maximum:20,reset:.manual)]
        equipped.resetCounters(for:.shortRest)
        assert(equipped.counters!.map(\.current) == [5,1,12])
        equipped.counters?[0].current = 0; equipped.longRest()
        assert(equipped.counters!.map(\.current) == [5,3,12] && equipped.hp == 42)
        let modern = Archive(heroes:[equipped],library:starterSpells)
        try validate(modern)
        let modernCopy = try JSONDecoder().decode(Archive.self,from:JSONEncoder().encode(modern))
        assert(modernCopy.heroes[0].counters!.count == 3 && modernCopy.heroes[0].maximumHP == 42)
        var legacyJSON = try JSONSerialization.jsonObject(with:JSONEncoder().encode(Hero.sample)) as! [String:Any]
        legacyJSON.removeValue(forKey:"bonuses"); legacyJSON.removeValue(forKey:"counters")
        var legacyItems = legacyJSON["items"] as! [[String:Any]]
        for i in legacyItems.indices { for key in ["bonuses","armorBase","armorAddsDexterity","armorDexterityCap","requiresAttunement","attuned"] { legacyItems[i].removeValue(forKey:key) } }
        legacyJSON["items"] = legacyItems
        let migrated = try JSONDecoder().decode(Hero.self,from:JSONSerialization.data(withJSONObject:legacyJSON))
        assert(migrated.bonuses == nil && migrated.counters == nil && migrated.armorClass == 12)
        // Never read the live save. Optionally verify a copy: DRAKEBOUND_ARCHIVE_FIXTURE=/path/to/copy.json
        if let fixture = ProcessInfo.processInfo.environment["DRAKEBOUND_ARCHIVE_FIXTURE"], !fixture.contains("Application Support/Fellowship5e") { let saved = try JSONDecoder().decode(Archive.self,from:Data(contentsOf:URL(fileURLWithPath:fixture))); try validate(saved); print("PASS: archive fixture remains readable") }
        var story = Hero.sample
        let originalNotes = story.notes
        story.migrateContent()
        assert(story.journalEntries?.count == 1 && story.journalEntries?[0].description == originalNotes)
        let noteID = story.journalEntries![0].id
        story.migrateContent(); assert(story.journalEntries![0].id == noteID)
        story.journalEntries?.append(JournalEntry(title:"The next chapter",description:"Session two",image:Data([1,2,3])))
        story.portrait = Data([4,5,6])
        var companion = Creature(name:"Test companion",hp:12,maximumHP:12,ac:13,scores:[8,14,10,10,12,10],attacks:[CreatureAttack(name:"Bite",bonus:4,damage:"1d6+2")],image:Data([7,8,9]))
        assert(companion.modifier(0) == -1 && companion.modifier(1) == 2)
        companion.damage(99); assert(companion.hp == 0)
        companion.heal(99); assert(companion.hp == 12)
        companion.damage(-10); companion.heal(-10); assert(companion.hp == 12)
        story.creatures = [companion]
        let content = Archive(heroes:[story],library:starterSpells)
        try validate(content)
        let contentCopy = try JSONDecoder().decode(Archive.self,from:JSONEncoder().encode(content))
        assert(contentCopy.heroes[0].journalEntries?.count == 2 && contentCopy.heroes[0].portrait == story.portrait)
        assert(contentCopy.heroes[0].creatures?[0].image == companion.image && contentCopy.heroes[0].journalEntries?[1].image == Data([1,2,3]))
        var brokenContent = content; brokenContent.heroes[0].creatures?[0].scores = []
        do { try validate(brokenContent); fatalError("Accepted invalid creature") } catch { }
        brokenContent = content; brokenContent.heroes[0].creatures?[0].attacks[0].damage = "bad dice"
        do { try validate(brokenContent); fatalError("Accepted invalid creature attack") } catch { }
        brokenContent = content; brokenContent.heroes[0].journalEntries?.append(story.journalEntries![0])
        do { try validate(brokenContent); fatalError("Accepted duplicate notes") } catch { }

        // Pact Magic + Short Rest + Casting
        var warlock = Hero.sample
        warlock.pactSlots = 2
        warlock.pactSlotLevel = 3
        let fireSpell = Spell(name:"Hunger of Hadar",level:3,school:"Conjuration",prepared:true)
        warlock.spells = [fireSpell]
        _ = try warlock.cast(fireSpell.id,mode:.pactSlot)
        assert(warlock.pactSlotsRemaining == 1)
        let previewShort = RestPreview(hero:warlock,event:.shortRest)
        assert(previewShort.rows.contains { $0.title.contains("Pact Magic") && $0.value.contains("1 → 2") })
        warlock.resetCounters(for:.shortRest)
        assert(warlock.pactSlotsRemaining == 2)

        // Wild Shape Feature Gating, Role, Transform, Overflow Damage, and Long Rest Revert
        var nonDruid = Hero.sample
        nonDruid.characterClass = "Fighter"
        nonDruid.level = 5
        nonDruid.features = "Second Wind"
        nonDruid.featureEntries = []
        nonDruid.spells = []
        assert(!nonDruid.canWildShape)
        var druid1 = nonDruid
        druid1.characterClass = "Druid"
        druid1.level = 1
        druid1.classLevels = [CharacterClassLevel(name:"Druid",level:1,hitDie:8,casting:.full)]
        assert(!druid1.canWildShape)
        var druid2 = druid1
        druid2.level = 2
        druid2.classLevels = [CharacterClassLevel(name:"Druid [2024]",level:2,hitDie:8,casting:.full)]
        assert(druid2.canWildShape)
        var polyMage = nonDruid
        polyMage.spells = [Spell(name:"Polymorph",level:4,school:"Transmutation")]
        assert(polyMage.canWildShape)
        var bearForm = Creature(name:"Black Bear",kind:"Wild Shape",type:"Medium beast",hp:19,maximumHP:19,ac:11,speed:30)
        assert(bearForm.isWildShapeForm)

        var druid = Hero.sample
        druid.scores = [8,12,14,10,18,10]
        druid.hp = 35
        druid.maxHP = 35
        druid.tempHP = 0
        let direWolf = Creature(name:"Dire Wolf",kind:"Companion",type:"Large beast",hp:37,maximumHP:37,ac:14,speed:50,scores:[17,15,15,3,12,7],attacks:[CreatureAttack(name:"Bite",bonus:5,damage:"2d6+3")])
        druid.transformInto(direWolf)
        assert(druid.armorClass == 14 && druid.movement == 50 && druid.effectiveScore(0) == 17 && druid.effectiveScore(3) == 10)
        druid.damage(20)
        assert(druid.wildShape?.hp == 17 && druid.hp == 35)
        druid.damage(20)
        assert(druid.wildShape == nil && druid.hp == 32)
        druid.transformInto(direWolf)
        druid.longRest()
        assert(druid.wildShape == nil)

        // 2024 Wild Shape (keeps PC HP, grants Temp HP = Druid level, spends Wild Shape counter)
        var druid2024 = Hero.sample
        druid2024.rulesEdition = "2024"
        druid2024.level = 3
        druid2024.classLevels = [CharacterClassLevel(name:"Druid [2024]",level:3,hitDie:8,casting:.full)]
        druid2024.hp = 22
        druid2024.maxHP = 22
        druid2024.tempHP = 0
        druid2024.counters = [ResourceCounter(name:"Wild Shape",current:2,maximum:2,reset:.shortRest)]
        druid2024.transformInto(direWolf,spendUse:true)
        assert(druid2024.wildShape?.keepsCharacterHP == true && druid2024.tempHP == 3 && druid2024.wildShapeCounter?.current == 1)
        druid2024.damage(10)
        assert(druid2024.tempHP == 0 && druid2024.hp == 15 && druid2024.wildShape != nil)
        druid2024.damage(20)
        assert(druid2024.hp == 0 && druid2024.wildShape == nil)

        // Damage Defenses & Multipliers
        assert(Hero.adjustedDamage(37,multiplier:.resistant) == 18)
        assert(Hero.adjustedDamage(37,multiplier:.vulnerable) == 74)
        assert(Hero.adjustedDamage(37,multiplier:.immune) == 0)
        var defended = Hero.sample
        defended.damageResistances = ["Fire","Cold"]
        defended.damageImmunities = ["Poison"]
        defended.damageVulnerabilities = ["Radiant"]
        let defendedRoundTrip = try JSONDecoder().decode(Archive.self,from:JSONEncoder().encode(Archive(heroes:[defended],library:[])))
        assert(defendedRoundTrip.heroes[0].resistances == ["Fire","Cold"] && defendedRoundTrip.heroes[0].immunities == ["Poison"] && defendedRoundTrip.heroes[0].vulnerabilities == ["Radiant"])

        // Carrying Capacity, Variant Encumbrance, Coin Weight, and Ignored Containers
        var packer = Hero.sample
        packer.scores = [10,10,10,10,10,10]
        packer.speed = 30
        packer.gold = 250
        packer.includeCoinWeight = true
        let bag = EquipmentContainer(name:"Bag of Holding",ignoresContentsWeight:true)
        packer.equipmentContainers = [bag]
        packer.items = [
            Item(name:"Scale Mail",quantity:1,weight:45),
            Item(name:"Anvil",quantity:1,weight:200,containerID:bag.id)
        ]
        assert(packer.carryCapacity == 150)
        assert(abs(packer.coinWeight - 5.0) < 0.001)
        assert(abs(packer.carriedWeight - 50.0) < 0.001 && packer.encumbranceState == .normal)
        packer.useVariantEncumbrance = true
        packer.items.append(Item(name:"Crowbar",quantity:1,weight:5))
        assert(packer.encumbranceState == .encumbered && packer.movement == 20)
        packer.items.append(Item(name:"Heavy Chest",quantity:1,weight:50))
        assert(packer.encumbranceState == .heavilyEncumbered && packer.movement == 10)
        assert(packer.rollMode(for:.attack) == .disadvantage && packer.rollMode(for:.save,ability:0) == .disadvantage && packer.rollMode(for:.save,ability:3) == .normal)
        packer.doubleCarryCapacity = true
        assert(packer.carryCapacity == 300 && packer.encumbranceState == .encumbered)

        // Faction Symbol Persistence
        var heraldHero = Hero.sample
        heraldHero.factionSymbol = Data([0x89,0x50,0x4E,0x47])
        let heraldArchive = try JSONDecoder().decode(Archive.self,from:JSONEncoder().encode(Archive(heroes:[heraldHero],library:[])))
        assert(heraldArchive.heroes[0].factionSymbol == heraldHero.factionSymbol)

        print("PASS: rules, modifiers, dice, XML, counters, legacy migration, journal migration, creature stats/validation, image-inclusive backup round-trip, pact magic, wild shape, and faction symbol")
    }
}
