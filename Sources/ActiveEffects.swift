import Foundation

enum ActiveEffectKind: String, Codable, CaseIterable {
    case stance = "Stance"
    case spell = "Spell"
    case custom = "Custom"
}

struct ActiveEffect: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var kind: ActiveEffectKind = .spell
    var sourceID: UUID?
    var icon: String = "sparkles"
    var accent: String = "sky"
    var summary: String = ""
    var duration: String = ""
    var clearsOnShortRest: Bool?
    var clearsOnLongRest: Bool?
    var bonuses: [Bonus] = []
    var resistances: [String]?
}

extension CharacterFeature {
    private var normalizedStanceKey: String {
        name.lowercased()
            .replacingOccurrences(of: " [2024]", with: "")
            .replacingOccurrences(of: " [2014]", with: "")
    }
    var isBladesongFeature: Bool {
        normalizedStanceKey.contains("bladesong")
    }
    var isRageFeature: Bool {
        let words = normalizedStanceKey.split { !$0.isLetter }
        return words.contains("rage") && !normalizedStanceKey.contains("relentless rage") && !normalizedStanceKey.contains("persistent rage")
    }
    var isStanceFeature: Bool {
        isBladesongFeature || isRageFeature
    }
    var stanceDisplayName: String {
        if isBladesongFeature { return "Bladesong" }
        if isRageFeature { return "Rage" }
        return name
    }
    var stanceActionVerb: String {
        if isBladesongFeature { return "Enter Bladesong" }
        if isRageFeature { return "Enter Rage" }
        return "Activate"
    }
}

extension Hero {
    var currentActiveEffects: [ActiveEffect] { activeEffects ?? [] }

    var stanceFeatures: [CharacterFeature] {
        (featureEntries ?? []).filter(\.isStanceFeature)
    }

    func activeEffect(forSourceID id: UUID) -> ActiveEffect? {
        currentActiveEffects.first { $0.sourceID == id }
    }

