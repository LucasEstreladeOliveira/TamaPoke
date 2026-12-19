import SwiftUI

/// The look of both apps, after the menus of Pokémon Black and White (drawn
/// here, nothing taken from the games): a dark room with fine diagonal stripes,
/// two-tone panels with a dark rim and a light inner line, dark text with a
/// light drop shadow, an orange-red frame for what's picked, HP-style bars.
enum BW {
    // the room
    static let night = Color(hex: 0x1C2029)
    static let stripe = Color(hex: 0x262B37)
    // panels: light (text boxes, menus) and dark (headers, name plates)
    static let paper = Color(hex: 0xF8F8F8), paper2 = Color(hex: 0xE4E5EA)
    static let slate = Color(hex: 0x434857), slate2 = Color(hex: 0x353946)
    static let rim = Color(hex: 0x202229)
    // text
    static let ink = Color(hex: 0x3E3E48), inkShadow = Color(hex: 0xC9CAD2)
    static let chalk = Color.white, chalkShadow = Color(hex: 0x15171C)
    static let faint = Color(hex: 0x8A8C98)
    // accents
    static let cursor = Color(hex: 0xF0702E)
    static let blue = Color(hex: 0x3F8FD8)
    static let red = Color(hex: 0xE0483A)
    static let gold = Color(hex: 0xF0B828)
    static let pink = Color(hex: 0xF0507A)
    static let green = Color(hex: 0x48C060)

    /// HP-style colours for a fraction: (fill, its lighter top stripe).
    static func hp(_ f: Double) -> (Color, Color) {
        f > 0.5 ? (Color(hex: 0x40C058), Color(hex: 0x88F0A0))
            : f > 0.2 ? (Color(hex: 0xE8B020), Color(hex: 0xF8E070))
            : (Color(hex: 0xE04830), Color(hex: 0xF89078))
    }

    #if os(watchOS)
    static let compact = true
    #else
    static let compact = false
    #endif
}

// MARK: - the room

/// The dark room with fine diagonal stripes, behind menus.
struct BWBackground: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(BW.night))
            var p = Path()
            let gap: CGFloat = 7
            var x = -size.height
            while x < size.width {
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += gap
            }
            ctx.stroke(p, with: .color(BW.stripe), lineWidth: 2)
        }
        .ignoresSafeArea()
    }
}

// MARK: - panels

enum BWTone { case light, dark }

/// A window: two-tone, a dark rim, a light line inside it. `selected` puts the
/// orange-red frame around it.
struct BWPanel: ViewModifier {
    var tone: BWTone = .light
    var selected = false
    var radius: CGFloat = BW.compact ? 9 : 12
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let (top, bottom): (Color, Color) = tone == .light ? (BW.paper, BW.paper2) : (BW.slate, BW.slate2)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return content
            .background {
                ZStack {
                    shape.fill(LinearGradient(stops: [.init(color: top, location: 0), .init(color: top, location: 0.5),
                                                      .init(color: bottom, location: 0.5), .init(color: bottom, location: 1)],
                                              startPoint: .top, endPoint: .bottom))
                    if let tint { shape.fill(tint.opacity(tone == .light ? 0.14 : 0.3)) }
                    shape.inset(by: 2.5).strokeBorder(.white.opacity(tone == .light ? 0.9 : 0.16), lineWidth: 1)
                    shape.strokeBorder(BW.rim, lineWidth: 2)
                }
            }
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                        .strokeBorder(BW.cursor, lineWidth: 3)
                        .padding(-3)
                }
            }
    }
}

extension View {
    func bwPanel(_ tone: BWTone = .light, selected: Bool = false, radius: CGFloat? = nil, tint: Color? = nil) -> some View {
        modifier(BWPanel(tone: tone, selected: selected, radius: radius ?? (BW.compact ? 9 : 12), tint: tint))
    }

    /// Text the way the games write it: dark with a light shadow on a light
    /// panel, white with a dark shadow on a dark one.
    func bwText(_ on: BWTone = .light) -> some View {
        foregroundStyle(on == .light ? BW.ink : BW.chalk)
            .shadow(color: on == .light ? BW.inkShadow : BW.chalkShadow, radius: 0, x: 1, y: 1)
    }
}

