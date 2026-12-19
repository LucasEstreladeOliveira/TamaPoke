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
            HStack(spacing: 4) {
                BWBand(title: "Team \(game.team.count)/\(GameStore.maxTeam)")
                // the whole team out together (ParkView)
                Button {
                    showPark = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "tree.fill").font(.system(size: 11, weight: .bold))
                        Text("Park").font(.bw(12))
                    }
                    .padding(.horizontal, 7).frame(height: 24)
                }
                .buttonStyle(BWButtonStyle(radius: 8))
                .fixedSize()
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
                .font(.bw(11, .medium))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, inset.top)
        .padding(.bottom, inset.bottom + 9)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BWBackground())
        .fullScreenCover(isPresented: $showPark) { ParkView().closeButton().crtScreen() }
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

/// A compact menu button, so both buttons and the status line fit on a 40 mm watch.
private struct CardButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.bw(14))
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 34)
            .bwText()
            .bwPanel(selected: configuration.isPressed, radius: 10)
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
            VStack(spacing: BW.compact ? 8 : 12) {
                BWMessage(text: "Send \(name) to the PC?\n" +
                          (fromSave ? "It goes back to your save, with the levels and evolutions it gained here."
                                    : "It joins your game save as a new Pokémon, with you as its trainer. It leaves the watch."))
                if let m = game.link.message, game.link.failed, !sending {
                    Text(m).font(.bw(12, .medium)).foregroundStyle(Color(hex: 0xF08070)).multilineTextAlignment(.center)
                }
                Button {
                    sending = true
                    Task {
                        let ok = await game.sendToPC(slot: slot)
                        sending = false
                        if ok { dismiss() }
                    }
                } label: {
                    HStack(spacing: 8) {
                        BWIcon(systemName: "arrow.up.forward.app", tint: BW.blue, size: BW.compact ? 22 : 28)
                        if sending { ProgressView() } else { Text("Send").font(.bw(BW.compact ? 14 : 17)) }
                        Spacer()
                    }
                    .padding(.horizontal, 10).frame(minHeight: BW.compact ? 38 : 48)
                }
                .buttonStyle(BWButtonStyle())
                .disabled(sending)
                Button {
                    dismiss()
                } label: {
                    HStack(spacing: 8) {
                        BWIcon(systemName: "xmark", tint: Color(hex: 0x7A7F90), size: BW.compact ? 22 : 28)
                        Text("Not now").font(.bw(BW.compact ? 14 : 17))
                        Spacer()
                    }
                    .padding(.horizontal, 10).frame(minHeight: BW.compact ? 38 : 48)
                }
                .buttonStyle(BWButtonStyle())
            }
            .padding(BW.compact ? 2 : 18)
        }
        .background(BWBackground())
    }
}
