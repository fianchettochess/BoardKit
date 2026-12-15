import Testing
import BoardKit
import ChessCore

/// Covers `ChessBoardGeometry` — the pure square-geometry helpers shared
/// between physical board sessions.
struct ChessBoardGeometryTests {

    // MARK: - File-major helpers
    //
    // Inline `file * 8 + rank` arithmetic is kept in these tests on purpose: it
    // is the independent oracle for the geometry under test, so it must not go
    // through the helpers it checks.

    /// Gates the file-major layout every adapter, emulator and kit snapshot
    /// shares. A silent swap to rank-major would mirror every board across the
    /// diagonal: moves would be read on the wrong squares. Literal anchors, not
    /// a round trip, so a consistent change to both directions still fails.
    @Test func fileMajorIndexLiteralAnchors() {
        #expect(ChessBoardGeometry.fileMajorIndex(Square(file: 0, rank: 0)) == 0)   // a1
        #expect(ChessBoardGeometry.fileMajorIndex(Square(file: 0, rank: 7)) == 7)   // a8
        #expect(ChessBoardGeometry.fileMajorIndex(Square(file: 1, rank: 0)) == 8)   // b1
        #expect(ChessBoardGeometry.fileMajorIndex(Square(file: 7, rank: 7)) == 63)  // h8
        #expect(ChessBoardGeometry.square(atFileMajor: 8) == Square(file: 1, rank: 0))
        #expect(ChessBoardGeometry.square(atFileMajor: -1) == nil)
        #expect(ChessBoardGeometry.square(atFileMajor: 64) == nil)
        for index in 0..<64 {
            let square = ChessBoardGeometry.square(atFileMajor: index)
            #expect(square.map(ChessBoardGeometry.fileMajorIndex) == index)
        }
    }

    /// Gates the rank-major `Position.board` to file-major conversion that every
    /// occupancy and identity snapshot is built from. A transposed or
    /// off-by-one conversion would report pieces on the wrong squares, so the
    /// app would show phantom mismatches or accept wrong boards as in sync.
    @Test func fileMajorPiecesOfInitialPosition() {
        let pieces = ChessBoardGeometry.fileMajorPieces(of: Position.initial())
        #expect(pieces.count == 64)
        // Ranks 1, 2, 7, 8 of every file occupied: index % 8 in {0, 1, 6, 7}.
        for index in 0..<64 {
            #expect((pieces[index] != nil) == [0, 1, 6, 7].contains(index % 8))
        }
        #expect(pieces[0]?.type == .rook)        // a1
        #expect(pieces[4 * 8]?.type == .king)    // e1
        #expect(pieces[4 * 8 + 7]?.type == .king) // e8
    }

    // MARK: - flippedSquare

    @Test func testFlippedSquareSwapsCorners() {
        #expect(ChessBoardGeometry.flippedSquare("a1") == "h8")
        #expect(ChessBoardGeometry.flippedSquare("h8") == "a1")
        #expect(ChessBoardGeometry.flippedSquare("a8") == "h1")
        #expect(ChessBoardGeometry.flippedSquare("h1") == "a8")
    }

    /// Gates: the typed flip a session applies to `squareSensed` squares and
    /// LED commands on a Black-side seat agrees with the string flip on every
    /// square. Breaks if the two drift (one mirrors instead of rotating).
    /// User loses: seated as Black, every move is read on the wrong squares.
    @Test func typedFlipMatchesStringFlipOnEverySquare() throws {
        for index in 0..<64 {
            let square = try #require(ChessBoardGeometry.square(atFileMajor: index))
            #expect(ChessBoardGeometry.flippedSquare(square).algebraic
                    == ChessBoardGeometry.flippedSquare(square.algebraic))
        }
    }

    @Test func testFlippedSquareReflectsCenter() {
        // The center 2x2 swaps as e4↔d5, e5↔d4, etc.
        #expect(ChessBoardGeometry.flippedSquare("e4") == "d5")
        #expect(ChessBoardGeometry.flippedSquare("d5") == "e4")
        #expect(ChessBoardGeometry.flippedSquare("e5") == "d4")
        #expect(ChessBoardGeometry.flippedSquare("d4") == "e5")
    }

    @Test func testFlippedSquareIsItsOwnInverse() throws {
        // Property check: applying flip twice returns the original.
        for file in 0..<8 {
            for rank in 0..<8 {
                let f = Character(UnicodeScalar(Int(Character("a").asciiValue!) + file)!)
                let r = Character(UnicodeScalar(Int(Character("1").asciiValue!) + rank)!)
                let original = "\(f)\(r)"
                let flipped = try #require(ChessBoardGeometry.flippedSquare(original),
                                            "flippedSquare returned nil for \(original)")
                let back = try #require(ChessBoardGeometry.flippedSquare(flipped),
                                         "flippedSquare returned nil for \(flipped)")
                #expect(back == original, "flip(flip(\(original))) should equal \(original)")
            }
        }
    }

    @Test func testFlippedSquareReturnsNilForMalformedInput() {
        #expect(ChessBoardGeometry.flippedSquare("") == nil)
        #expect(ChessBoardGeometry.flippedSquare("a") == nil)
        #expect(ChessBoardGeometry.flippedSquare("a9") == nil)
        #expect(ChessBoardGeometry.flippedSquare("i1") == nil)
        #expect(ChessBoardGeometry.flippedSquare("e44") == nil)
    }

    /// "e0", "!4" and "14" each put an ASCII scalar below "a" or "1" into an
    /// unsigned subtraction, which traps rather than returning nil.
    @Test func testBoardOccupancyIndexRejectsMalformedWithoutTrapping() {
        for bad in ["e0", "14", "!4", "e9", "z4", "", "e", "e44", "E4"] {
            #expect(ChessBoardGeometry.boardOccupancyIndex(for: bad) == nil, "\(bad)")
        }
        #expect(ChessBoardGeometry.boardOccupancyIndex(for: "e4") == 35)
    }
}
