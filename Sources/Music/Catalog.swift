package struct Instrument: Decodable, Hashable, Identifiable, Sendable {
    package enum Family: String, Decodable, Sendable {
        case keyboards = "Keyboards"
        case basses = "Basses"
        case synths = "Synths"
        case mallets = "Mallets & bells"
        case strings = "Strings"
        case woodwinds = "Woodwinds"
        case kits = "Drum kits"
        case percussion = "Percussion"
        case plucked = "Guitars & plucked"
        case brass = "Brass"
        case voices = "Voices"
    }
    package let id: String
    package let index: Int
    package let name: String
    package let family: Family
    let gm: Int
    package let range, hits: [Int]?
    /// The bank sound it plays, not always its own.
    let samples: String?
    package var isKit: Bool { family == .kits }
    package var pitched: Bool { range != nil }
    package var hasSamples: Bool { samples != nil }
    package var percussionKeys: [Int] { isKit ? Catalog.kit.map(\.key) : hits ?? [] }
    package var typicalKey: Int { percussionKeys.first ?? (family == .basses ? 36 : 60) }
}

package enum Catalog {
    struct Drum: Decodable {
        let key: Int
        let name: String
    }
    private struct Inventory: Decodable {
        let items: [Instrument]
        let kit: [Drum]
        let standardHit: [Int: Int]
    }
    private static let source: Inventory = Assets.decode("Instruments.json")
    package static let instruments = source.items
    package static let byID = Dictionary(uniqueKeysWithValues: instruments.map { ($0.id, $0) })
    package static let families = instruments.reduce(into: [Instrument.Family]()) { list, item in
        if !list.contains(item.family) { list.append(item.family) }
    }
    /// The keys every drum kit plays, in the order the piano roll shows them.
    static let kit = source.kit
    package static let kick = 36
    static let snare = 38
    package static func name(_ pitch: Int) -> String {
        kit.first { $0.key == pitch }?.name ?? Pitch.name(pitch)
    }
    package static func standard(_ pitch: Int) -> Int { source.standardHit[pitch] ?? pitch }
}
