// IDENTITY-BOARD WIRE CORPUS — adapter-level BLE wire verification for Chessnut Air / Move.
//
// Verifies that identity-board adapters decode 20-byte BLE notifications cleanly:
// - Coalesced captures emit lifts before places (Fianchetto-0yp / 5771084).
// - Mid-frame disconnect + `resetFraming()` decodes the reconnect snapshot intact and re-arms `.ready`.
// - Every identity-noise stream ends with the adapter's `identitySnapshot` matching the physical board mirror.
//
// Session-level kernel survival tests (`OccupancyMoveInference`, `BoardExecutionGate`, `BoardIdentityCheck`)
// live alongside those session-policy kernels in FianchettoKit (`FianchettoBoards`).

import Testing
import Foundation
import ChessCore
import BoardKit
import ChessnutAdapter
import BoardKitTestSupport
import BoardKitEmulator

private enum IdentityWire: String, CaseIterable, Sendable {
    case chessnutAir, chessnutMove

    func makeLink() -> any IdentityLink {
        switch self {
        case .chessnutAir: return Link(personality: ChessnutPersonality(), adapter: ChessnutAdapter()) { a, d in
            a.feed(bytes: d, from: .boardState)
        }
        case .chessnutMove: return Link(personality: ChessnutMovePersonality(), adapter: ChessnutMoveAdapter()) { a, d in
            a.feed(bytes: d, from: .boardState)
        }
        }
    }
}

private protocol IdentityLink {
    mutating func scan(_ events: [BoardEvent], cutAfterFirstChunk: Bool) -> [BoardEvent]
    mutating func reconnect() -> [BoardEvent]
    var mirror: [Piece?] { get }
}

private struct Link<P: BoardPersonality, A: BoardAdapter>: IdentityLink {
    var personality: P
    var adapter: A
    let deliver: (inout A, Data) -> [BoardEvent]

    init(personality: P, adapter: A, deliver: @escaping (inout A, Data) -> [BoardEvent]) {
        self.personality = personality
        self.adapter = adapter
        self.deliver = deliver
    }

    var mirror: [Piece?] {
        if let move = personality as? ChessnutMovePersonality { return move.identityMirror }
        if let air = personality as? ChessnutPersonality { return air.identityMirror }
        return []
    }

    mutating func scan(_ events: [BoardEvent], cutAfterFirstChunk: Bool) -> [BoardEvent] {
        let frames = events.count == 1 ? personality.frames(for: events[0]) : personality.coalescedFrames(for: events)
        var out: [BoardEvent] = []
        for frame in frames where frame.characteristicUUID == ChessnutGATT.boardStateChar {
            for (index, chunk) in notifications(frame.data).enumerated() {
                if cutAfterFirstChunk && index > 0 { return out }
                out += deliver(&adapter, chunk)
            }
        }
        return out
    }

    mutating func reconnect() -> [BoardEvent] {
        adapter.resetFraming()
        var out: [BoardEvent] = []
        for action in personality.handleHostWrite(Data([0x21, 0x01, 0x00])) {
            if case .notify(let frame) = action, frame.characteristicUUID == ChessnutGATT.boardStateChar {
                for chunk in notifications(frame.data) { out += deliver(&adapter, chunk) }
            }
        }
        return out
    }
}

private func notifications(_ data: Data) -> [Data] {
    stride(from: 0, to: data.count, by: 20).map { data.subdata(in: $0..<min($0 + 20, data.count)) }
}

private func scans(_ events: [ChaosMoveEvent]) -> [[BoardEvent]] {
    var groups: [[BoardEvent]] = []
    for event in events {
        let sensed = BoardEvent.squareSensed(square: sqr(event.square), isLift: event.isLift, piece: event.piece)
        if event.sameScanAsPrevious, !groups.isEmpty { groups[groups.count - 1].append(sensed) } else { groups.append([sensed]) }
    }
    return groups
}

private struct WireRun {
    let lastIdentity: [Piece?]?
    let mirror: [Piece?]
    let perScanLiftsBeforePlaces: Bool
    let reconnectDecodedCleanly: Bool?
}

private func runOverWire(_ wire: IdentityWire, corpusCase: CorpusCase, events: [ChaosMoveEvent],
                         dropDuringScan: Int? = nil) -> WireRun {
    var link = wire.makeLink()
    _ = link.scan([.identitySnapshot(corpusCase.context.identityBefore)], cutAfterFirstChunk: false)
    var lastIdentity: [Piece?]?
    var liftsBeforePlaces = true
    var reconnectClean: Bool?
    for (index, scan) in scans(events).enumerated() {
        let emitted: [BoardEvent]
        if index == dropDuringScan {
            _ = link.scan(scan, cutAfterFirstChunk: true)
            emitted = link.reconnect()
            let snapshots = emitted.compactMap { event -> [Piece?]? in
                if case .identitySnapshot(let identity) = event { return identity }
                return nil
            }
            reconnectClean = snapshots == [link.mirror]
                && emitted.contains { if case .ready = $0 { return true }; return false }
        } else {
            emitted = link.scan(scan, cutAfterFirstChunk: false)
        }
        var sawPlace = false
        for event in emitted {
            switch event {
            case .identitySnapshot(let identity):
                lastIdentity = identity
            case .squareSensed(_, let isLift, _):
                if isLift && sawPlace { liftsBeforePlaces = false }
                if !isLift { sawPlace = true }
            default:
                break
            }
        }
    }
    return WireRun(
        lastIdentity: lastIdentity,
        mirror: link.mirror,
        perScanLiftsBeforePlaces: liftsBeforePlaces,
        reconnectDecodedCleanly: reconnectClean
    )
}

