import CoreGraphics
import Foundation

/// Where a species' sprite comes from, in order: sprites bundled with the app
/// (a handful of starters, so the first run works offline), the on-disk cache,
/// then PMD SpriteCollab on GitHub (the same files https://sprites.pmdcollab.org/
/// shows). Only the sheets TamaPoke animates are downloaded (~20-100 KB a species).
actor SpriteStore {
    static let shared = SpriteStore()

    static let remoteBase = URL(string: "https://raw.githubusercontent.com/PMDCollab/SpriteCollab/master/sprite")!

    struct Key: Hashable, Sendable { let dex: Int; let shiny: Bool }

    private var memory: [Key: SpriteSet] = [:]
    private var recent: [Key] = []
    private var inflight: [Key: Task<SpriteSet, Error>] = [:]
    private let memoryLimit = 12

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.waitsForConnectivity = true
        cfg.timeoutIntervalForResource = 120
        return URLSession(configuration: cfg)
    }()

    /// For the offsets of a sprite that's already here: gives up at once offline
    /// (the sprite is shown anyway, and they're tried again next time).
    private static let quick: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8
        cfg.waitsForConnectivity = false
        cfg.timeoutIntervalForResource = 15
        return URLSession(configuration: cfg)
    }()

    nonisolated static func folderName(_ key: Key) -> String {
        String(format: "%04d", key.dex) + (key.shiny ? "s" : "")
    }

    nonisolated static var cacheRoot: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Sprites", isDirectory: true)
    }

    /// Offsets sheets fetched later for sprites that came without them (bundled
    /// ones, and downloads from before they were fetched).
    nonisolated static func offsetsFolder(_ key: Key) -> URL {
        cacheRoot.appendingPathComponent("Offsets", isDirectory: true).appendingPathComponent(folderName(key), isDirectory: true)
    }

    nonisolated static var bundleRoot: URL? {
        Bundle.main.url(forResource: "Sprites", withExtension: nil)
    }

    /// Normal sprite when the species has no shiny one (48 of them).
    nonisolated static func key(dex: Int, shiny: Bool) -> Key {
        let hasShiny = Int(tp_dex_sprite_flags(Int16(dex))) & 2 != 0
        return Key(dex: dex, shiny: shiny && hasShiny)
    }

    /// Already in memory (no I/O): for drawing without a flash of placeholder.
    func cached(_ key: Key) -> SpriteSet? { memory[key] }

    func sprite(dex: Int, shiny: Bool) async throws -> SpriteSet {
        let key = Self.key(dex: dex, shiny: shiny)
        if let s = memory[key] { touch(key); return s }
        if let t = inflight[key] { return try await t.value }
        let task = Task { try await Self.load(key, session: session) }
        inflight[key] = task
        defer { inflight[key] = nil }
        let s = try await task.value
        memory[key] = s
        touch(key)
        return s
    }

    /// First idle frame only, copied out of its sheet so the sheet can be freed
    /// (the Pokedex grid shows many of these at once; full sets are ~1-3 MB decoded).
    func thumbnail(dex: Int, shiny: Bool) async throws -> CGImage {
        let key = Self.key(dex: dex, shiny: shiny)
        if let t = thumbs[key] { return t }
        let frame: CGImage
        if let set = memory[key], let f = set.thumbnail {
            frame = f
        } else {
            let folder: URL
            if let f = Self.localFolder(key) { folder = f } else { folder = try await Self.download(key, session: session) }
            let xml = try Data(contentsOf: folder.appendingPathComponent("AnimData.xml"))
            let anim = try AnimData(xml: xml)
            guard let idle = anim.anims["Idle"],
                  let png = try? Data(contentsOf: folder.appendingPathComponent("\(idle.sheet)-Anim.png")),
                  let sheet = PMDDecoder.cgImage(png),
                  let a = PMDDecoder.slice(sheet: sheet, anim: idle, row: 0) else { throw SpriteError.noIdle }
            frame = a.frames[0]
        }
        let copy = Self.detachedCopy(frame) ?? frame
        thumbs[key] = copy
        return copy
    }

    private var thumbs: [Key: CGImage] = [:]

    private static func detachedCopy(_ img: CGImage) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    /// Make sure the files are on disk (the next egg, the next evolution...).
    func prefetch(dex: Int, shiny: Bool) async {
        let key = Self.key(dex: dex, shiny: shiny)
        if memory[key] != nil || Self.localFolder(key) != nil { return }
        _ = try? await Self.download(key, session: session)
    }

    nonisolated func isAvailableOffline(dex: Int, shiny: Bool) -> Bool {
        Self.localFolder(Self.key(dex: dex, shiny: shiny)) != nil
    }

    private func touch(_ key: Key) {
        recent.removeAll { $0 == key }
        recent.append(key)
        while recent.count > memoryLimit {
            memory[recent.removeFirst()] = nil
        }
    }

    // MARK: - loading

    private static func localFolder(_ key: Key) -> URL? {
        let fm = FileManager.default
        let name = folderName(key)
        if let b = bundleRoot?.appendingPathComponent(name),
           fm.fileExists(atPath: b.appendingPathComponent("AnimData.xml").path) { return b }
        let c = cacheRoot.appendingPathComponent(name)
        if fm.fileExists(atPath: c.appendingPathComponent("AnimData.xml").path) { return c }
        return nil
    }

    private static func load(_ key: Key, session: URLSession) async throws -> SpriteSet {
        if let folder = localFolder(key) {
            await fetchOffsetsIfMissing(key, folder: folder)
            return try decode(folder: folder, key: key)
        }
        let folder = try await download(key, session: session)
        return try decode(folder: folder, key: key)
    }

    /// Where a sheet's offsets are: with the sprite, or fetched later.
    private static func offsetsFile(_ sheet: String, folder: URL, key: Key?) -> URL? {
        let fm = FileManager.default
        let here = folder.appendingPathComponent("\(sheet)-Offsets.png")
        if fm.fileExists(atPath: here.path) { return here }
        guard let key else { return nil }
        let later = offsetsFolder(key).appendingPathComponent("\(sheet)-Offsets.png")
        return fm.fileExists(atPath: later.path) ? later : nil
    }

    /// A sprite from before offsets were fetched (or a bundled one): get them now.
    private static func fetchOffsetsIfMissing(_ key: Key, folder: URL) async {
        guard let xml = try? Data(contentsOf: folder.appendingPathComponent("AnimData.xml")),
              let anim = try? AnimData(xml: xml) else { return }
        let sheets = Set(PetAction.sheetNames.compactMap { anim.sheet(for: $0) })
            .filter { offsetsFile($0, folder: folder, key: key) == nil }
        guard !sheets.isEmpty else { return }
        let remote = remoteFolder(key)
        let dest = offsetsFolder(key)
        try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        await withTaskGroup(of: Void.self) { group in
            for sheet in sheets {
                group.addTask {
                    guard let (d, r) = try? await quick.data(from: remote.appendingPathComponent("\(sheet)-Offsets.png")),
                          let code = (r as? HTTPURLResponse)?.statusCode else { return }   // offline: next time
                    // none on the server: an empty file, so it isn't asked for again
                    let keep = code == 200 ? d : code == 404 ? Data() : nil
                    try? keep?.write(to: dest.appendingPathComponent("\(sheet)-Offsets.png"), options: .atomic)
                }
            }
        }
    }

    /// A battle's sprites: idle, attack and hurt seen from one direction (sheet
    /// row: 3 up-right, your Pokémon from behind; 7 down-left, the opponent).
    /// Not kept in memory here: the battle holds them while it lasts.
    func facing(dex: Int, shiny: Bool, row: Int) async throws -> SpriteSet {
        let key = Self.key(dex: dex, shiny: shiny)
        let folder: URL
        if let f = Self.localFolder(key) { folder = f } else { folder = try await Self.download(key, session: session) }
        return try Self.decode(folder: folder, key: key, row: row)
    }

    /// Animations seen from all 8 directions (index = sheet row: 0 down, 1 down-right,
    /// 2 right, 3 up-right, 4 up, 5 up-left, 6 left, 7 down-left), for the fetch game.
    /// Each sheet is decoded once; single-row sheets repeat their one row.
    func allDirections(dex: Int, shiny: Bool, actions: [PetAction]) async throws -> [PetAction: [SpriteAnimation]] {
        let key = Self.key(dex: dex, shiny: shiny)
        let folder: URL
        if let f = Self.localFolder(key) { folder = f } else { folder = try await Self.download(key, session: session) }
        await Self.fetchOffsetsIfMissing(key, folder: folder)
        let data = try AnimData(xml: Data(contentsOf: folder.appendingPathComponent("AnimData.xml")))
        var out: [PetAction: [SpriteAnimation]] = [:]
        for action in actions {
            guard let anim = data.anims[action.animName],
                  let png = try? Data(contentsOf: folder.appendingPathComponent("\(anim.sheet)-Anim.png")),
                  let sheet = PMDDecoder.cgImage(png) else { continue }
            // with what an outfit needs to move with it (the Park)
            let offsets = Self.offsetsFile(anim.sheet, folder: folder, key: key)
                .flatMap { try? Data(contentsOf: $0) }.flatMap(PMDDecoder.cgImage)
            let rows = (0..<8).compactMap { r -> SpriteAnimation? in
                guard var a = PMDDecoder.slice(sheet: sheet, anim: anim, row: r) else { return nil }
                PMDDecoder.dress(&a, anim: anim, row: r, offsets: offsets)
                return a
            }
            if rows.count == 8 { out[action] = rows }
        }
        guard out[.idle] != nil else { throw SpriteError.noIdle }
        return out
    }

    static func decode(folder: URL, key: Key? = nil, row: Int? = nil) throws -> SpriteSet {
        let xml = try Data(contentsOf: folder.appendingPathComponent("AnimData.xml"))
        let anim = try AnimData(xml: xml)
        var sheets: [String: Data] = [:], offsets: [String: Data] = [:]
        for name in PetAction.sheetNames {
            guard let sheet = anim.sheet(for: name) else { continue }
            if let d = try? Data(contentsOf: folder.appendingPathComponent("\(sheet)-Anim.png")) {
                sheets[sheet] = d
            }
            if row == nil, let f = offsetsFile(sheet, folder: folder, key: key), let d = try? Data(contentsOf: f) {
                offsets[sheet] = d
            }
        }
        return try PMDDecoder.decode(animData: xml, sheets: sheets, offsets: offsets, row: row)
    }

    private static func remoteFolder(_ key: Key) -> URL {
        let num = String(format: "%04d", key.dex)
        var u = remoteBase.appendingPathComponent(num)
        if key.shiny { u = u.appendingPathComponent("0000").appendingPathComponent("0001") }
        return u
    }

    /// Download AnimData.xml + the sheets we animate into the cache; returns the folder.
    @discardableResult
    private static func download(_ key: Key, session: URLSession) async throws -> URL {
        let remote = remoteFolder(key)
        let (xml, resp) = try await session.data(from: remote.appendingPathComponent("AnimData.xml"))
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.fileDoesNotExist) }
        let anim = try AnimData(xml: xml)
        let needed = Set(PetAction.sheetNames.compactMap { anim.sheet(for: $0) })
        var files: [String: Data] = [:]
        try await withThrowingTaskGroup(of: (String, Data?).self) { group in
            for sheet in needed {
                group.addTask {
                    let (d, r) = try await session.data(from: remote.appendingPathComponent("\(sheet)-Anim.png"))
                    return (sheet, (r as? HTTPURLResponse)?.statusCode == 200 ? d : nil)
                }
                // where the head and hands are in each frame (~1 KB; fine without)
                group.addTask {
                    let got = try? await session.data(from: remote.appendingPathComponent("\(sheet)-Offsets.png"))
                    let ok = (got?.1 as? HTTPURLResponse)?.statusCode == 200
                    return ("\(sheet)-Offsets", ok ? got?.0 : nil)
                }
            }
            for try await (sheet, d) in group { if let d { files[sheet] = d } }
        }
        guard let idleSheet = anim.sheet(for: "Idle"), files[idleSheet] != nil else { throw SpriteError.noIdle }
        // write to a temp folder, then move into place: a half download never looks complete
        let fm = FileManager.default
        let dest = cacheRoot.appendingPathComponent(folderName(key), isDirectory: true)
        let tmp = cacheRoot.appendingPathComponent(".tmp-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        for (sheet, d) in files {
            let name = sheet.hasSuffix("-Offsets") ? "\(sheet).png" : "\(sheet)-Anim.png"
            try d.write(to: tmp.appendingPathComponent(name))
        }
        try xml.write(to: tmp.appendingPathComponent("AnimData.xml"))
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: tmp, to: dest)
        return dest
    }

    /// Bytes used by downloaded sprites, and a way to drop them (Settings).
    nonisolated static func cacheSize() -> Int {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: cacheRoot, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let u as URL in e {
            total += (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }

    func clearCache() {
        memory.removeAll()
        recent.removeAll()
        try? FileManager.default.removeItem(at: Self.cacheRoot)
    }
}
