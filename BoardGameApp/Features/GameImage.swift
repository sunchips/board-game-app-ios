import SwiftUI
import UIKit

/// A game's artwork, or a neutral picture for a game that came from the server
/// after this version of the app was built. Resizable, like `Image.resizable()`.
struct GameImage: View {
    static let placeholderSymbol = "die.face.5"

    let slug: String

    static func isBundled(_ slug: String) -> Bool {
        UIImage(named: slug) != nil
    }

    var body: some View {
        if Self.isBundled(slug) {
            Image(slug)
                .resizable()
        } else {
            Rectangle()
                .fill(.quaternary)
                .overlay {
                    Image(systemName: Self.placeholderSymbol)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(0.45)
                        .foregroundStyle(.secondary)
                }
                .accessibilityHidden(true)
        }
    }
}

/// A game's name with its artwork, for menus.
struct GameLabel: View {
    let game: GameDefinition

    var body: some View {
        if GameImage.isBundled(game.slug) {
            Label(game.displayName, image: game.slug)
        } else {
            Label(game.displayName, systemImage: GameImage.placeholderSymbol)
        }
    }
}
