import Foundation

/// Protocol implemented by each concrete board adapter.
///
/// The adapter owns wire framing, protocol parsing, command encoding,
/// handshake sequencing, and orientation flip. The transport holds a
/// `BoardAdapter` value and calls `feed(bytes:)` on every raw chunk
/// received from the radio, then yields the resulting `[BoardEvent]`
/// into its `AsyncStream<BoardEvent>`.
///
/// ## Design rationale — value type + mutating
///
/// The framer accumulates partial frame bytes across calls (analogous to
/// `SquareOffFramer.buffer`). Making `feed` `mutating` lets concrete
/// adapters be structs (cheaply copied in test harnesses, no heap
/// allocation) while the transport holds `var adapter: SomeAdapter`.
///
/// ## Square Off mapping
///
/// `SquareOffAdapter.feed(bytes:)` executes:
/// ```
/// SquareOffFramer.append(data) → [SquareOffMessage]
/// SquareOffParser.event(from:) → SquareOffEvent
/// SquareOffEvent → BoardEvent:
///   .fieldUpdate(square:isLift:)  → .squareSensed(square:isLift:piece: nil)
///   .boardState(occupancy:)       → .occupancySnapshot(occupancy)
///   .newGameReady                 → .ready        ← handshake detail absorbed
///   .disconnected                 → .disconnected(error: nil)
///   .raw(msg)                     → .raw(msg.wireRepresentation as Data)
/// ```
public protocol BoardAdapter: Sendable {

    /// The board's capabilities.
    ///
    /// The transport (or session) reads this immediately after connecting to
    /// decide which event cases to expect and which kernel paths to activate.
    ///
    /// - Important: For most adapters this is fixed for the connection. A few
    ///   boards, however, only learn their exact variant *after* the first
    ///   frames arrive — notably `CertaboAdapter`, which adds `.pieceIdentity`
    ///   once an RFID board is detected and calibrated, and drops
    ///   `.perSquareLEDs` once a Spectrum RGB corner-grid is identified. For
    ///   those, re-read `capabilities` after the connect handshake (or whenever
    ///   the board's identity may have been established) rather than caching the
    ///   pre-detection value. Adapters whose capabilities are truly static
    ///   return the same set at every read.
    var capabilities: BoardCapabilities { get }

    /// How this board knows which piece stands on a square.
    ///
    /// Required, with no default, so a new adapter cannot compile without
    /// deciding. Consumers use it to decide how far to trust
    /// `BoardEvent.identitySnapshot` and `squareSensed(piece:)`; see
    /// ``PieceIdentitySource``. Like ``capabilities`` it may change after the
    /// handshake (Certabo), so read it again once the board is identified.
    var pieceIdentitySource: PieceIdentitySource { get }

    /// Minimum interval, in seconds, between consecutive physical writes to
    /// this board.
    ///
    /// The transport must serialize **all** outgoing adapter bytes through one
    /// pacing path — commands returned by ``encode(_:)``, handshake commands,
    /// and every value drained from ``takePendingResponses()`` — and leave at
    /// least this much time between write invocations. A value of zero means
    /// the adapter has no known pacing requirement.
    ///
    /// This is independent of ``handshakeCommands(isReconnect:)``'s
    /// `delayBefore`: the latter expresses a command-specific protocol delay
    /// (including initial link-settle time), while this property is a floor
    /// between any two writes. When both apply, the transport waits for the
    /// longer remaining delay.
    ///
    /// Chessnut Air-family firmware requires 200 ms between writes. That
    /// matters especially for stored-game import, where one incoming
    /// file-count frame queues three mandatory responses at once; draining the
    /// returned array synchronously can make the board drop later commands.
    var minimumWriteInterval: TimeInterval { get }

    /// Decode a raw data chunk and return the resulting semantic events.
    ///
    /// The adapter accumulates partial frames across calls and emits events
    /// only when a complete frame boundary is reached. Callers must invoke
    /// this serially (one call at a time) — concurrent calls are
    /// undefined behaviour for a `mutating` function on a value type.
    ///
    /// - Parameter bytes: Raw bytes as received from the BLE or USB-HID
    ///   transport. May be empty (safe to call with zero bytes).
    /// - Returns: Zero or more decoded events. An empty array means the
    ///   bytes were buffered but no complete frame was available yet.
    mutating func feed(bytes: Data) -> [BoardEvent]