/// The games' rounded, heavy lettering.
extension Font {
    static func bw(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

// MARK: - pieces

/// A section's title: a dark band with a coloured tab and stripes at its end.
struct BWBand: View {
    let title: String
    var icon: String? = nil
    var tint: Color = BW.cursor

    var body: some View {
        HStack(spacing: 6) {
            Parallelogram().fill(tint).frame(width: BW.compact ? 8 : 10)
            if let icon { Image(systemName: icon).font(.bw(BW.compact ? 11 : 13)) }
            Text(title).font(.bw(BW.compact ? 12 : 15)).lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 2)
            Stripes().frame(width: BW.compact ? 16 : 44)
        }
        .bwText(.dark)
        .frame(height: BW.compact ? 20 : 26)
        .padding(.trailing, 2)
        .background(
            LinearGradient(colors: [BW.slate, BW.slate2], startPoint: .top, endPoint: .bottom),
            in: UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2, bottomTrailingRadius: 10, topTrailingRadius: 10)
        )
        .overlay(UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2, bottomTrailingRadius: 10, topTrailingRadius: 10)
            .strokeBorder(BW.rim, lineWidth: 1.5))
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2, bottomTrailingRadius: 10, topTrailingRadius: 10))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private struct Parallelogram: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - r.width * 0.5, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
            return p
        }
    }

    private struct Stripes: View {
        var body: some View {
            Canvas { ctx, size in
                var p = Path()
                var x: CGFloat = 0
                while x < size.width + size.height {
                    p.move(to: CGPoint(x: x, y: 0))
                    p.addLine(to: CGPoint(x: x - size.height, y: size.height))
                    x += 5
                }
                ctx.stroke(p, with: .color(.white.opacity(0.13)), lineWidth: 2)
            }
        }
    }
}

/// A small label in a coloured pill (like the HP tag).
struct BWTag: View {
    let text: String
    var color: Color = BW.gold
    var body: some View {
        Text(text)
            .font(.bw(BW.compact ? 8 : 10, .heavy))
            .foregroundStyle(BW.rim)
            .padding(.horizontal, BW.compact ? 3 : 5)
            .padding(.vertical, 1)
            .background(color, in: RoundedRectangle(cornerRadius: 3))
    }
}

/// An HP-style bar: a tag, then a dark frame holding a two-tone fill (green,
/// yellow, red as it empties, or one colour).
struct BWBar: View {
    var label: String? = nil
    let value: Double            // 0...1
    var color: Color? = nil
    var height: CGFloat = BW.compact ? 5 : 8

    var body: some View {
        let f = max(0, min(1, value))
        let (fill, shine) = color.map { ($0, $0.opacity(0.55)) } ?? BW.hp(f)
        HStack(spacing: 0) {
            if let label { BWTag(text: label).padding(.trailing, -1).zIndex(1) }
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0x50525C))
                GeometryReader { g in
                    VStack(spacing: 0) {
                        Rectangle().fill(color == nil ? shine : .white.opacity(0.45)).frame(height: height * 0.35)
                        Rectangle().fill(fill)
                    }
                    .background { Rectangle().fill(fill) }   // a Color would spill into the safe area
                    .frame(width: g.size.width * f)
                }
            }
            .frame(height: height)
            .padding(1.5)
            .background(BW.rim, in: RoundedRectangle(cornerRadius: 3))
        }
        .animation(.easeOut(duration: 0.3), value: f)
    }
}

/// A menu button: a light window with a coloured disc for its icon; the
/// orange-red frame while pressed.
struct BWButtonStyle: ButtonStyle {
    var tone: BWTone = .light
    var radius: CGFloat? = nil
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .bwText(tone)
            .bwPanel(tone, selected: configuration.isPressed, radius: radius)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.45)
    }
}

