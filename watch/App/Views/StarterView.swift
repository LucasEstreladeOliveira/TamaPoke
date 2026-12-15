import SwiftUI

/// First game: pick your partner (the board offers the gen 1 trio; the watch
/// adds the starters of every generation, downloaded when shown).
struct StarterView: View {
    @EnvironmentObject var game: GameStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 6) {
                    Text("Choose your partner").font(.headline)
                    ForEach([1, 4, 7], id: \.self) { d in StarterRow(dex: d) }
                    NavigationLink("More partners…") { MoreStarters() }
                        .font(.footnote)
                        .padding(.top, 4)
                }
            }
            .toolbar(.hidden, for: .navigationBar)  // no close button: the game waits for a choice
        }
        .interactiveDismissDisabled()
    }
}

private struct MoreStarters: View {
    var body: some View {
        List {
            ForEach(Dex.starters.filter { Dex.hasSprite($0) && ![1, 4, 7].contains($0) }, id: \.self) { d in
                StarterRow(dex: d)
            }
            ForEach([25, 133], id: \.self) { d in StarterRow(dex: d) }
        }
        .navigationTitle("Partners")
    }
}

private struct StarterRow: View {
    let dex: Int
    @EnvironmentObject var game: GameStore
    @EnvironmentObject var sprites: SpriteLibrary

    var body: some View {
        Button {
            game.chooseStarter(dex)
        } label: {
            HStack {
                Group {
                    if let t = sprites.thumbnail(dex) {
                        Image(decorative: t, scale: 1).resizable().interpolation(.none).scaledToFit()
                    } else if sprites.hasFailed(dex, shiny: false) {
                        Image(systemName: "wifi.exclamationmark")
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: 36, height: 36)
                Text(Dex.name(dex))
                Spacer()
            }
        }
        .tint(Dex.accent(dex))
    }
}