    func activeEffect(named name: String) -> ActiveEffect? {
        currentActiveEffects.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    func isStanceActive(_ feature: CharacterFeature) -> Bool {
        currentActiveEffects.contains {
            $0.sourceID == feature.id || ($0.kind == .stance && $0.name.caseInsensitiveCompare(feature.stanceDisplayName) == .orderedSame)
        }
    }

    func activeEffects(affecting targets: [String]) -> [ActiveEffect] {
        currentActiveEffects.filter { effect in
            effect.bonuses.contains { $0.enabled && targets.contains($0.target) && ($0.amount != 0 || !$0.dice.isEmpty) }
        }
    }

    func activeEffectDelta(for targets: [String]) -> Int {
        activeEffects(affecting: targets)
            .flatMap(\.bonuses)
            .filter { $0.enabled && targets.contains($0.target) }
            .reduce(0) { $0 + $1.amount }
    }

    var activeArmorClassEffects: [ActiveEffect] { activeEffects(affecting: ["ac"]) }
    var activeSpeedEffects: [ActiveEffect] { activeEffects(affecting: ["speed"]) }
    func activeSaveEffects(_ index: Int) -> [ActiveEffect] { activeEffects(affecting: ["saves", "save.\(index)"]) }

    var isWearingArmor: Bool {
        items.contains { $0.equipped && $0.quantity > 0 && $0.armorBase != nil && (!($0.requiresAttunement ?? false) || ($0.attuned ?? false)) }
    }

    private var barbarianRageDamageBonus: Int {
        let barbLevel = progressionClasses.reduce(0) { sum, record in
            let base = ClassProfile.named(record.name)?.name ?? record.name
            return base.caseInsensitiveCompare("Barbarian") == .orderedSame ? sum + record.level : sum
        }
        let effectiveLevel = barbLevel > 0 ? barbLevel : level
        if effectiveLevel >= 16 { return 4 }
        if effectiveLevel >= 9 { return 3 }
        return 2
    }

    func builtStanceEffect(for feature: CharacterFeature) -> ActiveEffect? {
        if feature.isBladesongFeature {
            let intBonus = max(1, modifier(3))
            return ActiveEffect(
                name: "Bladesong",
                kind: .stance,
                sourceID: feature.id,
                icon: "wind",
                accent: "accent",
                summary: "+\(intBonus) AC · +10 ft · +\(intBonus) Conc",
                duration: "1 minute",
                clearsOnShortRest: true,
                clearsOnLongRest: true,
                bonuses: [
                    Bonus(name: "Bladesong", target: "ac", amount: intBonus),
                    Bonus(name: "Bladesong", target: "speed", amount: 10),
                    Bonus(name: "Bladesong (Concentration)", target: "save.2", amount: intBonus)
                ],
                resistances: nil
            )
        }
        if feature.isRageFeature {
            let dmg = barbarianRageDamageBonus
            return ActiveEffect(
                name: "Rage",
                kind: .stance,
                sourceID: feature.id,
                icon: "flame.fill",
                accent: "coral",
                summary: "+\(dmg) melee dmg · Resist B/P/S",
                duration: edition == "2024" ? "Up to 10 minutes" : "1 minute",
                clearsOnShortRest: true,
                clearsOnLongRest: true,
                bonuses: [
                    Bonus(name: "Rage", target: "weaponDamage", amount: dmg)
                ],
                resistances: ["Bludgeoning", "Piercing", "Slashing"]
            )
        }
        return nil
    }

    func builtSpellEffect(for spell: Spell) -> ActiveEffect? {
        let key = spell.name.lowercased()
            .replacingOccurrences(of: " [2024]", with: "")
            .replacingOccurrences(of: " [2014]", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        switch key {
        case "mage armor":
            guard !isWearingArmor else { return nil }
            let targetAC = 13 + modifier(1)
            let delta = max(0, targetAC - ac)
            let bonusAmount = delta > 0 ? delta : 3
            return ActiveEffect(
                name: "Mage Armor",
                kind: .spell,
                sourceID: spell.id,
                icon: "shield.lefthalf.filled",
                accent: "sky",
                summary: "+\(bonusAmount) AC (13 + DEX)",
                duration: "8 hours",
                clearsOnShortRest: false,
                clearsOnLongRest: true,
                bonuses: [Bonus(name: "Mage Armor", target: "ac", amount: bonusAmount)]
            )
        case "shield":
            return ActiveEffect(
                name: "Shield",
                kind: .spell,
                sourceID: spell.id,
                icon: "shield.fill",
                accent: "sky",
                summary: "+5 AC until next turn",
                duration: "1 round",
                clearsOnShortRest: true,
                clearsOnLongRest: true,
                bonuses: [Bonus(name: "Shield", target: "ac", amount: 5)]
            )
        case "shield of faith":
            return ActiveEffect(
                name: "Shield of Faith",
                kind: .spell,
                sourceID: spell.id,
                icon: "shield.checkered",
                accent: "gold",
                summary: "+2 AC (Concentration)",
                duration: "10 minutes",
                clearsOnShortRest: true,
                clearsOnLongRest: true,
                bonuses: [Bonus(name: "Shield of Faith", target: "ac", amount: 2)]
            )
        case "haste":
            return ActiveEffect(
                name: "Haste",
                kind: .spell,
                sourceID: spell.id,
                icon: "bolt.fill",
                accent: "gold",
                summary: "+2 AC · Speed ×2",
                duration: "1 minute",
                clearsOnShortRest: true,
                clearsOnLongRest: true,
                bonuses: [
                    Bonus(name: "Haste", target: "ac", amount: 2),
                    Bonus(name: "Haste", target: "speed", amount: speed)
                ]
            )
        case "mirror image":
            return ActiveEffect(
                name: "Mirror Image",
                kind: .spell,
                sourceID: spell.id,
                icon: "person.2.fill",
                accent: "accent",
                summary: "3 illusory duplicates",
                duration: "1 minute",
                clearsOnShortRest: true,
                clearsOnLongRest: true,
                bonuses: []
            )
        case "blur":
            return ActiveEffect(
                name: "Blur",
                kind: .spell,
                sourceID: spell.id,
                icon: "sparkles",
                accent: "sky",
                summary: "Attackers have Disadvantage",
                duration: "1 minute",
                clearsOnShortRest: true,
                clearsOnLongRest: true,
                bonuses: []
            )
        case "greater invisibility", "invisibility":
            return ActiveEffect(
                name: spell.name.replacingOccurrences(of: " [2024]", with: ""),
                kind: .spell,
                sourceID: spell.id,
                icon: "eye.slash.fill",
                accent: "accent",
                summary: "Invisible",
                duration: spell.duration,
                clearsOnShortRest: true,
                clearsOnLongRest: true,
                bonuses: []
            )
        default:
            return nil
        }
    }

    mutating func activateEffect(_ effect: ActiveEffect) {
        var list = activeEffects ?? []
        list.removeAll { existing in
            if let sid = effect.sourceID, existing.sourceID == sid { return true }
            return existing.name.caseInsensitiveCompare(effect.name) == .orderedSame
        }
        list.append(effect)
        activeEffects = list
    }

    mutating func endActiveEffect(id: UUID) {
        activeEffects?.removeAll { $0.id == id }
        if activeEffects?.isEmpty == true { activeEffects = nil }
    }

    mutating func endActiveEffect(forSourceID sourceID: UUID) {
        activeEffects?.removeAll { $0.sourceID == sourceID }
        if activeEffects?.isEmpty == true { activeEffects = nil }
    }

    mutating func endStance(_ feature: CharacterFeature) {
        activeEffects?.removeAll {
            $0.sourceID == feature.id || ($0.kind == .stance && $0.name.caseInsensitiveCompare(feature.stanceDisplayName) == .orderedSame)
        }
        if activeEffects?.isEmpty == true { activeEffects = nil }
    }

    mutating func clearActiveEffects(for rest: CounterReset) {
        guard rest != .manual else { return }
        switch rest {
        case .shortRest:
            activeEffects?.removeAll { $0.clearsOnShortRest == true }
        case .longRest, .fullRest:
            activeEffects?.removeAll { $0.clearsOnLongRest != false }
        case .manual:
            break
        }
        if activeEffects?.isEmpty == true { activeEffects = nil }
    }

    mutating func toggleStance(_ featureID: UUID) throws -> RollResult {
        guard let feature = featureEntries?.first(where: { $0.id == featureID }) else { throw PlayError.missingAction }
        if isStanceActive(feature) {
            endStance(feature)
            return RollResult(label: feature.stanceDisplayName, expression: "Ended \(feature.stanceDisplayName)", dice: [], total: 0, event: true)
        }
        return try performAction(SheetActionRef(kind: .featureUse, sourceID: featureID))
    }
}

func validateActiveEffects(_ hero: Hero) throws {
    let effects = hero.activeEffects ?? []
    guard Set(effects.map(\.id)).count == effects.count, effects.count <= 50 else { throw CocoaError(.fileReadCorruptFile) }
    for effect in effects {
        guard !effect.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              effect.bonuses.allSatisfy({ b in
                  (-100...100).contains(b.amount) &&
                  (baseBonusTargets.contains(where: { $0.0 == b.target }) || b.target.hasPrefix("attack.") || b.target.hasPrefix("damage.")) &&
                  (b.dice.isEmpty || (allowsBonusDice(b.target) && (try? Dice.roll(b.dice)) != nil))
              }) else { throw CocoaError(.fileReadCorruptFile) }
    }
}
