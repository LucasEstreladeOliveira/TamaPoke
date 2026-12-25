import SwiftUI
import Combine
import MultipeerConnectivity

/// Keeps the link and the trade going while the Trade screen is open.
@MainActor
final class TradeHub: ObservableObject {
    let link = TradeLink()
    @Published private(set) var session: TradeSession?
    private var sub: AnyCancellable?
    private var trainer = ""

    init() {
        sub = link.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        link.onConnected = { [weak self] in
            guard let self else { return }
            let t = TradeSession(team: PhoneTradeTeam.shared, storage: PhoneTradeStorage.shared)
            t.send = { [weak self] m in self?.link.send(m) }
            self.session = t
            t.start(trainer: self.trainer)
        }
        link.onMessage = { [weak self] m in self?.session?.receive(m) }
        link.onDisconnected = { [weak self] in self?.session?.disconnected() }
    }

    func start(trainer: String) {
        self.trainer = trainer
        session = nil
        link.start(name: trainer)
    }

    func stop() {
        link.stop()
        session = nil
    }
}

/// Trade face to face: find a friend's iPhone nearby, both pick a Pokémon,
/// both confirm, and they swap (the watches follow at their next sync).
struct TradeView: View {
    @EnvironmentObject var game: GameStore
    @EnvironmentObject var sprites: SpriteLibrary
    @StateObject private var hub = TradeHub()
    @State private var trainer = PhoneTradeStorage.shared.trainer

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let s = hub.session {
                    TradeRoom(trade: s, again: { hub.start(trainer: trainer) })
                } else {
                    lobby
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .background(BWBackground())
        .bwTitle("Trade")
        .onAppear {
            if trainer.isEmpty {
                trainer = "Trainer \(Int.random(in: 100...999))"
                PhoneTradeStorage.shared.trainer = trainer
            }
            hub.start(trainer: trainer)
        }
        .onDisappear { hub.stop() }
        #if DEBUG
        // two simulators trade on their own: `-autotrade invite` asks the first
        // trainer it finds, `-autotrade accept` says yes
        .onChange(of: hub.link.nearby) { _, n in
            if Self.auto == "invite", hub.session == nil, hub.link.connecting == nil, let p = n.first { hub.link.invite(p) }
        }
        .onChange(of: hub.link.invitedBy) { _, p in if Self.auto == "accept", p != nil { hub.link.answer(true) } }
        #endif
        .alert(hub.link.invitedBy.map { "\($0.displayName) wants to trade" } ?? "",
               isPresented: Binding(get: { hub.link.invitedBy != nil }, set: { if !$0 { hub.link.answer(false) } })) {
            Button("Trade") { hub.link.answer(true) }
            Button("Not now", role: .cancel) { hub.link.answer(false) }
        }
    }

    private var lobby: some View {
        VStack(spacing: 14) {
            VStack(spacing: 8) {
                BWBand(title: "Your trainer name", icon: "person.fill", tint: BW.blue)
                TextField("Trainer name", text: $trainer)
                    .font(.bw(17))
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .onSubmit {
                        trainer = String(trainer.trimmingCharacters(in: .whitespaces).prefix(20))
                        if trainer.isEmpty { trainer = "Trainer" }
                        PhoneTradeStorage.shared.trainer = trainer
                        hub.start(trainer: trainer)   // others see the new name
                    }
                    .bwText()
                    .padding(12)
                    .bwPanel()
            }
            VStack(spacing: 8) {
                BWBand(title: "Trainers nearby", icon: "dot.radiowaves.left.and.right", tint: BW.green)
                if hub.link.nearby.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().tint(BW.ink)
                        Text("Looking… Ask your friend to open Team → Trade on their iPhone.")
                            .font(.bw(14, .medium))
                    }
                    .bwText()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .bwPanel()
                }
                ForEach(hub.link.nearby, id: \.self) { peer in
                    Button { hub.link.invite(peer) } label: {
                        HStack(spacing: 10) {
                            BWIcon(systemName: "iphone", tint: BW.green, size: 30)
                            Text(peer.displayName).font(.bw(16))
                            Spacer()
                            if hub.link.connecting == peer {
                                Text("Asking…").font(.bw(12, .medium)).foregroundStyle(BW.faint)
                                ProgressView().tint(BW.ink)
                            } else {
                                Text("Trade").font(.bw(14)).foregroundStyle(BW.blue)
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 50)
                    }
                    .buttonStyle(BWButtonStyle())
                    .disabled(hub.link.connecting != nil)
                }
            }
            ForEach(PhoneTradeStorage.shared.journal, id: \.id) { r in
                BWMessage(text: "Your trade with \(r.peerName) didn't finish. Trade with \(r.peerName) again to finish it: nobody loses a Pokémon.")
            }
            BWMessage(text: "Both pick a Pokémon and both confirm; then they swap. Your watch gets the change at its next sync.")
        }
    }
}

#if DEBUG
extension TradeView {
    static var auto: String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-autotrade"), i + 1 < a.count else { return nil }
        return a[i + 1]
    }
}
#endif

