// Millennium 180° rotation, at byte level (Fianchetto-hdip.7).
//
// Gates: a board whose cable end is the other way round reports every frame
// reversed. If the adapter decodes any frame of a rotated game in the wrong
// orientation, or manufactures lift/place events when it first learns the
// orientation, the recorded game diverges from the board and the player has to
// set up the pieces in the native orientation to get a right game.

import Testing
import Foundation
import ChessCore
@testable import MillenniumAdapter
import BoardKit

private let nativeStart = Array("rnbqkbnrpppppppp................................PPPPPPPPRNBQKBNR".utf8)

/// Payload index of an algebraic square in the NATIVE orientation (a8 = 0).
private func k(_ sq: String) -> Int {
    let s = Square(algebraic: sq)!
    return (7 - s.rank) * 8 + s.file
}

private func wire(_ payload: [UInt8], rotated: Bool) -> Data {
    millenniumBuildFrame([UInt8(ascii: "s")] + (rotated ? Array(payload.reversed()) : payload))
}

/// 1.e4 e5 2.Nf3 as native-orientation payloads, start first.
private func openingPayloads() -> [[UInt8]] {
    var p = nativeStart
    var out = [p]
    func move(_ from: String, _ to: String) {
        p[k(to)] = p[k(from)]; p[k(from)] = UInt8(ascii: "."); out.append(p)
    }
    move("e2", "e4"); move("e7", "e5"); move("g1", "f3")
    return out
}

private struct Seen { var moves: [String] = []; var lastIdentity: [Piece?] = [] }

/// Feed frames; collapse each frame's lift/place events to "from-to" for a
/// single-piece move and record the last identity snapshot.
private func play(_ adapter: inout MillenniumAdapter, _ frames: [Data]) -> Seen {
    var seen = Seen()
    for f in frames {
        let events = adapter.feed(bytes: f)
        var lifted: [String] = [], placed: [String] = []
        for e in events {
            switch e {
            case .identitySnapshot(let id): seen.lastIdentity = id
            case .squareSensed(let sq, let isLift, _): if isLift { lifted.append(sq) } else { placed.append(sq) }
            default: break
            }
        }
        if lifted.count == 1, placed.count == 1 { seen.moves.append(lifted[0] + placed[0]) }
        else if !(lifted.isEmpty && placed.isEmpty) { seen.moves.append("?\(lifted)\(placed)") }
    }
    return seen
}

private func at(_ sq: String, _ id: [Piece?]) -> Piece? {
    let s = Square(algebraic: sq)!
    return id[s.file * 8 + s.rank]
}

@Test(arguments: [false, true])
func openingDecodesIdenticallyInBothOrientations(rotated: Bool) {
    var adapter = MillenniumAdapter()
    let frames = openingPayloads().map { wire($0, rotated: rotated) }
    // Start frame alone emits no moves; the three later frames each one move.
    let seen = play(&adapter, frames)
    #expect(adapter.isRotated == rotated)
    #expect(seen.moves == ["e2e4", "e7e5", "g1f3"], "\(seen.moves)")
    #expect(at("e4", seen.lastIdentity) == Piece(type: .pawn, color: .white))
    #expect(at("e5", seen.lastIdentity) == Piece(type: .pawn, color: .black))
    #expect(at("f3", seen.lastIdentity) == Piece(type: .knight, color: .white))
    #expect(at("g1", seen.lastIdentity) == nil)
    #expect(at("e1", seen.lastIdentity) == Piece(type: .king, color: .white))
}

/// Pieces placed one at a time on a rotated board: frames before the full start
/// position cannot be recognised as rotated. Learning the orientation on the
/// completing frame must report only that frame's real change (the last piece
/// placed), not a flip of every square.
@Test func rotatedSetupReportsOnlyTheRealChangeWhenOrientationIsLearned() {
    let target = nativeStart
    var order = Array(0..<64).filter { target[$0] != UInt8(ascii: ".") }
    var rng = SetupRNG(seed: 7)
    order.shuffle(using: &rng)   // out-of-order setup
    var p = [UInt8](repeating: UInt8(ascii: "."), count: 64)
    var adapter = MillenniumAdapter()
    var last: [BoardEvent] = []
    for (i, idx) in order.enumerated() {
        p[idx] = target[idx]
        last = adapter.feed(bytes: wire(p, rotated: true))
        if i < order.count - 1 { #expect(!adapter.isRotated || p == nativeStart) }
    }
    #expect(adapter.isRotated)
    let squares = last.compactMap { e -> String? in
        if case .squareSensed(let sq, _, _) = e { return sq } else { return nil }
    }
    #expect(squares.count == 1, "completing frame reported \(squares)")
    let id = last.compactMap { e -> [Piece?]? in
        if case .identitySnapshot(let x) = e { return x } else { return nil }
    }.first
    #expect(id.map { at("e1", $0) } == Piece(type: .king, color: .white))
    #expect(id.map { at("e8", $0) } == Piece(type: .king, color: .black))
}

/// Link drops mid-game on a rotated board; a new adapter built with the old
/// orientation, then the state frame, must keep decoding the game correctly.
@Test func reconnectMidGameKeepsOrientation() {
    var first = MillenniumAdapter()
    let payloads = openingPayloads()
    _ = play(&first, payloads[0...2].map { wire($0, rotated: true) })
    #expect(first.isRotated)

    // resetFraming (same adapter) keeps orientation.
    first.resetFraming()
    #expect(first.isRotated)

    var fresh = MillenniumAdapter(isRotated: first.isRotated)
    let seen = play(&fresh, [wire(payloads[2], rotated: true), wire(payloads[3], rotated: true)])
    #expect(seen.moves == ["g1f3"], "\(seen.moves)")
    #expect(at("e5", seen.lastIdentity) == Piece(type: .pawn, color: .black))
    #expect(at("e4", seen.lastIdentity) == Piece(type: .pawn, color: .white))
}

/// LED frame on a rotated board lights the corners of the physical square
/// where the piece is, which the board reports at the reversed position.
@Test func ledCommandsLightThePhysicalSquareOnARotatedBoard() {
    for rotated in [false, true] {
        let adapter = MillenniumAdapter(isRotated: rotated)
        for sq in ["a1", "e2", "e4", "h8", "d7"] {
            let data = adapter.encode(.indicateSquares([sq], style: .highlight))!
            let ascii = data.map { $0 & 0x7F }
            let lit = (0..<81).filter { ascii[3 + 2 * $0] != UInt8(ascii: "0") || ascii[4 + 2 * $0] != UInt8(ascii: "0") }
                .map { $0 + 1 }
            let s = Square(algebraic: sq)!
            let logical = millenniumSquareToCornerLEDs(file: s.file, rank: s.rank + 1)
            let expected = rotated ? logical.map { 82 - $0 } : logical
            #expect(Set(lit) == Set(expected), "\(sq) rotated=\(rotated)")
            // Physical consistency: the lit corners are those of the square the
            // board reports this piece on (payload index reversed when rotated).
            let reportedK = rotated ? 63 - k(sq) : k(sq)
            let file = reportedK % 8, rankRow = reportedK / 8      // row 0 = rank 8
            let physical = millenniumSquareToCornerLEDs(file: file, rank: 8 - rankRow)
            #expect(Set(lit) == Set(physical), "\(sq) rotated=\(rotated) physical")
        }
    }
}

private struct SetupRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1 }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}
