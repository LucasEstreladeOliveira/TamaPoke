import Foundation

/// The engine's TPState as a plain Swift value. SwiftUI never sees the imported
/// C struct: its change tracking misreads imported C layouts and crashed the
/// home screen (TimelineView compares the values its content captures).
struct PetState: Equatable {
    var species: Int16 = -1
    var prevSpecies: Int16 = -1
    var shiny: Bool = false
    var isEgg: Bool = true
    var eggCracks: UInt8 = 0
    var eggRarity: UInt8 = 0
    var eggSpecies: Int16 = 0
    var eggShiny: Bool = false
    var fullness: UInt8 = 0
    var joy: UInt8 = 0
    var energy: UInt8 = 0
    var hygiene: UInt8 = 0
    var poops: UInt8 = 0
    var weight: UInt8 = 0
    var level: UInt16 = 0
    var ageMinutes: UInt32 = 0
    var careMistakes: UInt8 = 0
    var sleeping: Bool = false
    var eating: Bool = false
    var heart: Bool = false
    var evolving: Bool = false
    var evolveT: Float = 0
    var ceremony: UInt8 = 0
    var ceremonyT: Float = 0
    var mood: UInt8 = 0
    var wantEvolve: Bool = false
    var wantFarewell: Bool = false
    var canRunaway: Bool = false
    var awaitingStarter: Bool = false
    var atk: UInt16 = 0
    var def: UInt16 = 0
    var spe: UInt16 = 0
    var trAtk: UInt8 = 0
    var trDef: UInt8 = 0
    var trSpe: UInt8 = 0
    var bond: UInt8 = 0
    var streak: UInt16 = 0
    var bestStreak: UInt16 = 0
    var medals: UInt16 = 0
    var totalMedals: UInt16 = 0
    var newMedal: UInt16 = 0
    var showMedal: Bool = false
    var showMilestone: Bool = false
    var milestone: UInt16 = 0
    var berryKnown: Bool = false
    var favoriteBerry: UInt8 = 0
    var gameHi: UInt16 = 0
    var strHi: UInt16 = 0
    var registered: UInt16 = 0
    var nick = ""
    var visitor = false          // from the game save (TamaPoke Link)
    var genes: [Int] = [100, 100, 100]

    init() {}

    init(_ c: TPState) {
        species = c.species
        prevSpecies = c.prevSpecies
        shiny = c.shiny
        isEgg = c.isEgg
        eggCracks = c.eggCracks
        eggRarity = c.eggRarity
        eggSpecies = c.eggSpecies
        eggShiny = c.eggShiny
        fullness = c.fullness
        joy = c.joy
        energy = c.energy
        hygiene = c.hygiene
        poops = c.poops
        weight = c.weight
        level = c.level
        ageMinutes = c.ageMinutes
        careMistakes = c.careMistakes
        sleeping = c.sleeping
        eating = c.eating
        heart = c.heart
        evolving = c.evolving
        evolveT = c.evolveT
        ceremony = c.ceremony
        ceremonyT = c.ceremonyT
        mood = c.mood
        wantEvolve = c.wantEvolve
        wantFarewell = c.wantFarewell
        canRunaway = c.canRunaway
        awaitingStarter = c.awaitingStarter
        atk = c.atk
        def = c.def
        spe = c.spe
        trAtk = c.trAtk
        trDef = c.trDef
        trSpe = c.trSpe
        bond = c.bond
        streak = c.streak
        bestStreak = c.bestStreak
        medals = c.medals
        totalMedals = c.totalMedals
        newMedal = c.newMedal
        showMedal = c.showMedal
        showMilestone = c.showMilestone
        milestone = c.milestone
        berryKnown = c.berryKnown
        favoriteBerry = c.favoriteBerry
        gameHi = c.gameHi
        strHi = c.strHi
        registered = c.registered
        visitor = c.visitor
        genes = [Int(c.genes.0), Int(c.genes.1), Int(c.genes.2)]
        var c = c
        nick = withUnsafeBytes(of: &c.nick) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
    }
}
