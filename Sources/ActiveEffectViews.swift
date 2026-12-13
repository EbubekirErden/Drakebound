import SwiftUI

func activeEffectColor(_ key: String) -> Color {
    switch key {
    case "accent": return accent
    case "coral": return coral
    case "gold": return gold
    case "leaf": return leaf
    default: return sky
    }
}

extension Store {
    func toggleStance(_ featureID: UUID, heroID: UUID) {
        guard let i = heroes.firstIndex(where: { $0.id == heroID }) else { return }
        do {
            let result = try heroes[i].toggleStance(featureID)
            record(result)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Mode flair overlay rendered on top of CharacterBanner when a stance (e.g., Bladesong, Rage) is active.
struct BannerStanceFlair: View {
    @Binding var hero: Hero

    private var activeStances: [ActiveEffect] {
        hero.currentActiveEffects.filter { $0.kind == .stance }
    }

    var body: some View {
        if let primary = activeStances.first {
            let tint = activeEffectColor(primary.accent)
            ZStack(alignment: .topLeading) {
                // Soft atmospheric glow that fades completely before the bottom sheet overlap
                RoundedRectangle(cornerRadius: 12)
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: tint.opacity(0.24), location: 0.0),
                                .init(color: tint.opacity(0.08), location: 0.45),
                                .init(color: Color.clear, location: 0.82)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .allowsHitTesting(false)

                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: tint.opacity(0.8), location: 0.0),
                                .init(color: tint.opacity(0.35), location: 0.55),
                                .init(color: Color.clear, location: 0.88)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.5
                    )
                    .allowsHitTesting(false)

                // Floating stance pill(s) at top-left of banner
                HStack(spacing: 6) {
                    ForEach(activeStances) { stance in
                        let stTint = activeEffectColor(stance.accent)
                        HStack(spacing: 6) {
                            Image(systemName: stance.icon)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                            Text(stance.name.uppercased())
                                .font(.system(size: 10, weight: .heavy, design: .rounded))
                                .tracking(0.8)
                                .foregroundStyle(.white)
                            if !stance.summary.isEmpty {
                                Text("· \(stance.summary)")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .lineLimit(1)
                            }
                            Button {
                                hero.endActiveEffect(id: stance.id)
                            } label: {
                                Text("End")
                                    .font(.system(size: 9, weight: .bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.white.opacity(0.22), in: Capsule())
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                            .help("End \(stance.name)")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(stTint.opacity(0.82), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.35), lineWidth: 0.8))
                        .shadow(color: stTint.opacity(0.45), radius: 8, y: 2)
                    }
                }
                .padding(.top, 12)
                .padding(.leading, 14)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }
}

struct ActiveEffectsBar: View {
    @Binding var hero: Hero
    @ObservedObject var store: Store

    private var inactiveStances: [CharacterFeature] {
        hero.stanceFeatures.filter { !hero.isStanceActive($0) }
    }

    var body: some View {
        if !hero.currentActiveEffects.isEmpty || !inactiveStances.isEmpty {
            ControlFlowLayout(spacing: 6) {
                ForEach(hero.currentActiveEffects) { effect in
                    let tint = activeEffectColor(effect.accent)
                    HStack(spacing: 6) {
                        Image(systemName: effect.icon)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(tint)
                        Text(effect.name)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(ink)
                        if !effect.summary.isEmpty {
                            Text(effect.summary)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(tint)
                        }
                        Button {
                            hero.endActiveEffect(id: effect.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(tint.opacity(0.8))
                        }
                        .buttonStyle(.plain)
                        .help("End \(effect.name)")
                        .accessibilityLabel("End \(effect.name)")
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(tint.opacity(0.14), in: Capsule())
                    .overlay(Capsule().stroke(tint.opacity(0.4), lineWidth: 1))
                }

                ForEach(inactiveStances) { feature in
                    let isRage = feature.isRageFeature
                    let tint = isRage ? coral : accent
                    let usesText = feature.counter.map { " · \($0.current)/\($0.maximum)" } ?? ""
                    let canUse = feature.counter.map { $0.current > 0 } ?? true
                    Button {
                        store.toggleStance(feature.id, heroID: hero.id)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isRage ? "flame" : "wind")
                                .font(.system(size: 10, weight: .semibold))
                            Text("\(feature.stanceActionVerb)\(usesText)")
                                .font(.system(size: 11, weight: .semibold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(canUse ? tint : .secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background((canUse ? tint : ink).opacity(0.08), in: Capsule())
                        .overlay(Capsule().stroke((canUse ? tint : ink).opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canUse || !hero.canAct)
                    .help("Activate \(feature.stanceDisplayName)")
                }
            }
        }
    }
}

/// Stat tile that keeps the base stat card underneath and stacks translucent active-effect layers on top.
/// Hovering reveals the original base value; clicking opens the stacked breakdown with one-click End controls.
struct BuffedStatTile: View {
    @Binding var hero: Hero
    let title: String
    let baseValue: String
    let value: String
    let icon: String?
    let targets: [String]
    let explanation: String
    let compact: Bool

    @State private var showBreakdown = false
    @State private var hovering = false

    private var effects: [ActiveEffect] { hero.activeEffects(affecting: targets) }
    private var delta: Int { hero.activeEffectDelta(for: targets) }
    private var topEffect: ActiveEffect? { effects.last }
    private var tint: Color { topEffect.map { activeEffectColor($0.accent) } ?? sky }

    var body: some View {
        Button {
            showBreakdown = true
        } label: {
            Group {
                if compact {
                    compactBody
                } else {
                    sheetBody
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(explanation)
        .popover(isPresented: $showBreakdown) {
            breakdownPopover
        }
    }

    private var compactBody: some View {
        VStack(spacing: 3) {
            HStack(spacing: 3) {
                if let topEffect {
                    Image(systemName: topEffect.icon)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(effects.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(tint))
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 21, weight: effects.isEmpty ? .medium : .bold, design: .rounded))
                    .foregroundStyle(effects.isEmpty ? ink : tint)
                    .monospacedDigit()
                if delta != 0 {
                    Text(hovering ? "(\(baseValue))" : signed(delta))
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(hovering ? .secondary : tint)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background((hovering ? ink : tint).opacity(0.14), in: Capsule())
                }
            }
        }
        .padding(.horizontal, effects.isEmpty ? 4 : 9)
        .padding(.vertical, effects.isEmpty ? 2 : 5)
        .frame(minWidth: 60)
        .background {
            if !effects.isEmpty {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(surface)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ink.opacity(0.14), lineWidth: 1))
                        .offset(x: 2, y: 2)
                    if effects.count > 1 {
                        let prevTint = activeEffectColor(effects[effects.count - 2].accent)
                        RoundedRectangle(cornerRadius: 8)
                            .fill(prevTint.opacity(0.12))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(prevTint.opacity(0.35), lineWidth: 1))
                            .offset(x: 1, y: 1)
                    }
                    RoundedRectangle(cornerRadius: 8)
                        .fill(tint.opacity(0.14))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(tint.opacity(0.55), lineWidth: 1.2))
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var sheetBody: some View {
        ZStack {
            // Base card always present underneath
            RoundedRectangle(cornerRadius: 7)
                .fill(surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(ink.opacity(effects.isEmpty ? 0.0 : 0.14), lineWidth: 1)
                )

            // Secondary stacked layer peek if 2+ effects stack (e.g. Mage Armor + Bladesong)
            if effects.count > 1 {
                let underTint = activeEffectColor(effects[effects.count - 2].accent)
                RoundedRectangle(cornerRadius: 7)
                    .fill(underTint.opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(underTint.opacity(0.38), lineWidth: 1))
                    .padding(.top, 2)
            }

            // Top active-effect layer card
            if !effects.isEmpty {
                RoundedRectangle(cornerRadius: 7)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.20), tint.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(tint.opacity(0.6), lineWidth: 1.3))
                    .padding(.top, effects.count > 1 ? 4 : 2)
            }

            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    if let icon {
                        Label(title, systemImage: topEffect?.icon ?? icon)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(effects.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(tint))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    if delta != 0 {
                        Text(hovering ? "base \(baseValue)" : signed(delta))
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(hovering ? ink : tint)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background((hovering ? paper : tint).opacity(hovering ? 0.85 : 0.18), in: Capsule())
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value)
                        .font(.system(size: 20, weight: effects.isEmpty ? .medium : .bold, design: .rounded))
                        .foregroundStyle(effects.isEmpty ? ink : tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if effects.count > 1 && !hovering {
                        Text("×\(effects.count)")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(tint.opacity(0.85))
                    }
                }
            }
            .padding(.top, effects.isEmpty ? 0 : (effects.count > 1 ? 3 : 1))
        }
        .frame(maxWidth: .infinity)
        .frame(height: 60)
    }

    private var breakdownPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if !effects.isEmpty {
                    Text("\(baseValue) → \(value)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(tint.opacity(0.14), in: Capsule())
                }
            }
            Text(explanation)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            if !effects.isEmpty {
                Divider()
                Text("Stacked active layers").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(effects) { effect in
                    let effectTint = activeEffectColor(effect.accent)
                    HStack(spacing: 8) {
                        Image(systemName: effect.icon).foregroundStyle(effectTint)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(effect.name).font(.system(size: 12, weight: .semibold))
                            if !effect.summary.isEmpty {
                                Text(effect.summary).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("End") {
                            hero.endActiveEffect(id: effect.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 290)
    }
}
