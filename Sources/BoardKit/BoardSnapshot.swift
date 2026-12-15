import Foundation
import ChessCore

/// One full-board sensor reading, in the board's file-major order
/// (a1=0, a2=1, …, a8=7, b1=8, …, h8=63; see ``ChessBoardGeometry``).
///
/// A reading either senses occupancy only (Square Off, DGT Pegasus, Certabo
/// without calibration, Tabutronic Sentio) or senses piece identity (Chessnut,
/// Millennium, calibrated Certabo). An identity reading may still hold squares
/// that are occupied by a piece it cannot name, such as a Certabo tag missing
/// from the calibration; those squares are *unknown*. Every occupied square of
/// an occupancy reading is unknown in the same sense.
public struct BoardSnapshot: Equatable, Sendable {

    /// Occupancy per square, file-major.
    public private(set) var occupancy: [Bool]

    /// Piece per square, file-major. `nil` for an empty square and for an
    /// occupied square whose piece is unknown.
    public private(set) var pieces: [Piece?]

    /// Whether this reading came from a board that names pieces.
    public let sensesIdentity: Bool

    /// An occupancy-only reading. `occupancy` must hold 64 file-major squares.
    public init(occupancy: [Bool]) {
        precondition(occupancy.count == 64, "BoardSnapshot needs 64 squares")
        self.occupancy = occupancy
        self.pieces = Array(repeating: nil, count: 64)
        self.sensesIdentity = false
    }

    /// An identity reading. `identity` must hold 64 file-major squares; a
    /// square in `unknown` is occupied by a piece the board cannot name, and
    /// any piece given for it is dropped.
    public init(identity: [Piece?], unknown: Set<Square> = []) {
        precondition(identity.count == 64, "BoardSnapshot needs 64 squares")
        var pieces = identity
        var occupancy = identity.map { $0 != nil }
        for square in unknown where square.isValid {
            let index = ChessBoardGeometry.fileMajorIndex(square)
            pieces[index] = nil
            occupancy[index] = true
        }
        self.pieces = pieces
        self.occupancy = occupancy
        self.sensesIdentity = true
    }

    /// Whether `square` holds a piece. `square` must be on the board
    /// (`square.isValid`); an off-board square traps.
    public func isOccupied(_ square: Square) -> Bool {
        occupancy[ChessBoardGeometry.fileMajorIndex(square)]
    }

    /// The piece on `square`; `nil` when it is empty or its piece is unknown.
    /// `square` must be on the board (`square.isValid`); an off-board square traps.
    public func piece(at square: Square) -> Piece? {
        pieces[ChessBoardGeometry.fileMajorIndex(square)]
    }

    /// Whether `square` is occupied by a piece this reading cannot name.
    /// `square` must be on the board (`square.isValid`); an off-board square traps.
    public func isUnknown(_ square: Square) -> Bool {
        isUnknown(atFileMajor: ChessBoardGeometry.fileMajorIndex(square))
    }

    /// Mark one square occupied or empty, its piece unknown. For a board that
    /// reports single-square changes between full readings. `square` must be
    /// on the board (`square.isValid`); an off-board square traps.
    public mutating func setOccupied(_ square: Square, _ occupied: Bool) {
        let index = ChessBoardGeometry.fileMajorIndex(square)
        occupancy[index] = occupied
        pieces[index] = nil
    }

    /// The event that reports this reading: an identity snapshot when every
    /// occupied square is named, otherwise an occupancy snapshot, since `nil`
    /// in an identity snapshot means empty and would read an unknown piece as
    /// lifted.
    public var event: BoardEvent {
        if sensesIdentity, !(0..<64).contains(where: isUnknown(atFileMajor:)) {
            return .identitySnapshot(pieces)
        }
        return .occupancySnapshot(occupancy)
    }

    private func isUnknown(atFileMajor index: Int) -> Bool {
        occupancy[index] && pieces[index] == nil
    }

    /// The `squareSensed` events that turn `previous` into `current`: every
    /// lift, then every place, each in file-major order.
    ///
    /// Lifts come first because that is how a hand moves pieces: a capture
    /// that lands inside one reading reads lift, lift, place instead of the
    /// mover arriving before it left (Fianchetto-0yp). An occupied square
    /// whose piece changed is a lift of the old piece and a place of the new
    /// one (a capture faster than the scan). Where either reading cannot name
    /// the piece, only a change of occupancy is reported, with no piece.
    public static func deltas(from previous: BoardSnapshot, to current: BoardSnapshot) -> [BoardEvent] {
        var lifts: [BoardEvent] = []
        var places: [BoardEvent] = []
        for index in 0..<64 {
            guard let square = ChessBoardGeometry.square(atFileMajor: index) else { continue }
            if previous.isUnknown(atFileMajor: index) || current.isUnknown(atFileMajor: index) {
                let was = previous.occupancy[index]
                guard was != current.occupancy[index] else { continue }
                if was {
                    lifts.append(.squareSensed(square: square, isLift: true, piece: nil))
                } else {
                    places.append(.squareSensed(square: square, isLift: false, piece: nil))
                }
                continue
            }
            guard previous.pieces[index] != current.pieces[index] else { continue }
            if let lifted = previous.pieces[index] {
                lifts.append(.squareSensed(square: square, isLift: true, piece: lifted))
            }
            if let placed = current.pieces[index] {
                places.append(.squareSensed(square: square, isLift: false, piece: placed))
            }
        }
        return lifts + places
    }
}

/// The snapshot-diff tail every full-state adapter shares: it keeps the
/// previous reading, turns each new one into events, and re-arms `.ready`.
///
/// For each reading ``update(to:)`` returns, in order: the reading's own
/// snapshot event (``BoardSnapshot/event``), its ``BoardSnapshot/deltas(from:to:)``
/// against the previous reading, and `.ready` if it is the first reading since
/// the tracker was made or ``reset()``.
public struct SnapshotTracker: Sendable {

    /// The last reading passed to ``update(to:)``, as amended by
    /// ``replacePrevious(_:)``. `nil` before the first reading.
    public private(set) var previous: BoardSnapshot?

    public init() {}

    /// Report `snapshot`: its snapshot event, its deltas, and `.ready` on the
    /// first reading.
    public mutating func update(to snapshot: BoardSnapshot) -> [BoardEvent] {
        var events: [BoardEvent] = [snapshot.event]
        if let previous {
            events += BoardSnapshot.deltas(from: previous, to: snapshot)
        }
        let isFirst = previous == nil
        previous = snapshot
        if isFirst { events.append(.ready) }
        return events
    }

    /// Replace the previous reading without reporting anything, for an adapter
    /// that learns the last reading was decoded wrongly or that has reported a
    /// change on its own. Ignored before the first reading, so it never
    /// consumes `.ready`.
    public mutating func replacePrevious(_ snapshot: BoardSnapshot) {
        guard previous != nil else { return }
        previous = snapshot
    }

    /// Forget the previous reading: the next one reports no deltas and `.ready`.
    /// Call it from the adapter's `resetFraming()`.
    public mutating func reset() {
        previous = nil
    }
}