/// An icon in a coloured disc with a dark rim (menu buttons).
struct BWIcon: View {
    let systemName: String
    let tint: Color
    var size: CGFloat = BW.compact ? 26 : 36

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [tint.opacity(0.85), tint], startPoint: .top, endPoint: .bottom))
            Circle().strokeBorder(BW.rim, lineWidth: 1.5)
            Circle().inset(by: 2.5).strokeBorder(.white.opacity(0.35), lineWidth: 1)
            Image(systemName: systemName)
                .font(.system(size: size * 0.44, weight: .bold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 0, x: 1, y: 1)
        }
        .frame(width: size, height: size)
    }
}

/// A text box: the white window the games talk in, with the ▼ that blinks
/// when there's more (`more`).
struct BWMessage: View {
    let text: String
    var more = false
    var size: CGFloat = BW.compact ? 13 : 16

    var body: some View {
        Text(text)
            .font(.bw(size, .semibold))
            .multilineTextAlignment(.leading)
            .bwText()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, BW.compact ? 9 : 14)
            .padding(.vertical, BW.compact ? 6 : 10)
            .overlay(alignment: .bottomTrailing) {
                if more {
                    TimelineView(.periodic(from: .now, by: 0.5)) { tl in
                        Image(systemName: "arrowtriangle.down.fill")
                            .font(.system(size: BW.compact ? 7 : 9))
                            .foregroundStyle(BW.cursor)
                            .opacity(Int(tl.date.timeIntervalSinceReferenceDate * 2) % 2 == 0 ? 1 : 0.2)
                            .padding(6)
                    }
                }
            }
            .bwPanel(.light, radius: BW.compact ? 10 : 14)
    }
}

// MARK: - titles

extension View {
    /// A page's title: on the iPhone a dark bar with it in the games' lettering.
    func bwTitle(_ title: String) -> some View {
        #if os(iOS)
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(BW.slate2, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title).font(.bw(18)).bwText(.dark)
                }
            }
        #else
        navigationTitle(title)
        #endif
    }
}

/// A short command (Done, Again): a coloured stripe and its name, for BWButtonStyle.
struct MiniCommand: View {
    let title: String
    var tint: Color = BW.blue
    var body: some View {
        HStack(spacing: BW.compact ? 4 : 6) {
            RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: BW.compact ? 4 : 5, height: BW.compact ? 16 : 22)
            // one line on the narrowest watch too: shrinks a little rather than wrapping
            Text(title).font(.bw(BW.compact ? 14 : 17))
                .lineLimit(1).minimumScaleFactor(0.7).allowsTightening(true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, BW.compact ? 6 : 9)
        .padding(.horizontal, BW.compact ? 5 : 8)
        .frame(maxWidth: .infinity)
    }
}

/// The look of an old CRT over the whole screen, as on the Pokémon Center PC
/// (esp32/core/src/screen.rs): every other row of pixels a little darker, and
/// the edges a little darker than the middle. It's drawn once per size and
/// passes every touch through.
struct CRTScreen: View {
    /// How dark the gaps between the lines are (the PC's 0.72 leaves 0.28).
    var lines = 0.28
    var corners = 0.18

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                // a line every point, half a point thick: one pixel of line and
                // one of gap on the watch (2x), a pixel and a half of three on
                // the iPhone (3x), whose finer pixels would hide 1-pixel lines
                var path = Path()
                var y = 0.5
                while y < size.height {
                    path.addRect(CGRect(x: 0, y: y, width: size.width, height: 0.5))
                    y += 1
                }
                ctx.fill(path, with: .color(.black.opacity(lines)))
            }
            GeometryReader { g in
                // the corners darkest, whatever the screen's size
                RadialGradient(colors: [.clear, .clear, .black.opacity(corners)], center: .center, startRadius: 0,
                               endRadius: hypot(g.size.width, g.size.height) / 2)
            }
        }
        .drawingGroup()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .ignoresSafeArea()
    }
}

extension View {
    /// The CRT look over this view (see CRTScreen). The app's root has it; a
    /// sheet or full-screen cover shows above the root's overlay, so each
    /// presented screen puts it on its own content too.
    func crtScreen() -> some View {
        overlay { CRTScreen() }
    }
}