/// One trade with the phone on the other end.
private struct TradeRoom: View {
    @EnvironmentObject var game: GameStore
    @EnvironmentObject var sprites: SpriteLibrary
    @ObservedObject var trade: TradeSession
    let again: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            if let n = trade.note { BWMessage(text: n) }
            switch trade.phase {
            case .waiting:
                status("Connecting…", busy: true)
            case .picking:
                picking
            case .trading:
                offers
                status("Trading…", busy: true)
            case let .done(got, gave):
                done(got: got, gave: gave)
            case let .failed(why), let .unresolved(why):
                BWMessage(text: why)
                Button("Back", action: again).buttonStyle(BWButtonStyle()).font(.bw(16))
            }
        }
        .onChange(of: trade.phase) { _, p in if case .done = p { Haptics.play(4) } }
        #if DEBUG
        // the simulator test: offer the Pokémon on screen, confirm once theirs is in
        .onChange(of: trade.phase) { _, p in
            if TradeView.auto != nil, p == .picking { trade.pick(uid: PetIdentity.uid(slot: game.activeSlot)) }
        }
        .onChange(of: trade.theirs) { _, t in
            if TradeView.auto != nil, t != nil {
                Task { try? await Task.sleep(for: .seconds(2)); trade.confirm() }
            }
        }
        #endif
    }

    private var picking: some View {
        VStack(spacing: 14) {
            offers
            if trade.iConfirmed {
                status(trade.theyConfirmed ? "Trading…" : "Waiting for \(trade.peerName) to confirm…", busy: true)
                Button("Change my mind") { trade.unconfirm() }
                    .font(.bw(15)).foregroundStyle(BW.blue).buttonStyle(.plain)
            } else {
                Button { trade.confirm() } label: {
                    HStack {
                        BWIcon(systemName: "arrow.left.arrow.right", tint: BW.green, size: 30)
                        Text("Trade!").font(.bw(18))
                        Spacer()
                        if trade.theyConfirmed {
                            Text("\(trade.peerName) is ready").font(.bw(12, .medium)).foregroundStyle(BW.faint)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 54)
                }
                .buttonStyle(BWButtonStyle())
                .disabled(!trade.canConfirm)
            }
            VStack(spacing: 8) {
                BWBand(title: "Pick one to offer", icon: "person.3.fill")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(Array(game.team.enumerated()), id: \.offset) { i, s0 in
                        let s = i == game.activeSlot ? game.state : s0
                        let uid = PetIdentity.uid(slot: i)
                        let ok = !s.isEgg && !s.visitor && s.ceremony == 0 && uid.map { !trade.locked.contains($0) } ?? false
                        let picked = uid != nil && trade.mine?.uid == uid
                        Button { trade.pick(uid: picked ? nil : uid) } label: {
                            petCard(species: Int(s.species), shiny: s.shiny, name: game.name(of: s),
                                    detail: s.isEgg ? "Egg" : s.visitor ? "From your game" : "Lv\(s.level)",
                                    egg: s.isEgg, selected: picked)
                        }
                        .buttonStyle(.plain)
                        .disabled(!ok || trade.iConfirmed)
                        .opacity(ok ? 1 : 0.45)
                    }
                }
                BWMessage(text: "Eggs and Pokémon from your game save stay with you.")
            }
        }
    }

    /// Yours and theirs, side by side.
    private var offers: some View {
        HStack(alignment: .top, spacing: 10) {
            offerSide("You", trade.mine?.pet, ready: trade.iConfirmed, empty: "Pick one below")
            Image(systemName: "arrow.left.arrow.right").font(.system(size: 18, weight: .heavy)).foregroundStyle(BW.faint)
                .padding(.top, 40)
            offerSide(trade.peerName, trade.theirs?.pet, ready: trade.theyConfirmed, empty: "Choosing…")
        }
    }

    private func offerSide(_ who: String, _ p: TradePet?, ready: Bool, empty: String) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Text(who).font(.bw(13)).lineLimit(1).minimumScaleFactor(0.7)
                if ready { Image(systemName: "checkmark.circle.fill").foregroundStyle(BW.green) }
            }
            if let p {
                petCard(species: p.species, shiny: p.shiny, name: p.name, detail: "Lv\(p.level)", egg: false, selected: ready)
            } else {
                Text(empty).font(.bw(13, .medium)).foregroundStyle(BW.faint)
                    .frame(maxWidth: .infinity, minHeight: 96)
                    .bwPanel(.dark)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func done(got: TradePet, gave: TradePet) -> some View {
        VStack(spacing: 12) {
            BWBand(title: "Trade complete!", icon: "sparkles", tint: BW.gold)
            if let t = sprites.thumbnail(got.species, shiny: got.shiny) {
                Image(decorative: t, scale: 1).resizable().interpolation(.none).scaledToFit()
                    .frame(width: 120, height: 120)
            }
            Text("\(gave.name) went to \(trade.peerName).\nYou got \(got.name)!")
                .font(.bw(17)).multilineTextAlignment(.center)
                .bwText()
                .padding(12)
                .frame(maxWidth: .infinity)
                .bwPanel()
            BWMessage(text: "It's on your team now, and on your watch after its next sync.")
            Button("Trade again", action: again).buttonStyle(BWButtonStyle()).font(.bw(16))
        }
    }

    private func status(_ text: String, busy: Bool) -> some View {
        HStack(spacing: 10) {
            if busy { ProgressView().tint(BW.ink) }
            Text(text).font(.bw(15, .medium))
            Spacer()
        }
        .bwText()
        .padding(12)
        .bwPanel()
    }

    private func petCard(species: Int, shiny: Bool, name: String, detail: String, egg: Bool, selected: Bool) -> some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(.white.opacity(selected ? 0.16 : 0.08))
                if !egg, let t = sprites.thumbnail(species, shiny: shiny) {
                    Image(decorative: t, scale: 1).resizable().interpolation(.none).scaledToFit().padding(3)
                } else if egg {
                    Image(systemName: "oval.portrait.fill").foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 3) {
                    Text(name).font(.bw(14)).lineLimit(1).minimumScaleFactor(0.7)
                    if shiny && !egg { Image(systemName: "sparkles").font(.system(size: 10)).foregroundStyle(.yellow) }
                }
                Text(detail).font(.bw(12, .semibold))
            }
            .bwText(.dark)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
        .bwPanel(.dark, selected: selected, tint: selected ? BW.cursor : nil)
        .contentShape(Rectangle())
    }
}
