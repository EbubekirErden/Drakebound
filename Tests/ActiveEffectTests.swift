import Foundation

func expect(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
struct ActiveEffectTests {
    static func main() throws {
        // 1. Bladesinger Wizard: base AC 13, Mage Armor -> 16, Bladesong -> 21, Shield -> 26
        var darek = Hero()
        darek.name = "Darek Vane"
        darek.level = 8
        darek.scores = [8, 16, 14, 20, 10, 8]
        darek.saveProficiencies = [3, 4]
        darek.ac = 13
        darek.speed = 30
        darek.hitDie = 6
        darek.maxHP = 50
        darek.hp = 66
        darek.slots = [4, 3, 3, 2, 0, 0, 0, 0, 0]
        darek.usedSlots = [0, 0, 0, 0, 0, 0, 0, 0, 0]

        let mageArmor = Spell(name: "Mage Armor [2024]", level: 1, school: "Abjuration", time: "1 action", range: "Touch", duration: "8 hours", text: "Base AC becomes 13 + DEX.")
        let shield = Spell(name: "Shield [2024]", level: 1, school: "Abjuration", time: "1 reaction", range: "Self", duration: "1 round", text: "+5 AC.")
        let haste = Spell(name: "Haste [2024]", level: 3, school: "Transmutation", time: "1 action", range: "30 feet", duration: "Concentration, up to 1 minute", text: "+2 AC and doubled speed.", concentration: true)
        darek.spells = [mageArmor, shield, haste]

        let bladesong = CharacterFeature(
            name: "Level 3: Bladesong (Bladesinger)",
            text: "Enter Bladesong.",
            counter: ResourceCounter(name: "Bladesong", current: 5, maximum: 5, reset: .longRest),
            category: .classFeature
        )
        darek.featureEntries = [bladesong]

        expect(darek.armorClass == 13, "Base AC should be 13, got \(darek.armorClass)")
        expect(darek.movement == 30, "Base speed should be 30")
        expect(darek.saveBonus(2) == 2, "Base CON save should be +2")

        // Cast Mage Armor -> +3 AC (16), 1st-level slot spent
        _ = try darek.cast(mageArmor.id)
        expect(darek.usedSlots[0] == 1, "Mage Armor should spend a 1st-level slot")
        expect(darek.armorClass == 16, "Mage Armor should raise AC to 16, got \(darek.armorClass)")
        expect(darek.activeArmorClassEffects.count == 1, "Should have 1 AC effect")

        // Enter Bladesong -> +5 AC (21), +10 ft speed (40), +5 CON save (+7), counter 5 -> 4
        _ = try darek.toggleStance(bladesong.id)
        expect(darek.isStanceActive(bladesong), "Bladesong should be active")
        expect(darek.featureEntries?[0].counter?.current == 4, "Bladesong should spend 1 use")
        expect(darek.armorClass == 21, "Mage Armor + Bladesong should give AC 21, got \(darek.armorClass)")
        expect(darek.movement == 40, "Bladesong should raise speed to 40, got \(darek.movement)")
        expect(darek.saveBonus(2) == 7, "Bladesong should raise CON save to +7, got \(darek.saveBonus(2))")
        expect(darek.activeArmorClassEffects.count == 2, "Should have 2 stacked AC effects")

        // Cast Shield -> +5 AC (26)
        _ = try darek.cast(shield.id)
        expect(darek.armorClass == 26, "Mage Armor + Bladesong + Shield should give AC 26, got \(darek.armorClass)")
        expect(darek.activeArmorClassEffects.count == 3, "Should have 3 stacked AC effects")

        // End Bladesong via toggleStance -> no extra use spent, AC drops by 5 to 21
        _ = try darek.toggleStance(bladesong.id)
        expect(!darek.isStanceActive(bladesong), "Bladesong should end")
        expect(darek.featureEntries?[0].counter?.current == 4, "Ending Bladesong should not spend another use")
        expect(darek.armorClass == 21, "AC with Mage Armor + Shield should be 21, got \(darek.armorClass)")
        expect(darek.movement == 30, "Speed should return to 30")

        // Short rest clears Shield (1 round) but keeps Mage Armor (8 hours)
        darek.resetCounters(for: .shortRest)
        expect(darek.armorClass == 16, "Mage Armor should survive short rest (AC 16), got \(darek.armorClass)")

        // Cast Haste (Concentration) -> AC 18, speed 60; ending concentration clears Haste effect
        _ = try darek.cast(haste.id)
        expect(darek.armorClass == 18, "Mage Armor + Haste should give AC 18, got \(darek.armorClass)")
        expect(darek.movement == 60, "Haste should double speed to 60, got \(darek.movement)")
        darek.endConcentration()
        expect(darek.armorClass == 16, "Ending concentration should clear Haste AC bonus")
        expect(darek.movement == 30, "Ending concentration should clear Haste speed bonus")

        // Long rest clears Mage Armor too
        darek.longRest()
        expect(darek.armorClass == 13, "Long rest should clear Mage Armor back to base AC 13, got \(darek.armorClass)")
        expect(darek.currentActiveEffects.isEmpty, "Active effects should be empty after long rest")

        // 2. Barbarian Rage test
        var barb = Hero()
        barb.name = "Krag"
        barb.level = 9
        barb.characterClass = "Barbarian 9"
        barb.scores = [18, 14, 16, 8, 10, 8]
        barb.attacks = [Attack(name: "Greataxe", ability: 0, proficient: true, addDamageModifier: true, damage: "1d12", type: "Slashing")]
        let rage = CharacterFeature(
            name: "Level 1: Rage",
            text: "Enter Rage.",
            counter: ResourceCounter(name: "Rage", current: 4, maximum: 4, reset: .longRest),
            category: .classFeature
        )
        barb.featureEntries = [rage]

        expect(barb.damageBonus(barb.attacks[0]) == 4, "Base greataxe damage bonus should be +4")
        expect(!barb.resistances.contains("Slashing"), "Should not resist Slashing before Rage")

        _ = try barb.toggleStance(rage.id)
        expect(barb.isStanceActive(rage), "Rage should be active")
        expect(barb.damageBonus(barb.attacks[0]) == 7, "Level 9 Rage should add +3 weapon damage (+7 total), got \(barb.damageBonus(barb.attacks[0]))")
        expect(barb.resistances.contains("Bludgeoning") && barb.resistances.contains("Piercing") && barb.resistances.contains("Slashing"), "Rage should grant B/P/S resistances")

        // Round-trip encode/decode + archive validation
        let archive = Archive(heroes: [darek, barb], library: [])
        try validate(archive)
        let data = try JSONEncoder().encode(archive)
        let decoded = try JSONDecoder().decode(Archive.self, from: data)
        try validate(decoded)
        expect(decoded.heroes[1].isStanceActive(rage), "Active stance should persist across JSON encode/decode")

        _ = try barb.toggleStance(rage.id)
        expect(!barb.resistances.contains("Slashing"), "Ending Rage should remove B/P/S resistances")
        expect(barb.damageBonus(barb.attacks[0]) == 4, "Ending Rage should remove +3 damage bonus")

        print("ActiveEffectTests passed.")
    }
}
