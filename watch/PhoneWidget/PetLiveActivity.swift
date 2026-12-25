import ActivityKit
import SwiftUI
import WidgetKit

/// The iPhone's widget extension: the Lock Screen and Dynamic Island Live
/// Activity of the Pokémon on screen (the app starts it: PetActivityController).
/// A paired Apple Watch shows it in its Smart Stack (the small family).
@main
struct TamaPokePhoneWidgets: WidgetBundle {
    var body: some Widget { PetLiveActivity() }
}

struct PetLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PetActivityAttributes.self) { ctx in
            LockScreen(s: ctx.state)
                .activityBackgroundTint(Palette.panel)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Sprite(s: s, size: 60).padding(.leading, 2)
                }
                DynamicIslandExpandedRegion(.center) {
                    Title(s: s)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !s.isEgg { Text("Lv\(s.level)").font(.system(size: 14, weight: .heavy)).foregroundStyle(Palette.gold) }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        if !s.isEgg { Needs(s: s) }
                        Next(s: s)
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                Sprite(s: s, size: 34).padding(.leading, -4)   // as big as the island's height allows
            } compactTrailing: {
                Compact(s: s)
            } minimal: {
                Sprite(s: s, size: 30)
            }
            .keylineTint(Palette.cursor)
        }
        .supplementalActivityFamilies([.small, .medium])
    }
}

enum Palette {
    static let panel = Color(red: 0x23 / 255, green: 0x26 / 255, blue: 0x3A / 255)
    static let cursor = Color(red: 0xF0 / 255, green: 0x88 / 255, blue: 0x30 / 255)
    static let gold = Color(red: 0xF8 / 255, green: 0xD0 / 255, blue: 0x38 / 255)
    static let faint = Color.white.opacity(0.6)
    static func bar(_ v: Int) -> Color {
        v <= 30 ? Color(red: 0.94, green: 0.33, blue: 0.29) : v <= 60 ? Color(red: 0.97, green: 0.78, blue: 0.22)
            : Color(red: 0.35, green: 0.78, blue: 0.40)
    }
}

/// The Lock Screen banner (and the watch's Smart Stack, smaller).
private struct LockScreen: View {
    let s: PetActivityAttributes.ContentState
    @Environment(\.activityFamily) private var family

    var body: some View {
        if family == .small {
            // Apple Watch Smart Stack
            HStack(spacing: 6) {
                Sprite(s: s, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.name).font(.system(size: 13, weight: .heavy)).lineLimit(1)
                    if s.isEgg {
                        Next(s: s, small: true)
                    } else {
                        let low = s.lowest
                        Text("\(low.0) \(low.1)").font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.bar(low.1))
                        Next(s: s, small: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(6)
        } else {
            HStack(spacing: 12) {
                Sprite(s: s, size: 60)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Title(s: s)
                        Spacer()
                        if !s.isEgg { Text("Lv\(s.level)").font(.system(size: 14, weight: .heavy)).foregroundStyle(Palette.gold) }
                    }
                    if !s.isEgg { Needs(s: s) }
                    Next(s: s)
                }
            }
            .foregroundStyle(.white)
            .padding(14)
        }
    }
}

private struct Title: View {
    let s: PetActivityAttributes.ContentState
    var body: some View {
        HStack(spacing: 4) {
            Text(s.isEgg ? "Egg" : s.name).font(.system(size: 16, weight: .heavy)).lineLimit(1)
            if s.shiny && !s.isEgg { Image(systemName: "sparkles").font(.system(size: 11)).foregroundStyle(.yellow) }
            if s.sleeping { Image(systemName: "moon.zzz.fill").font(.system(size: 12)).foregroundStyle(Palette.faint) }
        }
        .foregroundStyle(.white)
    }
}

private struct Sprite: View {
    let s: PetActivityAttributes.ContentState
    let size: CGFloat
    var body: some View {
        Group {
            if let d = s.sprite, let ui = UIImage(data: d) {
                Image(uiImage: ui).resizable().interpolation(.none).scaledToFit()
            } else {
                Image(systemName: s.isEgg ? "oval.portrait.fill" : "pawprint.fill")
                    .resizable().scaledToFit().padding(size / 6)
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .frame(width: size, height: size)
    }
}

/// The four needs, as the app last saw them.
private struct Needs: View {
    let s: PetActivityAttributes.ContentState
    var body: some View {
        Grid(horizontalSpacing: 10, verticalSpacing: 4) {
            GridRow { bar("FOOD", s.food); bar("JOY", s.joy) }
            GridRow { bar("ENRG", s.energy); bar("CLEAN", s.clean) }
        }
    }

    private func bar(_ label: String, _ v: Int) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.system(size: 10, weight: .heavy)).foregroundStyle(Palette.faint).frame(width: 38, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.15))
                    Capsule().fill(Palette.bar(v)).frame(width: g.size.width * CGFloat(max(0, min(100, v))) / 100)
                }
            }
            .frame(height: 6)
        }
    }
}

/// What it will need next, counting down.
private struct Next: View {
    let s: PetActivityAttributes.ContentState
    var small = false
    var body: some View {
        if let n = s.next {
            HStack(spacing: 4) {
                if let at = s.nextAt, at > s.updated {
                    Text(n + " in").foregroundStyle(Palette.faint)
                    Text(timerInterval: s.updated...at, countsDown: true).monospacedDigit()
                } else {
                    Text(n).foregroundStyle(Palette.cursor)
                }
            }
            .font(.system(size: small ? 11 : 13, weight: .bold))
            .lineLimit(1)
        }
    }
}

/// The Dynamic Island's right side: the countdown, or the lowest need.
private struct Compact: View {
    let s: PetActivityAttributes.ContentState
    var body: some View {
        if let at = s.nextAt, at > s.updated {
            Text(timerInterval: s.updated...at, countsDown: true)
                .monospacedDigit()
                .font(.system(size: 13, weight: .bold))
                .frame(maxWidth: 52)
                .foregroundStyle(s.isEgg ? .white : Palette.bar(s.lowest.1))
        } else {
            let low = s.lowest
            Text("\(low.1)").font(.system(size: 13, weight: .heavy)).foregroundStyle(Palette.bar(low.1))
        }
    }
}
