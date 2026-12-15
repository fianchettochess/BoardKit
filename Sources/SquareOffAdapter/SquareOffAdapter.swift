import Foundation
import ChessCore
import BoardKit

// ── Square Off board adapter ──────────────────────────────────────────────────
//
// Covers Square Off Pro, Kingdom Set (GKS), and Gen-1 motorised boards.
//
// HARDWARE STATUS: field-verified against physical Square Off Pro and GKS
// hardware, and shipped in production iOS and Android clients. executeMove
// quarantined (motor semantics unverified); all other BoardAdapter methods are
// production-grade.
//
// Sources:
//   Protocol reverse-engineered from captured BLE traffic and field testing on
//   physical Square Off Pro and Kingdom Set boards. No third-party driver
//   consulted (first-party reverse engineering only).

extension BoardCapabilities {
    /// Capabilities exposed by the Square Off adapter.
    ///
    /// Square Off boards are occupancy-only — no piece identity — with
    /// per-square LEDs. The GKS / Gen-1 variants are motorised, but
    /// `.motorised` is not declared while `executeMove` stays quarantined
    /// pending hardware verification of the motor command's semantics.
    public static let squareOff: BoardCapabilities = [
        .occupancySensing, .perSquareLEDs, .moveIndication
    ]
}

/// BLE discovery and connection identity for Square Off boards.
///
/// A transport scans on ``advertisedService`` (a proprietary marker service the
/// boards broadcast in the scan response) or on ``nordicUART``, then opens the
/// data channel on the Nordic UART Service: write commands to ``nusRX``,
/// subscribe to ``nusTX`` for board frames.
public enum SquareOffGATT {
    /// Proprietary marker service, broadcast in the scan response. It appears
    /// in advertising data only and exposes no characteristics.
    public static let advertisedService = "D804B643-6CE7-4E81-9F8A-CE0F699085EB"
    /// Nordic UART Service — the data channel.
    public static let nordicUART = "6e400001-b5a3-f393-e0a9-e50e24dcca9e"
    /// Host→board write characteristic.
    public static let nusRX      = "6e400002-b5a3-f393-e0a9-e50e24dcca9e"
    /// Board→host notify characteristic.
    public static let nusTX      = "6e400003-b5a3-f393-e0a9-e50e24dcca9e"

    /// Whether `name` looks like a Square Off board.
    ///
    /// Case-insensitive substring match on "square": boards have shipped
    /// advertising as both "Square Off" and "Squareoff". The name is
    /// user-renameable, so this is a hint — scan by service UUID.
    public static func isSquareOff(name: String) -> Bool {
        name.range(of: "square", options: .caseInsensitive) != nil
    }
}

/// `BoardAdapter` implementation for the Square Off Pro (and compatible GKS / Gen-1)
/// family of boards.
///
/// ## Protocol mapping
///
/// **feed(bytes:)** runs incoming raw bytes through `SquareOffFramer` → `SquareOffParser`
/// → `SquareOffEvent` → `BoardEvent`:
///   - `.fieldUpdate(square:isLift:)` → `.squareSensed(square:isLift:piece: nil)`
///   - `.boardState(occupancy:)` → `.occupancySnapshot(occupancy)`
///   - `.newGameReady` → `.ready`  (handshake detail absorbed; never leaks to session)
///   - `.disconnected` → `.disconnected(error: nil)`
///   - `.raw(_)` → `.raw(msg.wireRepresentation.data(using: .utf8) ?? Data())`
///
/// **encode(_ command:)** maps `BoardCommand` → `SquareOffCommand` wire bytes:
///   - `.startSession` → `SquareOffCommand.startNewGame` ("14#1*")
///   - `.requestState` → `SquareOffCommand.requestBoardState` ("30#R*")
///   - `.indicateSquares(squares, style:)` → `SquareOffCommand.setLeds(squares:)` ("25#<sq>*")
///     (style is ignored — Square Off supports only on/off LEDs)
///   - `.executeMove(uci:)` → **nil** with a quarantine warning. The `sendMove` ("0#<uci>*")
///     and `sendMoveWithComma` ("24#<from>,<to>*") commands are reverse-engineered
///     with unknown semantics. Their wire effect on motorised Square Off GKS units
///     has not been hardware-verified. Returning nil causes the transport to silently
///     skip the command, preventing an inadvertent motor trigger during app development.
///     Remove this guard only after physical-board verification confirms safe behavior.
///   - `.custom(data)` → `data` verbatim
///
/// **handshakeCommands(isReconnect:)** encodes the safe reconnect rule:
///   - First connect:  `[(.startSession, 250ms), (.requestState, 150ms)]`
///     (the 250ms is the hardware-proven link-settle delay the shipping
///     clients use; do not "optimize" it away)
///   - Reconnect:      `[(.requestState, 250ms)]`  (NO startNewGame — board state preserved)
///
/// ## Capabilities
///
/// Square Off boards are occupancy-only (no piece identity). All models support
/// per-square LEDs and move indication. The GKS / original motorised variant
/// supports auto-move, but `executeMove` is kept nil-returning until hardware
/// verification is complete.
public struct SquareOffAdapter: BoardAdapter {

