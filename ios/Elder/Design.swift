import CoreText
import SwiftUI

/// Ahly's look, as decided in design/DESIGN.md: melon background, a big status title, the finjan with
/// rising ribbons while Ahly talks, and Apple Fitness style square tiles. Colors live in the asset catalog.
enum Theme {
    static let melon = Color("Melon")
    static let terracotta = Color("Terracotta")
    static let amber = Color("Amber")
    static let deepRed = Color("DeepRed")
    static let ink = Color("Ink")
}

/// The status word for each moment of a conversation. The title and the tiles both read the phase,
/// so they never disagree.
extension Conversation.Phase {
    func title(idle: String) -> String {
        switch self {
        case .idle: idle
        case .listening: "I'm listening…"
        case .thinking: "One moment…"
        case .speaking: "Talking…"
        }
    }
}

/// Every Ahly screen: the status title at the top left, the cup in the middle, tiles at the bottom.
struct AhlyScreen<Tiles: View>: View {
    let title: String
    let talking: Bool
    @ViewBuilder let tiles: Tiles

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StatusTitle(text: title)
            CupHero(talking: talking)
            tiles
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.melon.ignoresSafeArea())
    }
}

/// The large left-aligned title, like an Apple large title. VoiceOver announces each change, since the
/// title is how the screen says whose turn it is.
struct StatusTitle: View {
    let text: String
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 40

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .heavy, design: .rounded))
            .tracking(-0.8)
            .foregroundStyle(Theme.ink)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .padding(.leading, 6)
            .accessibilityAddTraits(.isHeader)
            .onChange(of: text) { _, new in
                AccessibilityNotification.Announcement(new).post()
            }
    }
}

/// A square tile: icon circle at the top left, label at the bottom left. Write the label with a line break
/// where it should wrap ("Show\nme"). A wide tile is a bar instead, icon on the left and the label beside it
/// on one line. At accessibility text sizes the tiles drop their fixed shape so the label never shrinks.
struct Tile: View {
    let label: String
    let icon: String
    let fill: Color
    let textColor: Color
    let iconCircle: Color
    let iconColor: Color
    var wide = false
    let action: () -> Void

    @ScaledMetric(relativeTo: .title) private var labelSize: CGFloat = 34
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            Group {
                if wide {
                    HStack(spacing: 16) {
                        circle
                        text
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 18)
                    .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        circle
                        Spacer(minLength: 0)
                        text
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, minHeight: 170, alignment: .leading)
                    .aspectRatio(typeSize.isAccessibilitySize ? nil : 1, contentMode: .fit)
                }
            }
            .background(fill, in: .rect(cornerRadius: 30, style: .continuous))
            .contentShape(.rect(cornerRadius: 30, style: .continuous))
        }
        .buttonStyle(TilePress())
        .accessibilityLabel(spoken)
    }

    private var circle: some View {
        Image(systemName: icon)
            .font(.system(size: 30, weight: .bold))
            .foregroundStyle(iconColor)
            .frame(width: 68, height: 68)
            .background(iconCircle, in: .circle)
    }

    private var text: some View {
        Text(wide ? spoken : label)
            .font(.system(size: labelSize, weight: .heavy, design: .rounded))
            .tracking(-0.5)
            .lineSpacing(-4)
            .foregroundStyle(textColor)
            .multilineTextAlignment(.leading)
            .lineLimit(typeSize.isAccessibilitySize ? nil : wide ? 1 : 2)
            .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.75)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The label on one line, for wide tiles and VoiceOver.
    private var spoken: String { label.replacingOccurrences(of: "\n", with: " ") }
}

extension Tile {
    /// The wide bar under the two tiles: "Let's chat" while idle, "Stop chatting" during a conversation.
    static func chat(active: Bool, action: @escaping () -> Void) -> Tile {
        active
            ? Tile(label: "Stop chatting", icon: "stop.fill", fill: Theme.deepRed, textColor: .white,
                   iconCircle: .white.opacity(0.22), iconColor: .white, wide: true, action: action)
            : Tile(label: "Let's chat", icon: "mic.fill", fill: Theme.terracotta, textColor: .white,
                   iconCircle: .white.opacity(0.22), iconColor: .white, wide: true, action: action)
    }

    /// Opens guided mode, where Ahly asks what she needs and then asks to see her screen.
    static func help(action: @escaping () -> Void) -> Tile {
        Tile(label: "Can you\nhelp me?", icon: "iphone", fill: Theme.amber, textColor: Theme.ink,
             iconCircle: .white.opacity(0.45), iconColor: Theme.ink, action: action)
    }

    static func showMe(action: @escaping () -> Void) -> Tile {
        Tile(label: "Show\nme", icon: "camera.fill", fill: .white, textColor: Theme.ink,
             iconCircle: Theme.amber, iconColor: Theme.ink, action: action)
    }
}

/// Tiles sink a little when touched, with a light tap felt in the hand.
private struct TilePress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .medium), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}

/// Two tiles side by side, stacked at accessibility text sizes instead of shrinking the text.
struct TileRow<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 12) { content }
        } else {
            HStack(spacing: 12) { content }
        }
    }
}

/// The finjan, centered in the space left between the title and the tiles, with ribbons while Ahly talks.
struct CupHero: View {
    let talking: Bool

