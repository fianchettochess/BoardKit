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

private func at(_ sq: String, _ id: [Piece?]) -> Piece? {
    let s = Square(algebraic: sq)!
    return id[s.file * 8 + s.rank]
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
    var lastIdx = 0
    for (i, idx) in order.enumerated() {
        p[idx] = target[idx]; lastIdx = idx
        last = adapter.feed(bytes: wire(p, rotated: true))
        if i < order.count - 1 { #expect(!adapter.isRotated || p == nativeStart) }
    }
    #expect(adapter.isRotated)
    // The last piece placed, in board terms: its square and piece, exactly.
    let placedSquare = "\(Array("abcdefgh")[lastIdx % 8])\(8 - lastIdx / 8)"
    let reported = last.compactMap { e -> (String, Bool, Piece?)? in
        if case .squareSensed(let sq, let lift, let pc) = e { return (sq.algebraic, lift, pc) } else { return nil }
    }
    #expect(reported.count == 1, "completing frame reported \(reported)")
    #expect(reported.first?.0 == placedSquare)
    #expect(reported.first?.1 == false)
    #expect(reported.first?.2 == millenniumPieceByChar[nativeStart[lastIdx]])
    let id = last.compactMap { e -> [Piece?]? in
        if case .identitySnapshot(let x) = e { return x } else { return nil }
    }.first
    #expect(id.map { at("e1", $0) } == Piece(type: .king, color: .white))
    #expect(id.map { at("e8", $0) } == Piece(type: .king, color: .black))
}

/// LED frame on a rotated board lights the corners of the physical square
/// where the piece is, which the board reports at the reversed position.
@Test func ledCommandsLightThePhysicalSquareOnARotatedBoard() {
    for rotated in [false, true] {
        let adapter = MillenniumAdapter(isRotated: rotated)
        for sq in ["a1", "e2", "e4", "h8", "d7"] {
            let data = adapter.encode(.indicateSquares([sqr(sq)], style: .highlight))!
            let ascii = data.map { $0 & 0x7F }
            let lit = (0..<81).filter { ascii[3 + 2 * $0] != UInt8(ascii: "0") || ascii[4 + 2 * $0] != UInt8(ascii: "0") }
                .map { $0 + 1 }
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
