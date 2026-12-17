import Foundation
import ChessCore

/// Pure square-geometry helpers for physical chess board integration.
///
/// Board reports occupancy in FILE-MAJOR order (a1=0, a2=1, …, a8=7, b1=8, …,
/// h8=63) while `Position.board` is rank-major — these helpers own that
/// mapping plus the 180° orientation flip so sessions sharing this type can't drift.
public enum ChessBoardGeometry {

    /// Apply a 180° board rotation to a square name. a1 ↔ h8, e4 ↔ d5, etc.
    /// Used by the `orientationFlipped` path so events arriving in the
    /// physical board's frame can be translated into the consumer's frame.
    /// Returns nil for malformed input (the caller falls back to the
    /// original string so we never silently substitute a wrong square).
    public static func flippedSquare(_ square: String) -> String? {
        let chars = Array(square)
        guard chars.count == 2,
              let fileScalar = chars[0].asciiValue,
              let rankScalar = chars[1].asciiValue,
              let aScalar = Character("a").asciiValue,
              let oneScalar = Character("1").asciiValue else { return nil }
        let file = Int(fileScalar) - Int(aScalar)
        let rank = Int(rankScalar) - Int(oneScalar)
        guard (0..<8).contains(file), (0..<8).contains(rank) else { return nil }
        let flippedFile = Character(UnicodeScalar(UInt8(Int(aScalar) + 7 - file)))
        let flippedRank = Character(UnicodeScalar(UInt8(Int(oneScalar) + 7 - rank)))
        return "\(flippedFile)\(flippedRank)"
    }

    /// Apply a 180° board rotation to a square. a1 ↔ h8, e4 ↔ d5, etc. The
    /// typed form of `flippedSquare(_: String)`, for `BoardEvent.squareSensed`
    /// and `BoardCommand.indicateSquares`.
    public static func flippedSquare(_ square: Square) -> Square {
        Square(file: 7 - square.file, rank: 7 - square.rank)
    }

    /// Convert a square like "e4" to the board's file-major occupancy index
    /// (a1=0, a2=1, …, a8=7, b1=8, … h8=63). Nil for malformed input.
    public static func boardOccupancyIndex(for square: String) -> Int? {
        // `Square(algebraic:)` accepts any Unicode digit as a rank, so keep the
        // ASCII-only guard here.
        guard square.allSatisfy(\.isASCII),
              let parsed = Square(algebraic: square) else { return nil }
        return fileMajorIndex(parsed)
    }

    /// File-major occupancy index of a square (a1=0, a2=1, …, a8=7, b1=8, … h8=63).
    /// The single owner of `file * 8 + rank`; `square` must be on the board.
    public static func fileMajorIndex(_ square: Square) -> Int {
        square.file * 8 + square.rank
    }

    /// Inverse of `fileMajorIndex(_:)`. Nil outside 0..<64.
    public static func square(atFileMajor index: Int) -> Square? {
        guard (0..<64).contains(index) else { return nil }
        return Square(file: index / 8, rank: index % 8)
    }

    /// `position`'s pieces in the board's file-major order (a1=0…h8=63), the
    /// layout `BoardEvent` snapshots use. `Position.board` itself is rank-major.
    public static func fileMajorPieces(of position: Position) -> [Piece?] {
        (0..<64).map { index in
            square(atFileMajor: index).flatMap { position[$0] }
        }
    }

    /// `position`'s occupancy in the board's file-major order (a1=0…h8=63).
    public static func fileMajorOccupancy(of position: Position) -> [Bool] {
        fileMajorPieces(of: position).map { $0 != nil }
    }

    /// Square names (a1..h8) whose occupancy disagrees between the expected
    /// `position` and the board's reported file-major `boardOccupancy`.
    /// Empty for a malformed snapshot.
    public static func mismatchedSquares(position: Position, boardOccupancy: [Bool]) -> [String] {
        guard boardOccupancy.count == 64 else { return [] }
        let files = Array("abcdefgh")
        let pieces = fileMajorPieces(of: position)
        var out: [String] = []
        for index in 0..<64 where (pieces[index] != nil) != boardOccupancy[index] {
            out.append("\(files[index / 8])\(index % 8 + 1)")
        }
        return out
    }
}
