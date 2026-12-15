import SwiftUI

/// First game: pick your partner (the board offers the gen 1 trio; the watch
/// adds the starters of every generation, downloaded when shown).
struct StarterView: View {
    @EnvironmentObject var game: GameStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: BW.compact ? 6 : 10) {
                    BWMessage(text: "Choose your partner!", more: true)
                    ForEach([1, 4, 7], id: \.self) { d in StarterRow(dex: d) }
                    NavigationLink { MoreStarters() } label: {
                        Text("More partners…").font(.bw(BW.compact ? 13 : 16)).frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(BWButtonStyle(tone: .dark))
                    .padding(.top, 4)
                }
                .padding(BW.compact ? 2 : 18)
            }
            .background(BWBackground())
            .toolbar(.hidden, for: .navigationBar)  // no close button: the game waits for a choice
        }
        .interactiveDismissDisabled()
    }
}

private struct MoreStarters: View {
    var body: some View {
        ScrollView {
            LazyVStack(spacing: BW.compact ? 6 : 10) {
                ForEach(Dex.starters.filter { Dex.hasSprite($0) && ![1, 4, 7].contains($0) }, id: \.self) { d in
                    StarterRow(dex: d)
                }
                ForEach([25, 133], id: \.self) { d in StarterRow(dex: d) }
            }
            .padding(BW.compact ? 2 : 18)
        }
        .background(BWBackground())
        .bwTitle("Partners")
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
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(Dex.accent(dex).opacity(0.25)).overlay(Circle().strokeBorder(BW.rim, lineWidth: 1.5))
                    if let t = sprites.thumbnail(dex) {
                        Image(decorative: t, scale: 1).resizable().interpolation(.none).scaledToFit().padding(3)
                    } else if sprites.hasFailed(dex, shiny: false) {
                        Image(systemName: "wifi.exclamationmark")
                    } else {
                        ProgressView().tint(BW.ink)
                    }
                }
                .frame(width: BW.compact ? 38 : 52, height: BW.compact ? 38 : 52)
                Text(Dex.name(dex)).font(.bw(BW.compact ? 15 : 18))
                Spacer()
                BWTag(text: Dex.number(dex), color: Dex.accent(dex))
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
        }
        .buttonStyle(BWButtonStyle())
    }
}