    var body: some View {
        GeometryReader { geometry in
            let width = min(geometry.size.width * 0.7, geometry.size.height * 0.95)
            let height = width * 350 / 470 // cup-only.png is 470 by 350
            // In the mockup the cup is 230 wide and the 120 by 70 ribbon box ends 5.5 below the cup's top edge.
            let unit = width / 230
            ZStack {
                Image("Cup")
                    .resizable()
                    .scaledToFit()
                    .frame(width: width, height: height)
                Ribbons(active: talking, lineWidth: 5 * unit)
                    .frame(width: 120 * unit, height: 70 * unit)
                    .offset(y: -height / 2 - 35 * unit + 5.5 * unit)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}

/// Two thin white curls rising from the coffee, each drawing itself upward and fading out (design/DESIGN.md).
/// Only shown while Ahly talks. With Reduce Motion on, both curves are shown still at 0.6 opacity.
struct Ribbons: View {
    let active: Bool
    let lineWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let cycle = 2.6
    /// Length of one curve in the 120 by 70 design box; the visible dash is 90 of these units.
    private let length = 75.5

    var body: some View {
        TimelineView(.animation(paused: !active || reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                ribbon(shiftedBy: 0, time: time)
                ribbon(shiftedBy: 30, time: time - cycle / 2)
            }
        }
        .opacity(active ? 1 : 0)
        .animation(.easeInOut(duration: 0.3), value: active)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func ribbon(shiftedBy dx: CGFloat, time: Double) -> some View {
        let curve = Curl(dx: dx)
        let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round)
        if reduceMotion {
            curve.stroke(.white, style: style).opacity(0.6)
        } else {
            let p = (time.truncatingRemainder(dividingBy: cycle) + cycle).truncatingRemainder(dividingBy: cycle) / cycle
            let eased = p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2 // ease-in-out
            // The dash offset runs from 90 to -150, so the visible 90-unit segment slides up and off the top.
            let offset = 90 - 240 * eased
            let from = max(0, -offset) / length, to = min(length, -offset + 90) / length
            let opacity = p < 0.3 ? 0.9 * p / 0.3 : 0.9 * (1 - (p - 0.3) / 0.7)
            curve.trim(from: min(from, 1), to: max(min(to, 1), 0))
                .stroke(.white, style: style)
                .opacity(opacity)
        }
    }
}

/// One ribbon: `M45 70 C30 50 60 40 45 20 C38 10 50 4 48 0` in a 120 by 70 box, scaled to fit.
private struct Curl: Shape {
    let dx: CGFloat

    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 120, sy = rect.height / 70
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + (x + dx) * sx, y: rect.minY + y * sy) }
        var path = Path()
        path.move(to: pt(45, 70))
        path.addCurve(to: pt(45, 20), control1: pt(30, 50), control2: pt(60, 40))
        path.addCurve(to: pt(48, 0), control1: pt(38, 10), control2: pt(50, 4))
        return path
    }
}

/// "ahly" written out in Pacifico the way the Mac writes "hello": the outline is traced first, then the
/// ink fills in. Shown once, before setup.
struct Wordmark: View {
    var onFinish: () -> Void = {}
    @State private var traced: CGFloat = 0
    @State private var filled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let letters = glyphPath("ahly", font: "Pacifico-Regular", size: 200)

    var body: some View {
        GeometryReader { geometry in
            let bounds = Self.letters.boundingRect
            let scale = geometry.size.width * 0.72 / bounds.width
            ZStack {
                Self.letters
                    .trim(from: 0, to: traced)
                    .stroke(Theme.terracotta, style: StrokeStyle(lineWidth: 2.4 / scale, lineCap: .round, lineJoin: .round))
                Self.letters
                    .fill(Theme.terracotta)
                    .opacity(filled ? 1 : 0)
            }
            .frame(width: bounds.width, height: bounds.height)
            .scaleEffect(scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.melon.ignoresSafeArea())
        .accessibilityElement()
        .accessibilityLabel("Ahly")
        .task {
            if reduceMotion {
                traced = 1
                filled = true
                try? await Task.sleep(for: .seconds(1.5))
            } else {
                withAnimation(.easeInOut(duration: 2.4)) { traced = 1 }
                try? await Task.sleep(for: .seconds(1.9))
                withAnimation(.easeIn(duration: 0.7)) { filled = true }
                try? await Task.sleep(for: .seconds(1.6))
            }
            onFinish()
        }
    }

    /// The outline of a word in a bundled font, as one path with its origin at the top left.
    private static func glyphPath(_ text: String, font name: String, size: CGFloat) -> Path {
        let font = CTFontCreateWithName(name as CFString, size, nil)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        let path = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            for (glyph, position) in zip(glyphs, positions) {
                guard let outline = CTFontCreatePathForGlyph(font, glyph, nil) else { continue }
                // Core Text draws y upwards; SwiftUI draws y downwards.
                path.addPath(outline, transform: CGAffineTransform(translationX: position.x, y: 0).scaledBy(x: 1, y: -1))
            }
        }
        let bounds = path.boundingBoxOfPath
        return Path(path).offsetBy(dx: -bounds.minX, dy: -bounds.minY)
    }
}