private struct WireCorpusCase: Sendable, CustomTestStringConvertible {
    let wire: IdentityWire
    let gameSeed: UInt64
    var testDescription: String { "\(wire.rawValue) game \(gameSeed)" }
}

private let wireCorpus = IdentityWire.allCases.flatMap { wire in
    [UInt64(21), 22, 23].map { WireCorpusCase(wire: wire, gameSeed: $0) }
}

@Test(arguments: wireCorpus)
private func identityNoiseStreamsDecodeLiftsBeforePlacesAndMatchMirror(_ c: WireCorpusCase) async throws {
    let cases = try await generateGameCases(seed: c.gameSeed, maxPlies: 40)
    let engine = ChaosEngine(profile: .identityNoise)
    var rng = SeededRNG(seed: c.gameSeed &* 0xB32_57)
    var drawn: [ChaosPatternID: Int] = [:]
    for corpusCase in cases {
        let perturbation = engine.perturb(corpusCase.context, rng: &rng)
        for pattern in perturbation.appliedPatterns { drawn[pattern, default: 0] += 1 }
        let run = runOverWire(c.wire, corpusCase: corpusCase, events: perturbation.events)
        #expect(run.perScanLiftsBeforePlaces, "\(corpusCase.uci) violated lifts-before-places")
        #expect(run.lastIdentity == run.mirror, "\(corpusCase.uci) final identity diverged from mirror")
    }
    #expect(drawn[.ghostNeighbor, default: 0] >= 3, "ghost neighbours drawn: \(drawn)")
    #expect(drawn[.coalescedCapture, default: 0] >= 1, "coalesced captures drawn: \(drawn)")
}

@Test(arguments: IdentityWire.allCases)
private func midFrameDisconnectDecodesTheReconnectCleanly(_ wire: IdentityWire) async throws {
    let cases = try await generateGameCases(seed: 31, maxPlies: 24)
    let engine = ChaosEngine(profile: .identityNoise)
    var rng = SeededRNG(seed: 0xD15C)
    for corpusCase in cases {
        let perturbation = engine.perturb(corpusCase.context, rng: &rng)
        let scanCount = scans(perturbation.events).count
        let run = runOverWire(wire, corpusCase: corpusCase, events: perturbation.events,
                              dropDuringScan: rng.int(in: 0...(scanCount - 1)))
        #expect(run.reconnectDecodedCleanly == true, "\(corpusCase.uci) \(perturbation.appliedPatterns)")
    }
}

private func forcedCase(uci: String, fen: String, _ configure: (inout ChaosProfile) -> Void) async throws
    -> (CorpusCase, ChaosPerturbation) {
    let position = try #require(Position(fen: fen))
    let move = try #require(UCIParser.uciToMove(uci, in: MoveGenerator.legalMoves(for: position)))
    let sim = SimulatedBoard(position: position, capabilities: [.occupancySensing, .pieceIdentity])
    let context = ChaosMoveContext(move: move, positionBefore: position, cleanEvents: try await sim.executeMove(uci: uci))
    var profile = ChaosProfile.clean
    configure(&profile)
    var rng = SeededRNG(seed: 1)
    let perturbation = ChaosEngine(profile: profile).perturb(context, rng: &rng)
    return (CorpusCase(uci: uci, move: move, positionBefore: position, context: context), perturbation)
}

@Test func coalescedCaptureEmitsLiftsBeforePlacesOverWire() async throws {
    let (corpusCase, perturbation) = try await forcedCase(
        uci: "e4d5", fen: "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
    ) { $0.coalescedCaptureProbability = 1 }
    #expect(perturbation.appliedPatterns == [.coalescedCapture])
    #expect(scans(perturbation.events).count == 1)
    for wire in IdentityWire.allCases {
        var link = wire.makeLink()
        _ = link.scan([.identitySnapshot(corpusCase.context.identityBefore)], cutAfterFirstChunk: false)
        let emitted = link.scan(scans(perturbation.events)[0], cutAfterFirstChunk: false)
        let sensed = sensedTuples(emitted)
        #expect(sensed.contains(where: { $0.square == "e4" && $0.isLift }))
        #expect(sensed.contains(where: { $0.square == "d5" && $0.isLift }))
        #expect(sensed.contains(where: { $0.square == "d5" && !$0.isLift }))
        let lastLift = sensed.lastIndex(where: \.isLift) ?? -1
        let firstPlace = sensed.firstIndex(where: { !$0.isLift }) ?? sensed.count
        #expect(lastLift < firstPlace)
    }
}
