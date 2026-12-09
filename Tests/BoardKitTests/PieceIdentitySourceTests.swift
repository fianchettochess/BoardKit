// PieceIdentitySource — every adapter declares how its board knows pieces.
//
// Gates: a consumer (FianchettoKit's EBoardIdentityTrust) derives how far to
// trust a board's piece reports from this value. A wrong declaration, such as
// treating a firmware-tracked Millennium as sensed, would let drifted piece
// characters be taken as proof and corrupt a recorded e-board game. The
// protocol requirement has no default, so a new adapter cannot compile without
// declaring; this table pins each current choice.

import Testing
import Foundation
import BoardKit
import ChessnutAdapter
import SquareOffAdapter
import MillenniumAdapter
import PegasusAdapter
import ChessUpAdapter
import CertaboAdapter

private func source<A: BoardAdapter>(_ adapter: A) -> PieceIdentitySource {
    adapter.pieceIdentitySource
}

@Test func everyAdapterDeclaresItsPieceIdentitySource() {
    let table: [(name: String, source: PieceIdentitySource)] = [
        ("ChessnutAdapter", source(ChessnutAdapter())),
        ("ChessnutMoveAdapter", source(ChessnutMoveAdapter())),
        ("MillenniumAdapter", source(MillenniumAdapter())),
        ("SquareOffAdapter", source(SquareOffAdapter())),
        ("ChessUpAdapter", source(ChessUpAdapter())),
        ("PegasusAdapter", source(PegasusAdapter())),
        ("CertaboAdapter (before detection)", source(CertaboAdapter())),
    ]
    let expected: [String: PieceIdentitySource] = [
        "ChessnutAdapter": .sensed,
        "ChessnutMoveAdapter": .sensed,
        "MillenniumAdapter": .firmwareTracked,
        "SquareOffAdapter": .none,
        "ChessUpAdapter": .firmwareTracked,
        "PegasusAdapter": .none,
        "CertaboAdapter (before detection)": .none,
    ]
    for row in table {
        #expect(row.source == expected[row.name], "\(row.name)")
    }
    #expect(table.count == expected.count)
}

/// Certabo's source follows its capability: sensed only once an RFID board is
/// detected and calibrated; Spectrum RGB stays `.none`.
@Test func certaboSourceFollowsCalibration() {
    var tags = [CertaboTagID](repeating: .zero, count: 64)
    tags[0] = CertaboTagID(3, 0, 84, 252, 153)
    let frame = (":" + tags.flatMap { [$0.b0, $0.b1, $0.b2, $0.b3, $0.b4].map { "\($0)" } }
        .joined(separator: " ") + " \r\n").data(using: .ascii)!

    var calibrated = CertaboAdapter(calibration: CertaboCalibration.learn(from: [tags]))
    #expect(calibrated.pieceIdentitySource == .none)
    _ = calibrated.feed(bytes: frame)
    #expect(calibrated.pieceIdentitySource == .sensed)

    var rgb = CertaboAdapter()
    _ = rgb.feed(bytes: "D\r\n".data(using: .ascii)!)
    #expect(rgb.pieceIdentitySource == .none)
}

/// Declaring `.pieceIdentity` (events carry a piece) must come with a source
/// other than `.none`. The reverse need not hold: ChessUp's board model is
/// firmware-tracked but not surfaced, so it declares no `.pieceIdentity`.
@Test func pieceIdentityCapabilityImpliesASource() {
    func check<A: BoardAdapter>(_ a: A) {
        if a.capabilities.contains(.pieceIdentity) {
            #expect(a.pieceIdentitySource != .none, "\(A.self)")
        }
    }
    check(ChessnutAdapter()); check(ChessnutMoveAdapter()); check(MillenniumAdapter())
    check(SquareOffAdapter()); check(ChessUpAdapter()); check(PegasusAdapter())
    check(CertaboAdapter())
}
