import Foundation

/// The Pokédex of Pokémon Boundless Black 2, for the Pokédex page: each entry's
/// evolution line (with what each step takes) and where to find it in the game.
/// It comes from TamaPoke Link on the Mac (link/dex.py reads the hack's docs),
/// downloaded once (~300 KB) and kept, so it works offline. It's checked for a
/// newer version at most once a day, and only when the Pokédex is opened.
@MainActor
final class GameDex: ObservableObject {
    static let shared = GameDex()

    struct Mon {
        let k: String       // "<national dex>-<form>", e.g. "25-0"
        let dex: Int
        let name: String
        let types: [Int]
    }

    struct Edge: Hashable {
        let from: String, to: String, how: String
    }

    struct Place: Hashable {
        let place: String, detail: String, phase: String, kind: String, note: String
    }

    struct Book {
        let version: Double
        let types: [String]
        let mons: [String: Mon]
        let edges: [Edge]
        let places: [String: [Place]]
    }

    enum Status: Equatable { case idle, loading, failed(String) }

    @Published private(set) var book: Book?
    @Published private(set) var status: Status = .idle

    private var loadedFromDisk = false
    private static let checkEvery: TimeInterval = 24 * 3600

    private static var file: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("boundless-dex.json")
    }

    // MARK: the wire format (link/server.py: watch_dex)

    private struct Reply: Decodable {
        let version: Double
        let same: Bool?
        let types: [String]?
        let mons: [MonRow]?
        let edges: [[String]]?
        let `where`: [String: [[String]]]?
    }

    private struct MonRow: Decodable {
        let k: String, dex: Int, name: String, types: [Int]
        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            k = try c.decode(String.self)
            dex = try c.decode(Int.self)
            name = try c.decode(String.self)
            types = try c.decode([Int].self)
        }
    }

    private struct HaveBody: Encodable { let have: Double? }

    nonisolated private static func parse(_ data: Data) -> Book? {
        guard let r = try? JSONDecoder().decode(Reply.self, from: data),
              let mons = r.mons, let edges = r.edges, let wh = r.where else { return nil }
        var byK: [String: Mon] = [:]
        for m in mons { byK[m.k] = Mon(k: m.k, dex: m.dex, name: m.name, types: m.types) }
        let e = edges.compactMap { $0.count >= 2 ? Edge(from: $0[0], to: $0[1], how: $0.count > 2 ? $0[2] : "") : nil }
        var places: [String: [Place]] = [:]
        for (k, rows) in wh {
            places[k] = rows.map { r in
                func at(_ i: Int) -> String { i < r.count ? r[i] : "" }
                return Place(place: at(0), detail: at(1), phase: at(2), kind: at(3), note: at(4))
            }
        }
        return Book(version: r.version, types: r.types ?? [], mons: byK, edges: e, places: places)
    }

    // MARK: loading

    /// Called when the Pokédex comes on screen: read the kept copy, and ask the
    /// Mac for a newer one if it's been a day (or there's none yet).
    func ensure() {
        if !loadedFromDisk {
            loadedFromDisk = true
            let url = Self.file
            Task.detached(priority: .userInitiated) {
                let book = (try? Data(contentsOf: url)).flatMap(Self.parse)
                await MainActor.run {
                    if self.book == nil { self.book = book }
                    self.refreshIfDue()
                }
            }
            return
        }
        refreshIfDue()
    }

    func retry() {
        UserDefaults.standard.removeObject(forKey: "gamedex.checked")
        refreshIfDue()
    }

    private func refreshIfDue() {
        let checked = UserDefaults.standard.double(forKey: "gamedex.checked")
        guard status != .loading, LinkConfig.isConfigured,
              book == nil || Date().timeIntervalSince1970 - checked > Self.checkEvery else { return }
        status = .loading
        let have = book?.version
        Task {
            do {
                let data = try await LinkClient.postData("/api/watch/dex", HaveBody(have: have))
                let book = await Task.detached { Self.parse(data) }.value
                if let book {
                    try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(),
                                                             withIntermediateDirectories: true)
                    try? data.write(to: Self.file, options: .atomic)
                    self.book = book
                }
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "gamedex.checked")
                status = .idle
            } catch LinkError.refused(let why) where why == "not found" {
                // a Link started before it served the watch its Pokédex
                status = .failed("TamaPoke Link on your Mac needs a restart to send the Pokédex. Restart it, then try again.")
            } catch {
                status = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: questions

    static func key(_ dex: Int) -> String { "\(dex)-0" }

    /// The evolution links joining `k` to its relatives, in the docs' order.
    func family(_ k: String) -> [Edge] {
        guard let book else { return [] }
        var seen: Set<String> = [k], todo = [k]
        while let x = todo.popLast() {
            for e in book.edges {
                for (p, q) in [(e.from, e.to), (e.to, e.from)] where p == x && !seen.contains(q) {
                    seen.insert(q)
                    todo.append(q)
                }
            }
        }
        return book.edges.filter { seen.contains($0.from) || seen.contains($0.to) }
    }
}
