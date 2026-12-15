import SwiftUI

/// The card past the last pet on the home screen: how big the team is, a new
/// egg, and TamaPoke Link (trade with the game save on your Mac).
struct TeamCard: View {
    let inset: EdgeInsets
    @EnvironmentObject var game: GameStore
    @State private var showPark = false

    var body: some View {
        let l = game.link
        VStack(spacing: 5) {
            HStack {
                Text("Team \(game.team.count)/\(GameStore.maxTeam)")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                Spacer(minLength: 4)
                // the whole team out together (ParkView)
                Button {
                    showPark = true
                } label: {
                    Label("Park", systemImage: "tree.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 9).frame(height: 26)
                        .background(Color(hex: 0x58B868).opacity(0.85), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(game.team.isEmpty)
            }
            if game.team.count < GameStore.maxTeam {
                Button {
                    game.addToTeam()
                } label: {
                    Label("New egg", systemImage: "plus.circle.fill")
                }
                .buttonStyle(CardButton())
                .disabled(!game.canAddToTeam)
            }
            Button {
                Task { await game.syncWithPC() }
            } label: {
                HStack(spacing: 4) {
                    if l.syncing {
                        ProgressView().frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text("Sync with PC")
                }
            }
            .buttonStyle(CardButton())
            .disabled(!game.linkConfigured || l.syncing)
            footer
                .font(.system(size: 11))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, inset.top)
        .padding(.bottom, inset.bottom + 9)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: 0x15181F))
        .fullScreenCover(isPresented: $showPark) { ParkView().closeButton() }
    }

    @ViewBuilder
    private var footer: some View {
        let l = game.link
        if game.team.count < GameStore.maxTeam && !game.canAddToTeam {
            Text("Hatch your first partner first.").foregroundStyle(.secondary)
        } else if !game.linkConfigured {
            Text("Run TamaPoke Link on your Mac to trade with your game save.").foregroundStyle(.secondary)
        } else if let m = l.message {
            Text(m).foregroundStyle(l.failed ? Color(hex: 0xF0705F) : .secondary)
        } else if let d = l.lastSync {
            Text("Synced \(d.formatted(.relative(presentation: .named))).").foregroundStyle(.secondary)
        } else {
            Text("Pokémon you send from the save arrive here.").foregroundStyle(.secondary)
        }
    }
}

/// A compact pill, so both buttons and the status line fit on a 40 mm watch.
private struct CardButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(.white.opacity(configuration.isPressed ? 0.26 : 0.15), in: Capsule())
            .opacity(enabled ? 1 : 0.45)
    }
}

/// Confirm sending the pet in a slot to the game save on the Mac.
struct SendToPCSheet: View {
    let slot: Int
    @EnvironmentObject var game: GameStore
    @Environment(\.dismiss) private var dismiss
    @State private var sending = false

    var body: some View {
        let s = game.team.indices.contains(slot) ? game.team[slot] : game.state
        let name = game.name(of: s)
        let fromSave = game.visitor(at: slot) != nil
        ScrollView {
            VStack(spacing: 8) {
                Text("Send \(name) to the PC?").font(.headline).multilineTextAlignment(.center)
                Text(fromSave ? "It goes back to your save, with the levels and evolutions it gained here."
                              : "It joins your game save as a new Pokémon, with you as its trainer. It leaves the watch.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let m = game.link.message, game.link.failed, !sending {
                    Text(m).font(.footnote).foregroundStyle(Color(hex: 0xF0705F)).multilineTextAlignment(.center)
                }
                Button {
                    sending = true
                    Task {
                        let ok = await game.sendToPC(slot: slot)
                        sending = false
                        if ok { dismiss() }
                    }
                } label: {
                    if sending { ProgressView() } else { Text("Send") }
                }
                .tint(Color(hex: 0x4F93C4))
                .disabled(sending)
                Button("Not now") { dismiss() }
            }
        }
    }
}
