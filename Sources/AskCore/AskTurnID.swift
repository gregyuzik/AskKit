import CryptoKit
import Foundation

/// The id a turn is known by where its file holds none of its own: one worked
/// out from what it was asked and when, the same in every copy of the turn, on
/// every read and in every process.
///
/// Files written before turns were saved with their ids hold none, and an
/// earlier build that saves a chat again drops the ones it doesn't know. A
/// chat can be on disk twice (`AskThreadEntry.merging`), so two copies of it
/// can each lack the ids, or one of them can: given a new id at each read, a
/// turn both hold would be two turns in the joined chat.
///
/// **What an id is made from never changes.** A copy read by one build of
/// AskKit is joined with a copy a later one reads, and the two have to give a
/// turn the same id.
nonisolated enum AskTurnID {
    /// The id of the turn asked `question` at `askedAt`: its date is to the
    /// fraction of a second, so no other turn has both. A turn with no date
    /// has only its words to go by, `text` being its prose.
    ///
    /// A hash, and not Swift's `Hasher`, which is seeded anew in every process
    /// (`Hashable`).
    static func derived(question: String, askedAt: Date?, text: String) -> UUID {
        var name = Data(question.utf8)
        // The question's end, then which of the two follows it.
        name.append(0)
        if let askedAt {
            name.append(1)
            let bits = askedAt.timeIntervalSinceReferenceDate.bitPattern
            for shift in stride(from: 56, through: 0, by: -8) {
                name.append(UInt8(truncatingIfNeeded: bits >> UInt64(shift)))
            }
        } else {
            name.append(0)
            name.append(contentsOf: text.utf8)
        }
        return named(name)
    }

    /// The id for the next turn that would have had `id`: what tells apart
    /// two turns of one file with the same words and the same date, or none,
    /// the same way in every copy of the file.
    static func following(_ id: UUID) -> UUID {
        let uuid = id.uuid
        return named(Data([
            uuid.0, uuid.1, uuid.2, uuid.3, uuid.4, uuid.5, uuid.6, uuid.7,
            uuid.8, uuid.9, uuid.10, uuid.11, uuid.12, uuid.13, uuid.14, uuid.15
        ]))
    }

    /// A UUID made from a hash of `name`: version 8, which RFC 9562 leaves to
    /// whoever makes one, so it is never a random one (version 4).
    private static func named(_ name: Data) -> UUID {
        var bytes = Array(SHA256.hash(data: name).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x80
        bytes[8] = bytes[8] & 0x3F | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

nonisolated extension AskThreadEntry {
    /// The id this turn has in a copy that holds none of its own.
    var derivedID: UUID {
        AskTurnID.derived(question: question, askedAt: askedAt, text: text)
    }

    /// Whether `other`, from another copy of the chat, is this turn: the one
    /// rule every join of two copies goes by.
    ///
    /// **By id.** Where one copy lost its ids, or never had any, the turn's id
    /// there is the one its question and its date give (`derivedID`), which
    /// this copy's give too.
    ///
    /// A turn's question and date are fixed as it is asked, so two entries
    /// that differ on either aren't one turn, whatever their ids say. Only a
    /// damaged file has such a pair, and joined by the id alone, one of the
    /// two turns would go.
    func isSameTurn(as other: Self) -> Bool {
        guard question == other.question else { return false }
        if let askedAt, let otherAskedAt = other.askedAt, askedAt != otherAskedAt { return false }
        return id == other.id || id == other.derivedID || derivedID == other.id
    }

    /// `turns`, each with an id no other of them has.
    ///
    /// An id names one turn on the screen and in every copy of the chat, so
    /// one that several turns of a file hold names none of them. Each of those
    /// gets the id it would have with none written (`derivedID`), which a
    /// sound copy of the same chat still knows it by; left with the shared id,
    /// the first could be taken for the turn that id belongs to. Turns with
    /// the same words and the same date, or none, are told apart by their
    /// order.
    static func withDistinctIDs(_ turns: [Self]) -> [Self] {
        let holders = Dictionary(turns.map { ($0.id, 1) }, uniquingKeysWith: +)
        guard holders.count < turns.count else { return turns }
        var taken = Set(holders.filter { $0.value == 1 }.keys)
        return turns.map { turn in
            guard holders[turn.id] != 1 else { return turn }
            var turn = turn
            turn.id = turn.derivedID
            while !taken.insert(turn.id).inserted { turn.id = AskTurnID.following(turn.id) }
            return turn
        }
    }
}
