import Foundation

/// A Pokémon from the game save, as TamaPoke Link sent it. Kept with its team
/// slot (tp_slot_extra) so it can go home with everything it came with.
struct Visitor: Codable, Equatable {
    var id: String
    var species: Int
    var speciesName: String
    var nickname: String
    var nicknamed: Bool
    var level: Int
    var shiny: Bool
    var gender: String
    var nature: String
    var natureUp: Int
    var natureDown: Int
    var ability: String
    var item: String
    var moves: [String]
    var ivs: [Int]
    var evs: [Int]
    var base: [Int]
    var evoBase: [String: [Int]]
    var ot: String
    var raw: String

    static let statNames = ["HP", "Atk", "Def", "SpA", "SpD", "Spe"]

    /// The game's stat formula at the watch's level and species (it may have
    /// evolved here): HP, Atk, Def, SpA, SpD, Spe.
    func stats(species now: Int, level: Int) -> [Int] {
        let b = now == species ? base : (evoBase[String(now)] ?? base)
        return (0..<6).map { i in
            let core = (2 * b[i] + ivs[i] + evs[i] / 4) * level / 100
            if i == 0 { return b[0] == 1 ? 1 : core + level + 10 }
            let mult = i == natureUp ? 1.1 : (i == natureDown ? 0.9 : 1.0)
            return Int(Double(core + 5) * mult)
        }
    }

    var genderSymbol: String { gender == "F" ? "♀" : gender == "M" ? "♂" : "" }
}

/// Where TamaPoke Link runs (from Info.plist, written by link/server.py --watch-config).
enum LinkConfig {
    private static func info(_ k: String) -> String {
        let v = (Bundle.main.object(forInfoDictionaryKey: k) as? String ?? "").trimmingCharacters(in: .whitespaces)
        return v.hasPrefix("$(") ? "" : v
    }
    static var token: String { info("TPLinkToken") }
    static var port: Int { Int(info("TPLinkPort")) ?? 8642 }
    static var isConfigured: Bool { !token.isEmpty && !bases.isEmpty }

    /// Addresses to try, the last one that worked first.
    static var bases: [String] {
        var hosts = [info("TPLinkHost"), info("TPLinkIP")].filter { !$0.isEmpty }
        if let last = UserDefaults.standard.string(forKey: "link.lastHost"), hosts.contains(last) {
            hosts.removeAll { $0 == last }
            hosts.insert(last, at: 0)
        }
        return hosts.map { "http://\($0):\(port)" }
    }
}

enum LinkError: LocalizedError {
    case notConfigured, unreachable, refused(String)
    var errorDescription: String? {
        switch self {
        case .notConfigured: "Not set up: see link/README.md on your Mac."
        case .unreachable: "Can't reach your Mac. Is TamaPoke Link running, on the same Wi-Fi?"
        case .refused(let m): m
        }
    }
}

enum LinkClient {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.timeoutIntervalForResource = 20
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    static func post<B: Encodable, R: Decodable>(_ path: String, _ body: B, as: R.Type) async throws -> R {
        try JSONDecoder().decode(R.self, from: try await postData(path, body))
    }

    /// The reply's raw bytes (to keep them, as the game Pokédex does).
    static func postData<B: Encodable>(_ path: String, _ body: B) async throws -> Data {
        guard LinkConfig.isConfigured else { throw LinkError.notConfigured }
        let data = try JSONEncoder().encode(body)
        for base in LinkConfig.bases {
            guard let url = URL(string: base + path) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.httpBody = data
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(LinkConfig.token, forHTTPHeaderField: "X-TamaPoke-Token")
            let reply: (Data, URLResponse)
            do {
                reply = try await session.data(for: req)
            } catch {
                continue  // try the next address
            }
            if let host = url.host { UserDefaults.standard.set(host, forKey: "link.lastHost") }
            let status = (reply.1 as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                let msg = (try? JSONDecoder().decode([String: String].self, from: reply.0))?["error"]
                throw LinkError.refused(msg ?? "The Mac said no (\(status)).")
            }
            return reply.0
        }
        throw LinkError.unreachable
    }

    struct TeamEntry: Encodable {
        let slot: Int, species: Int, name: String, level: Int, shiny: Bool, isEgg: Bool, fromSave: Bool
    }
    struct SyncBody: Encodable { let team: [TeamEntry]; let have: [String] }
    struct Recall: Decodable { let slot: Int; let species: Int }
    struct SyncReply: Decodable { let outbox: [Visitor]; let recalls: [Recall] }
    struct Ack: Encodable { let ids: [String]; let team: [TeamEntry] }
    struct OK: Decodable { let ok: Bool? }

    /// A wild Pokémon caught in a battle, going to the PC (ball 2: Ultra Ball).
    struct CaughtDeposit: Encodable {
        let id: String, slot: Int, species: Int, level: Int, shiny: Bool, caught: Bool, ball: Int
    }

    /// A pet going to the PC: from the save (raw is its record) or raised here.
    struct Deposit: Encodable {
        let id: String, slot: Int, species: Int, level: Int, shiny: Bool, nick: String
        let genes: [Int], bond: Int
        let raw: String?
        var uid: String? = nil   // the pet's id (PetIdentity): the Mac takes each pet once
    }
}