    public var capabilities: BoardCapabilities { .squareOff }

    /// Occupancy only: field updates carry no piece.
    public var pieceIdentitySource: PieceIdentitySource { .none }

    private var framer = SquareOffFramer()

    public init() {}

    public mutating func feed(bytes: Data) -> [BoardEvent] {
        let messages = framer.append(bytes)
        return messages.compactMap { msg -> BoardEvent? in
            let event = SquareOffParser.event(from: msg)
            switch event {
            case .fieldUpdate(let square, let isLift):
                // The parser yields only on-board squares.
                guard let typed = Square(algebraic: square) else { return .raw(Data(msg.wireRepresentation.utf8)) }
                return .squareSensed(square: typed, isLift: isLift, piece: nil)
            case .boardState(let occupancy):
                return .occupancySnapshot(occupancy)
            case .newGameReady:
                // Absorbed into the handshake — surfaces as .ready so the session
                // knows the board has completed its initialisation sequence.
                return .ready
            case .disconnected:
                return .disconnected(error: nil)
            case .raw(let raw):
                return .raw(Data((raw.wireRepresentation).utf8))
            }
        }
    }

    public func encode(_ command: BoardCommand) -> Data? {
        switch command {
        case .startSession:
            return SquareOffCommand.startNewGame.data
        case .requestState:
            return SquareOffCommand.requestBoardState.data
        case .indicateSquares(let squares, _):
            // style is advisory — Square Off only supports on/off per-square LEDs.
            return SquareOffCommand.setLeds(squares: squares.map(\.algebraic)).data
        case .executeMove:
            // QUARANTINE: sendMove ("0#<uci>*") and sendMoveWithComma ("24#<from>,<to>*")
            // are reverse-engineered wire commands with unknown hardware semantics.
            // They may trigger the auto-move motor on motorised GKS / Pro models,
            // causing an unexpected physical board-state change during a game.
            // Sessions currently use setLeds for outbound move indication (confirmed
            // LED effect only). Returning nil causes the transport to silently skip
            // this command until hardware-verified behavior is documented.
            return nil
        case .requestStoredGames:
            // Square Off has no on-device game archive.
            return nil
        case .custom(let data):
            return data
        }
    }

    /// Drop any half-received `…*` message from the old link, so it is not
    /// spliced onto the first message of the new one (losing that snapshot).
    public mutating func resetFraming() {
        framer.reset()
    }

    public func handshakeCommands(isReconnect: Bool) -> [(command: BoardCommand, delayBefore: TimeInterval)] {
        if isReconnect {
            // Mid-game reconnect: request the current board state ONLY so the session
            // can reconcile the occupancy snapshot. Do not send startSession (startNewGame)
            // — the board would reset its game state, disrupting the in-progress game.
            // Hardware-verified safe reconnect rule.
            return [(.requestState, 0.25)] // 250ms
        } else {
            // Fresh connection: 250ms link-settle before startSession (the
            // hardware-verified delay the shipping iOS and Android clients wait
            // before their init handshake), then 150ms before requestBoardState so
            // the board has time to process the new-game command (matching the
            // field-tested clients).
            return [
                (.startSession, 0.25), // 250ms
                (.requestState, 0.15), // 150ms
            ]
        }
    }
}
