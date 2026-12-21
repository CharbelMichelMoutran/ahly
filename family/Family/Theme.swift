import SwiftUI
import UIKit

/// The elder app's look (design/DESIGN.md): melon background, white cards, terracotta accents, ink text,
/// SF Pro Rounded. The family app is a sibling of Ahly, so it shares its colors and cup icon; its icon's
/// one difference is the terracotta background.
extension Color {
    static let melon = Color("Melon")
    static let terracotta = Color("Terracotta")
    static let amber = Color("Amber")
    static let ink = Color("Ink")
    static let deepRed = Color("DeepRed")
}

enum Theme {
    /// Navigation titles are drawn by UIKit, so they get the rounded heavy font here.
    static func apply() {
        func rounded(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            return UIFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: size)
        }
        let ink = UIColor(named: "Ink") ?? .label
        let bar = UINavigationBarAppearance()
        bar.configureWithTransparentBackground()
        bar.largeTitleTextAttributes = [.font: rounded(36, .heavy), .foregroundColor: ink]
        bar.titleTextAttributes = [.font: rounded(17, .bold), .foregroundColor: ink]
        UINavigationBar.appearance().standardAppearance = bar
        UINavigationBar.appearance().scrollEdgeAppearance = bar
        UINavigationBar.appearance().compactAppearance = bar
    }
}

extension View {
    /// Melon behind lists and forms, with the default white rows as cards.
    func ahlyBackground() -> some View {
        scrollContentBackground(.hidden).background(Color.melon)
    }

    /// A screen titled the elder app's way: the title is drawn in the list by `ScreenTitle`, so the
    /// navigation bar keeps it only for VoiceOver and shows nothing.
    func ahlyScreen(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) } }
            .ahlyBackground()
    }
}

/// The elder app's title style (design/DESIGN.md): 40pt heavy SF Pro Rounded, tracking -0.8.
struct ScreenTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 40, weight: .heavy, design: .rounded))
            .tracking(-0.8)
            .foregroundStyle(Color.ink)
            .textCase(nil)
            .lineLimit(2)
            .minimumScaleFactor(0.75)
            .padding(.leading, -20) // line up with the cards' edge, not their text
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Section headers in the same family: heavy rounded, ink, sentence case.
struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 20, weight: .heavy, design: .rounded))
            .tracking(-0.3)
            .foregroundStyle(Color.ink)
            .textCase(nil)
            .padding(.leading, -20)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The handwritten "ahly" wordmark with "family" under it, as on the elder app's first launch.
struct Wordmark: View {
    var body: some View {
        VStack(spacing: -6) {
            Text("ahly")
                .font(.custom("Pacifico-Regular", size: 64))
                .fontDesign(nil) // the app-wide rounded design would otherwise replace the script font
                .foregroundStyle(Color.terracotta)
            Text("family")
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .tracking(2)
                .foregroundStyle(Color.ink)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ahly family")
    }
}
