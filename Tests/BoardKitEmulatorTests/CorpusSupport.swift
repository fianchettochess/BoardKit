// Shared helpers for the emulator + chaos test suites: seeded random-game
// corpus generation.

import Foundation
import ChessCore
import BoardKit
import BoardKitTestSupport
import BoardKitEmulator

// MARK: - Corpus generation

/// One (move, position, context) case from a seeded random game.
struct CorpusCase {
    let uci: String
    let move: Move
    let positionBefore: Position
    let context: ChaosMoveContext
}

/// Play a seeded legal-random game and return a corpus case per ply.
/// Deterministic: same seed → same game.
func generateGameCases(seed: UInt64, maxPlies: Int) async throws -> [CorpusCase] {
    var rng = SeededRNG(seed: seed)
    var position = Position.initial()
    var cases: [CorpusCase] = []
    for _ in 0..<maxPlies {
        let legal = MoveGenerator.legalMoves(for: position)
        guard !legal.isEmpty else { break }
        let move = legal[Int(rng.next() % UInt64(legal.count))]
        let sim = SimulatedBoard(position: position, capabilities: [.occupancySensing, .pieceIdentity])
        let cleanEvents = try await sim.executeMove(uci: move.uci)
        let context = ChaosMoveContext(move: move, positionBefore: position, cleanEvents: cleanEvents)
        cases.append(CorpusCase(uci: move.uci, move: move, positionBefore: position, context: context))
        position = await sim.position
    }
    return cases
}

// MARK: - Small shared helpers

/// File-major index (a1=0…h8=63) for an algebraic square.
func fileMajorIndex(_ square: String) -> Int? {
    ChessBoardGeometry.boardOccupancyIndex(for: square)
}

/// Extract (square, isLift, piece) tuples from a BoardEvent list.
func sensedTuples(_ events: [BoardEvent]) -> [(square: String, isLift: Bool, piece: Piece?)] {
    events.compactMap {
        if case .squareSensed(let square, let isLift, let piece) = $0 {
            return (square.algebraic, isLift, piece)
        }
        return nil
    }
}
