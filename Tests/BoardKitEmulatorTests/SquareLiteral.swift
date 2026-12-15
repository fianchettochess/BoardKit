import ChessCore

/// A typed square from an algebraic test literal ("e4"). Traps on a malformed
/// name, which is a typo in the test.
func sqr(_ name: String) -> Square {
    guard let square = Square(algebraic: name) else { preconditionFailure("not a square: \(name)") }
    return square
}