    /// Encode a `BoardCommand` to its wire representation.
    ///
    /// Returns `nil` when the command is unsupported for this board
    /// (the transport silently skips it) — for example, `startSession`
    /// on a board that has no explicit session concept, or `custom(data)`
    /// whose adapter chooses not to forward.
    ///
    /// ## Chessnut Air mapping
    /// ```
    /// .startSession       → Data([0x21, 0x01, 0x00])   (enter realtime)
    /// .requestState       → Data([0x21, 0x01, 0x00])   (re-enter realtime → fresh frame)
    /// .indicateSquares    → 10-byte LED frame (see ChessnutAdapter)
    /// .executeMove(uci:)  → nil  (Air family is not motorised)
    /// .custom(data)       → data verbatim
    /// ```
    ///
    /// ## Square Off mapping
    /// ```
    /// .startSession       → "14#1*".data(using: .ascii)
    /// .requestState       → "30#R*".data(using: .ascii)
    /// .indicateSquares    → "25#<sq1>,<sq2>*".data(using: .ascii)
    /// .executeMove(uci:)  → nil (QUARANTINED: sendMove wire semantics are
    ///                       hardware-unverified and may auto-move on
    ///                       motorised models; see SquareOffAdapter)
    /// .custom(data)       → data verbatim
    /// ```
    func encode(_ command: BoardCommand) -> Data?

    /// The ordered handshake sequence the transport executes after a link
    /// is established.
    ///
    /// Returning the sequence (rather than executing it) keeps the adapter
    /// pure and testable — no live transport or timer is needed to assert
    /// the handshake steps and their inter-command gaps.
    ///
    /// - Parameter isReconnect: `true` when the link was restored after an
    ///   unexpected drop; `false` on the initial fresh connection.
    ///
    /// ## Chessnut Air mapping
    /// - First connect: `[(.startSession, delayBefore: 0)]`
    /// - Reconnect: `[(.startSession, delayBefore: 0.25)]`
    ///
    /// ## Square Off mapping
    /// - First connect:
    ///   `[(.startSession, 0.25), (.requestState, 0.15)]`
    ///   (0.25 s = hardware-proven link-settle; matches the shipped adapter)
    /// - Reconnect:
    ///   `[(.requestState, 0.25)]`
    func handshakeCommands(isReconnect: Bool) -> [(command: BoardCommand, delayBefore: TimeInterval)]

    /// Mandatory wire-level responses the adapter queued while parsing the most
    /// recent `feed(bytes:)` input — acknowledgements some board protocols
    /// require *out of band* from the semantic event stream.
    ///
    /// The transport MUST call this immediately after each `feed(bytes:)` and
    /// enqueue every returned value on the same serialized, paced writer used
    /// for normal commands. Draining is destructive: each queued response is
    /// returned exactly once.
    ///
    /// ## Why this exists (ChessUp)
    /// The ChessUp board **retransmits every `0xA3` move frame until the host
    /// writes a `0x21` ack** (and board-side promotions until a `0x23` ack).
    /// Leaving them unacked wedges the board and floods the notify pipe until
    /// the BLE link drops. Queuing the acks *in the adapter* (co-located with
    /// the frame parser that knows a `0xA3`/`0x97` just arrived) keeps that
    /// protocol detail out of every platform transport.
    ///
    /// ## Default
    /// Empty. Boards with no acknowledgement or response protocol inherit the
    /// default and need not implement it.
    mutating func takePendingResponses() -> [Data]

    /// Abandon any stored-game download in progress. Call when the user cancels
    /// the import or the transport's timeout fires, then drain
    /// ``takePendingResponses()`` and write the result to the board.
    ///
    /// ## Default
    /// No-op, for boards that have no ``BoardCapabilities/gameArchive``.
    mutating func cancelStoredGameImport()

    /// Discard everything tied to the link that just dropped: partial frames,
    /// debounce or vote history, the previous board state used for deltas, and
    /// queued responses. The next connection then decodes from a clean slate:
    /// its first state frame is read as a first frame, with no deltas against
    /// the old link. Adapters whose `.ready` marks the first state frame
    /// (Chessnut, Chessnut Move, Pegasus, Millennium, Certabo, ChessUp) emit
    /// `.ready` again on it. Square Off does not: its `.ready` answers
    /// `startSession`, which its reconnect handshake deliberately does not
    /// send, so a Square Off reconnect yields a snapshot and no `.ready`.
    ///
    /// **Transport contract:** call this when the link drops, before running
    /// ``handshakeCommands(isReconnect:)`` with `isReconnect: true`. A
    /// half-received frame from the old link would otherwise be spliced onto
    /// the first frame of the new one.
    ///
    /// Configuration the host set or the board reported about itself survives
    /// (for example Millennium's detected rotation, Certabo's calibration,
    /// rotation and detected board and LED type), so capabilities do not
    /// change across a reconnect.
    ///
    /// ## Default
    /// No-op, for adapters that keep no state between calls.
    mutating func resetFraming()
}

public extension BoardAdapter {
    /// Default: no adapter-specific pacing requirement.
    var minimumWriteInterval: TimeInterval { 0 }

    /// Default: no out-of-band responses. Only ack-based protocols override this.
    mutating func takePendingResponses() -> [Data] { [] }

    /// Default: no stored-game download to abandon.
    mutating func cancelStoredGameImport() {}

    /// Default: no per-link state to discard.
    mutating func resetFraming() {}
}
