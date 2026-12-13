import SwiftUI
import UIKit

/// The DadBod World Championships look: black, charcoal and gold, with loud condensed headings.
enum Theme {
    static let gold = Color(red: 0.961, green: 0.784, blue: 0.259)      // #F5C842
    static let goldDeep = Color(red: 0.831, green: 0.596, blue: 0.039)  // #D4980A
    static let ink = Color(red: 14 / 255, green: 11 / 255, blue: 4 / 255)
    static let card = Color(red: 0.10, green: 0.09, blue: 0.07)

    static let goldGradient = LinearGradient(colors: [gold, goldDeep], startPoint: .top, endPoint: .bottom)

    /// Sets the navigation and tab bars app-wide, which SwiftUI can't style on its own.
    static func applyBarAppearance() {
        let goldUI = UIColor(gold)

        let nav = UINavigationBarAppearance()
        nav.configureWithDefaultBackground()
        nav.largeTitleTextAttributes = [
            .font: UIFont.systemFont(ofSize: 34, weight: .black, width: .condensed),
            .foregroundColor: goldUI,
        ]
        nav.titleTextAttributes = [
            .font: UIFont.systemFont(ofSize: 18, weight: .heavy, width: .condensed),
            .foregroundColor: UIColor.white,
        ]
        let edge = nav.copy()
        edge.configureWithTransparentBackground()
        edge.largeTitleTextAttributes = nav.largeTitleTextAttributes
        edge.titleTextAttributes = nav.titleTextAttributes
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = edge

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = .black
        tab.shadowColor = goldUI.withAlphaComponent(0.25)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }
}

extension Font {
    /// The poster's heading face: heavy, condensed, sports-broadcast.
    static func poster(_ size: CGFloat, weight: Font.Weight = .black) -> Font {
        .system(size: size, weight: weight).width(.condensed)
    }
}

/// The main call to action: a gold championship slab with black type.
struct GoldButtonStyle: ButtonStyle {
    var height: CGFloat = 52
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.poster(20))
            .textCase(.uppercase)
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Theme.goldGradient, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.35), lineWidth: 1))
            .shadow(color: Theme.gold.opacity(isEnabled ? 0.35 : 0), radius: 10)
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The secondary button: black with a gold rim and white type.
struct DarkGoldButtonStyle: ButtonStyle {
    var height: CGFloat = 52
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.poster(20, weight: .heavy))
            .textCase(.uppercase)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.gold.opacity(0.55), lineWidth: 1.5))
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A scoreboard-style section label.
struct ScoreboardHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.poster(15, weight: .heavy))
            .textCase(.uppercase)
            .kerning(1.5)
            .foregroundStyle(Theme.gold)
    }
}
