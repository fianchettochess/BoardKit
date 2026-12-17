# Changelog

All notable changes to BoardKit are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
BoardKit is pre-1.0: **under `0.x` the minor is the breaking position**, so
`0.7.0 → 0.8.0` may break source compatibility and `0.5.1 → 0.5.2` may not.
Depend on it with `.upToNextMinor(from:)` rather than `from:` — SwiftPM does not
special-case `0.x`, so `from: "0.8.0"` spans `0.8.0 ..< 1.0.0` and would accept a
breaking `0.9.0`.

Published tags are never moved or re-cut.

> **0.6.0 and earlier cannot be resolved from a URL by anyone.** If you are on
> one of those versions, the 0.7.0 entry below is the one to read.

## [Unreleased]

## [0.22.0] — 2026-12-17

Breaking: moved the 9 session-policy kernels out of `BoardKit` into `FianchettoBoards`
(`FianchettoKit`), leaving `BoardKit` as the pure board seam, adapter codecs,
`BoardSnapshot`/`SnapshotTracker`, `ChessBoardGeometry`, test support, and emulator
(`Fianchetto-vqg62`).

### Added

- `ChessBoardGeometry.fileMajorOccupancy(of:)` returning a 64-element file-major
  occupancy array for a `Position`.

### Removed

- Moved to `FianchettoBoards` (same type names, re-exported by `FianchettoKit`):
  `BoardCorrectionPlanner`, `BoardDiffResolver`, `BoardExecutionGate`,
  `BoardIdentityCheck`, `BoardReconnectPolicy`, `BoardSyncGate`,
  `BoardTakebackDetector`, `OccupancyMoveInference`, and `SquareToggleMonitor`.

## [0.21.0] — 2026-12-15

Breaking: `BoardEvent.squareSensed` and `BoardCommand.indicateSquares` carry
ChessCore `Square` values instead of algebraic `String`s, and BoardKit now
requires ChessCore 0.18 (`0.18.0 ..< 0.19.0`). See the migration note under
Changed.

### Added

- `BoardSnapshot` (one full-board reading, occupancy or identity, with squares
  whose piece is unknown) and `SnapshotTracker`, the snapshot-diff tail every
  full-state adapter now shares: it keeps the previous reading, emits the
  reading's snapshot event, its `squareSensed` deltas and `.ready` on the first
  reading after `reset()`. `BoardSnapshot.deltas(from:to:)` is the one ordering
  rule: every lift, then every place, each in file-major order.
- `ChessBoardGeometry.flippedSquare(_: Square) -> Square`, the typed 180°
  flip for event and LED squares.

- `ChessBoardGeometry.fileMajorIndex(_:)`, `ChessBoardGeometry.square(atFileMajor:)`
  and `ChessBoardGeometry.fileMajorPieces(of:)`: the single owner of the
  file-major layout (`file * 8 + rank`, a1=0 … h8=63). Adapters, emulator
  personalities and kernels now use them instead of inline arithmetic.

- New conformances: `BoardSnapshot` is `Equatable` and `Sendable`, and
  `SnapshotTracker` is `Sendable`.

### Changed

- `GameDriver` (BoardKitEmulator) now skips a `ChaosMoveEvent` whose `square`
  does not parse as an algebraic square, instead of passing it on. A
  `ChaosMoveEvent` still carries its square as a `String`.
- **Breaking — MIGRATION:** `BoardEvent.squareSensed(square:isLift:piece:)`
  now carries `square: Square`, and `BoardCommand.indicateSquares(_:style:)`
  takes `[Square]`. Neither type is `Codable`, so no stored format changes.
  The change is mechanical:
  - Matching an event: the bound square is already a `Square`; drop any
    `Square(algebraic:)` conversion. The kernels still take strings, so pass
    `square.algebraic` to `OccupancyMoveInference.handle(square:isLift:)`,
    `BoardExecutionGate.feed(square:isLift:)` and similar.
  - Building an event: `.squareSensed(square: Square(algebraic: "e4")!, …)`
    or a `Square` you already hold.
  - LEDs: `.indicateSquares([move.from, move.to], style:)` instead of
    `.indicateSquares([move.from.algebraic, move.to.algebraic], style:)`.
  - Orientation: `ChessBoardGeometry.flippedSquare(square)` has a typed
    overload that never returns `nil`.
  A `BoardAdapter` conformer outside BoardKit updates its `encode(_:)`
  `.indicateSquares` arm (`squares.map(\.algebraic)` keeps a string encoder).
  - String interpolation or `String(describing:)` of a bound `Square` now
    yields `Square(file:…, rank:…)`, not `e4`. Use `.algebraic` wherever the
    text is shown, logged, compared or used as a key; this compiles unchanged
    and so is easy to miss.
- **Behaviour — DGT Pegasus and Certabo delta order:** a board dump (Pegasus)
  or voted frame (Certabo) that holds several changes now reports every lift
  before any place, as Chessnut and Millennium already did (Fianchetto-0yp).
  Both previously reported squares in file order, so 2.Bd3 read as d3 placed
  before f1 lifted. Single-square changes (Pegasus field updates) are
  unchanged.
- **Behaviour — Certabo calibration switch:** setting or clearing
  `calibration` between frames no longer drops the next frame's deltas. The
  first frame after the switch is diffed against the last frame by occupancy,
  so a piece moved across the switch is reported (a lift of a calibrated piece
  names it; a place has no piece) and an
  unchanged board reports nothing. Previously the first calibrated frame
  reported nothing, and the first uncalibrated frame after a calibrated run
  diffed against the last uncalibrated frame, however old.
- Chessnut (Air family and Move), Millennium, DGT Pegasus and Certabo derive
  their deltas, snapshot event and first-frame `.ready` from `SnapshotTracker`
  instead of their own copies. Chessnut and Millennium output is unchanged.
- `swift-docc-plugin` is no longer a manifest dependency, so it is no longer
  resolved by consumers. The docs workflow appends it to a throwaway checkout
  and builds every target listed in `.spi.yml`.

## [0.20.1] — 2026-12-14

### Fixed

- `CertaboAdapter`: the resync buffer is bounded on a `:`-prefixed stream that
  never sends a line feed. The guard looked for the first `:`, found it at
  index 0 and removed nothing, so such a stream grew without limit. It now keeps
  only a trailing candidate starting at a later `:` that fits the 4096-byte
  budget, and otherwise drops the buffer (Fianchetto-fi00h).

## [0.20.0] — 2026-12-09

Breaking only for a `BoardAdapter` conformer outside BoardKit, which must now
declare `pieceIdentitySource`; see Added.

### Added

- `PieceIdentitySource` (`.sensed`, `.firmwareTracked`, `.none`) and a required
  `BoardAdapter.pieceIdentitySource`, with no default, so a new adapter cannot
  compile without declaring how its board knows pieces. Declared: Chessnut Air
  family and Move `.sensed`; Millennium and ChessUp `.firmwareTracked`
  (unverified on hardware); Square Off and Pegasus `.none`; Certabo `.sensed`
  once an RFID board is detected and calibrated, else `.none`.

### Fixed

- Millennium: when a 180°-rotated start position teaches the adapter the board's
  orientation, the completing frame now reports only the piece just placed. It
  previously re-read the prior frame in the old orientation and reported a lift
  or place on every occupied square.

## [0.19.0] — 2026-11-13

### Changed

- **Breaking:** `BoardEvent.battery(percent:)` is now
  `battery(percent:isCharging:)`. Update event matches and constructors for the
  optional charging state: Chessnut classic and Move report it; `nil` means the
  board or protocol does not report it. Battery percentages are unchanged.

## [0.18.1] — 2026-11-07

### Changed

- Requires ChessCore `.upToNextMinor(from: "0.17.0")` (was 0.16.x), so BoardKit
  resolves together with ChessCore 0.17.0. No BoardKit API or behaviour change.

## [0.18.0] — 2026-11-07

Breaking only for a `BoardAdapter` conformer outside BoardKit whose own
`resetFraming()` is not public; see Changed.

### Added

- `ChessnutNotificationEndpoint` names the Chessnut notify characteristics
  (`boardState`, `commandResponse`, `file`) for both adapters.
  `ChessnutAdapter.NotificationEndpoint` is now a typealias for it, so
  `String(describing:)` of the type reads `ChessnutNotificationEndpoint`.
- `ChessnutMoveAdapter.feed(bytes:from:)` and
  `ChessnutMoveAdapter.NotificationEndpoint`.
- `SquareOffAdapter.resetFraming()` and `CertaboAdapter.resetFraming()`.
  Certabo keeps its calibration, rotation and detected board and LED type.
- `CertaboCalibration` is `Codable` and `Equatable`. The stored form is
  versioned JSON (`persistedFormatVersion` 1: tags as five bytes, pieces as FEN
  letters) and does not depend on ChessCore's `Piece` coding; decoding refuses
  an unknown version, a malformed entry or a duplicated tag. `entries` lists
  every learned tag (`CertaboCalibration.Entry`) in tag-byte order.
- `CertaboCalibration.learnReporting(from:standardStart:)` returns a
  `LearnReport`: the calibration with the tags it could not use, `collisions`
  (`TagCollision`: one tag voted on several squares) and `unusableSquares`
  (tags with three or more zero bytes), and `isClean`.
- `SquareToggleMonitor` (with `Thresholds`): per-square toggle counts over a
  caller-supplied clock, the time-dependent part of a flicker filter for
  occupancy-only boards. `isFlickering` / `flickeringSquares` flag a square
  toggling `flickerToggles` times (default 4) within `window` (default 1 s);
  `isSettled(_:for:at:)` says a destination has been quiet long enough to
  commit; `totalToggles` feeds an "unreliable square" notice. Pure value, no
  `Date`; `BoardEvent` is unchanged.
- Test support: `ChaosPatternID.ghostNeighbor` and `.coalescedCapture`, the
  `ChaosProfile.identityNoise` preset (CLI `identitynoise`) with its
  `ghostNeighborProbability` and `coalescedCaptureProbability`,
  `ChaosMoveEvent.sameScanAsPrevious` and
  `ChaosMoveContext.alternateDestinations`. New `ChaosProfile` init parameters
  default to zero, and the existing presets draw exactly the streams they did.
- Emulator: `ChessnutMovePersonality` (`boardkit-emulator chessnutmove`) — the
  Move's 38-byte board frames, battery and 139-byte piece-status replies,
  4-colour LEDs and auto-move.

### Changed

- Both Chessnut framers trust a header only when its opcode is one the boards
  send and its length fits that opcode; anything else drops one byte and
  rescans. A corrupt byte no longer misaligns every later frame until
  reconnect, and the framing buffer stays shorter than the longest real frame
  (139 bytes). Skipped bytes still arrive as one `.raw` per run.
  - Unknown opcodes are no longer framed by their length byte, and `0x41`
    frames other than the Move's battery (`41 03 0C`) and piece-status
    (`41 89 0B`) replies are skipped rather than passed on as `.raw` frames.
  - Board-state frames are accepted from 34 to 42 bytes. The upper bound is a
    deliberate narrowing of the earlier "34 bytes or more" with no reference
    or capture behind it: a board model that sends a longer board frame now
    decodes nothing.
  - The owner's Chessnut Go capture decodes exactly as in 0.17.1.
- `ChessnutMoveAdapter` keeps a framing buffer per notify characteristic when
  fed through `feed(bytes:from:)`, so a fragmented 139-byte piece-status reply
  no longer swallows board frames. `feed(bytes:)` is
  `feed(bytes:from: .boardState)`: one buffer, as before, until a transport
  routes each characteristic through `feed(bytes:from:)`.
- `CertaboCalibration.learn(from:standardStart:)` leaves out a tag voted on
  squares expecting different pieces, instead of keeping whichever came last,
  and leaves out tags that can never identify a piece. A noisy read during
  calibration now reads as unknown rather than as the wrong piece.
- `BoardAdapter.resetFraming()` is a protocol requirement with a no-op default,
  so a generic transport reaches each adapter's own reset. Transports call it on
  every link drop, before the reconnect handshake; the Chessnut, Pegasus,
  Millennium and ChessUp implementations now satisfy the requirement.
  `ReplayTransport` resets its adapter on a scripted `.disconnected`, so a
  replay script that disconnects mid-frame now decodes differently.
  - An external conformer that declares its own `resetFraming()` must make it
    as visible as the type (`public` on a public type), or it no longer
    compiles.

## [0.17.1] — 2026-11-05

### Fixed

- `BoardDiffResolver` offers only histories in which every move leaves a
  changed square and lands on a changed square or captures. A history that
  wanders off the physical change is no longer offered, and no longer uses up
  the match limit ahead of a credible one. A `maxDepth` or `limit` of zero
  returns nothing.
- `OccupancyMoveInference` keeps both earlier origins when a third piece is
  lifted during a capture, instead of overwriting the second lift, and does not
  read such a sequence as castling.

## [0.17.0] — 2026-11-02

### Changed

- Requires ChessCore 0.16.0 or a later 0.16 patch. ChessCore 0.16.0 reads more
  PGN move text, keeps note lines inside their record, and drops an en-passant
  target on an occupied square, which can change a FEN-derived key.

## [0.16.0] — 2026-11-02

### Changed

- Requires ChessCore 0.15.0 or a later 0.15 patch. ChessCore now treats kings
  and same-colored bishops as a dead position, which can change `gameState`.

### Fixed

- Release documentation matches the tags, and CI checks that each release tag
  has a changelog entry.

## [0.15.0] — 2026-11-01

### Changed

- Requires ChessCore 0.14.0 or a later 0.14 patch.

## [0.14.0] — 2026-10-31

### Changed

- Requires ChessCore 0.13.1 or a later 0.13 patch.

## [0.13.0] — 2026-10-31

Breaking for consumers because the ChessCore range moves to `0.12.0 ..< 0.13.0`.
BoardKit's own API changes are additive.

### Added

- `BoardAdapter.cancelStoredGameImport()`, a no-op by default, implemented by
  Chessnut, plus `ChessnutAdapter.maxFileSnapshots` and `abandonedFileCount`.
- `MillenniumAdapter(isRotated:)`, so a reconnect keeps the board's orientation.
- `BoardPersonality.coalescedFrames(for:)` for the emulator.

### Changed

- Malformed Square Off frames (bad square, suffix or occupancy) parse as `.raw`.
- Chessnut's first frame with an invalid nibble emits `.raw` only, and `.ready`
  waits for a valid one. A board that always sends one never becomes ready.
- `takePendingResponses` ends a stored-game listing with the upload-mode exit,
  and a switch back to realtime requests a fresh listing.

### Fixed

- A runaway Chessnut transfer keeps its partial game, marks it incomplete and
  finishes progress, and one corrupt archived frame no longer ends the game.
- A late `BE` or archive frame after a cancel no longer reads as live board state
  on the file endpoint.
- Certabo squares with an unknown tag report as occupied, so they no longer read
  as vacated on every frame.

## [0.12.1] — 2026-10-29

### Fixed

- Chessnut and Millennium identity deltas now report a piece replaced between
  frames as a lift and a place. All lifts precede all places in a frame, so a
  capture completed within one frame can be recognized instead of leaving the
  moving piece apparently in hand.

## [0.12.0] — 2026-10-24

### Added

- `BoardIdentityCheck` checks inferred moves and diff resolutions against sensed
  piece identities, helping identity boards reject occupancy matches involving
  the wrong piece.

## [0.11.0] — 2026-10-24

### Added

- Chessnut stored-game import exposes download progress.

### Fixed

- Repeated file-end notifications no longer duplicate archived games, and
  notification framing is independent for the live and file endpoints.

## [0.10.1] — 2026-09-19

### Fixed

- Disambiguated occupancy-string construction for Swift 6.4; the resulting
  strings are unchanged.

## [0.10.0] — 2026-09-03

Breaking for consumers, though BoardKit's own API is unchanged: this release
changes which ChessCore a consumer receives, from 0.10.x to 0.11.x. Under `0.x`
the minor is the breaking position, so this is 0.10.0 rather than 0.9.1 — a
consumer resolving BoardKit 0.9.x cannot also resolve ChessCore 0.11.0, and
finds that out as a resolution failure rather than a compile error.

### Changed

- **ChessCore range moved to `0.11.0 ..< 0.12.0`.** ChessCore 0.11.0 is phase 2
  of the `PieceColor`/`PieceType` serialization migration: the ENCODER now
  writes the bare string form (`"white"`, `"knight"`) that `persistenceKey`
  documents, instead of the keyed form synthesized `Codable` produced
  (`{"white":{}}`). The decoder has accepted both since 0.10.3 and still does,
  so blobs written before it still load; only newly-written blobs change shape.

  BoardKit itself neither encodes nor decodes a `PieceColor` or `PieceType`
  through `Codable` — its codecs are the SquareOff wire format, which carries
  occupancy bits rather than piece identities — so nothing here changes
  behaviour. The bump exists because BoardKit's range was the binding
  constraint stopping its consumers from adopting 0.11.0 at all.

## [0.9.0] — 2026-08-21

### Changed

- Requires ChessCore `0.10.0 ..< 0.11.0`, including its UCI parser fix for
  fields that run to the end of a line. This dependency-range change is
  breaking for consumers requiring a different ChessCore minor version.

## [0.8.0] — 2026-08-02

Breaking for consumers, though BoardKit's own API is unchanged: this release
changes which ChessCore a consumer receives, from a pinned 0.8.0 to 0.9.x, and
ChessCore 0.9.0 removed public API. Under `0.x` the minor is the breaking
position, so this is 0.8.0 rather than 0.7.1.

### Changed

- **ChessCore is required as a range, not pinned.** 0.7.0 declared
  `.package(url: …ChessCore.git, exact: "0.8.0")`. An `exact:` requirement in a
  library propagates to every consumer, so a program that needed a different
  ChessCore than the one BoardKit named could not have it — resolution failed
  outright rather than negotiating:

  ```
  error: Dependencies could not be resolved because root depends on 'chesscore' 0.9.0..<0.10.0
  and 'boardkit' depends on 'chesscore' 0.8.0.
  ```

  The requirement is now `.upToNextMinor(from: "0.9.0")`, i.e.
  `0.9.0 ..< 0.10.0`. `.upToNextMinor` rather than `from:` because ChessCore is
  pre-1.0 and under `0.x` the minor is its breaking position — SwiftPM does not
  special-case `0.x`, so `from: "0.9.0"` would resolve `0.9.0 ..< 1.0.0` and
  accept a breaking `0.10.0`.

  **What to do.** Nothing, if you do not use ChessCore directly. If you do, you
  are now on ChessCore 0.9.x rather than 0.8.0, and 0.9.0 was a breaking release
  — see [ChessCore's
  changelog](https://github.com/fianchettochess/ChessCore/blob/main/CHANGELOG.md).
  The renames most likely to reach you are `Position.stockfishSafeFEN` →
  `consistentFEN` (deprecated alias retained, so it still compiles) and the
  `EngineError` cases. BoardKit itself uses none of the changed API.

  To develop against a local ChessCore, use `swift package edit ChessCore` or a
  root-level `.package(path:)` override. The manifest does not inspect the
  filesystem.

### Documentation

- The seam-vocabulary page still listed `BoardCapabilities.squareOff` and
  `.chessnutAirFamily` as members of `BoardCapabilities`; they moved to their
  adapter targets in 0.7.0. It also stated an absolute prohibition on
  `BoardEvent.raw` that 0.7.0 replaced with a capability-gated exception, and
  described `.perPieceTracking` as a modelled feature rather than a hardware
  fact the seam does not yet express.
- The reconnect examples said a two-entry `delays` array meant two attempts. It
  does not: `delays` shapes the ramp and `maxAttempts` decides how many attempts
  there are, so `BoardReconnectPolicy(delays: [0.5, 1])` waits `0.5, 1, 1, 1, 1`.
  Corrected in both `BoardReconnectPolicy`'s own documentation and on the
  documentation site.
- `SquareOffGATT`, added in 0.7.0, was missing from the GATT-constants table for
  transport authors.
- Added this changelog, and a changelog page on the documentation site.

## [0.7.0] — 2026-08-01

### Fixed

- **BoardKit is resolvable from a URL. Every earlier version is not.** The
  manifest probed the filesystem at evaluation time for a sibling `ChessCore`
  directory and preferred it over the versioned URL. SwiftPM checks every
  dependency out into `.build/checkouts/<name>`, so for anyone depending on
  BoardKit, ChessCore lands as a literal sibling of BoardKit — the probe fired,
  switched to a path dependency pointing into SwiftPM's own checkouts directory,
  and resolution died:

  ```
  error: exhausted attempts to resolve the dependencies graph
  ```

  Reproduced from a clean package whose only dependency was BoardKit. The probe
  also silently bound a build to any directory named `ChessCore` that happened
  to sit beside the checkout.

  **What to do.** Move to 0.7.0 or later. There is no workaround on 0.6.0 or
  earlier — the defect is in the published manifest, and a consumer cannot
  override it. The identity conflict the probe worked around is a monorepo
  problem: express it deliberately with `swift package edit ChessCore` or a
  root-level `.package(path:)` override in the package that consumes both.

### Changed

- **`BoardExecutionGate.humanDescription` is now `.san`.** The gate was
  composing and storing an unlocalized English sentence — `"Play Nf3 on the
  board"` — for one consumer's banner. It now exposes the SAN it had already
  computed, and the caller writes the sentence in its own words and language:

  ```swift
  let gate = BoardExecutionGate(move: engineMove, positionBefore: position)
  showBanner("Play \(gate.san) on the board")   // gate.san == "Nf3"
  ```

- **`BoardReconnectPolicy` takes its schedule as data.**
  `init(maxAttempts:delays:)`, with `delays` defaulting to `[2, 4, 8]` and the
  last entry held for every attempt beyond its length. How long to wait between
  attempts is a product's patience, not a hardware fact, and the type had looked
  configurable while hardcoding one curve. Four documentation sites quoted
  `"attempt N/5"` back at callers who had configured `maxAttempts` to something
  else.

  ```swift
  BoardReconnectPolicy()                              // 2, 4, 8, 8, 8
  BoardReconnectPolicy(delays: [0.5, 1])              // 0.5, 1, 1, 1, 1
  BoardReconnectPolicy(maxAttempts: 2, delays: [0.5]) // 0.5, 0.5 — then give up
  ```

  The default schedule is unchanged, so a caller that constructed
  `BoardReconnectPolicy()` or passed only `maxAttempts` gets the same behaviour
  as before.

- **Vendor capability presets moved to their adapter targets**, matching
  `.chessUp`, which was already there. Add the import; the values are unchanged.

  | Preset | Was | Now in |
  |---|---|---|
  | `BoardCapabilities.squareOff` | `BoardKit` | `import SquareOffAdapter` |
  | `BoardCapabilities.chessnutAirFamily` | `BoardKit` | `import ChessnutAdapter` |

  A vendor preset on the shared type would have been a source break to move
  after 1.0, and it made `BoardKit` alone carry vocabulary for hardware a
  consumer may not use.

### Added

- **`SquareOffGATT`** — the Square Off advertised marker service, Nordic UART
  service and characteristics, and an `isSquareOff(name:)` filter. All six
  adapter modules now publish their own discovery and connection identity, so a
  transport never hard-codes a UUID. `SquareOffPersonality` in the emulator
  reads it rather than repeating the UUIDs, so the emulator and the adapter
  cannot drift.

### Documentation

- **`BoardCapabilities.perPieceTracking` pointed callers at a `BoardAdapter`
  method that does not exist**, and told them to do what `BoardEvent.raw`
  forbids. The bit now states that the seam does not model the concept yet, and
  names the adapter method that does exist
  (`ChessnutMoveAdapter.pieceStatusRequestData()`). `BoardEvent.raw` permits
  exactly that capability-gated case rather than stating an absolute
  prohibition it then breaks.
- The stringly-typed square rationale no longer claims it exists so that one
  session needs no conversion. It is recorded as a known wart, with the reason
  it has not been changed: a typed square is a source break for every adapter
  and kernel call.
- Removed internal review-ticket citations, `"Renamed from … on <date>"` notes,
  migration provenance, and references to private predecessor types. The
  explanations were rewritten rather than deleted — the castle-deferral
  reasoning, the framer buffer cap, and the clock-inversion warning all survive.
  Dates attached to hardware verification and pinned upstream revisions stay:
  those are evidence a reader can weigh.
- `Captures/` is described as what it is — `boardkit-emulator` output at a fixed
  seed, not hardware traces — and the four files are renamed accordingly. One
  had been named for a chaos profile its own header contradicted.

## [0.6.0] — 2026-07-28

### Added

- **`BoardAdapter.minimumWriteInterval`** — the minimum interval between
  consecutive physical writes to a board, defaulting to `0` (no adapter-specific
  requirement). A transport must serialize every outgoing byte through one
  pacing path: commands from `encode(_:)`, handshake commands, and everything
  drained from `takePendingResponses()`. `ChessnutAdapter` declares 200 ms,
  which its firmware requires; without it, a stored-game import that queues
  three mandatory responses at once can make the board drop later commands.

### Documentation

- `BoardTransport`'s `.connected` state means a writable link with an active
  notification subscription. It deliberately precedes the adapter handshake —
  wait for `BoardEvent.ready` before treating the sensor stream as live.

## [0.5.2] — 2026-07-21

### Fixed

- Public dependency compatibility.
- Emulator: `setvbuf(stdout)` is scoped to Darwin, for Swift 6 concurrency and
  Linux.

### Changed

- CI: on-push Linux test gate on `ubuntu-latest`; updated checkout action
  runtime; authenticated private package dependencies.

### Documentation

- Dropped the private-repository installation caveat, corrected audited claims,
  and harmonized the README badge row across the package repositories.

## [0.5.1] — 2026-07-17

### Fixed

Pre-public hardening: adapter robustness fixes, additional Square Off tests, and
a validated README.

## [0.5.0] — 2026-07-17

### Added

- **Chessnut stored-game import.** `BoardCommand.requestStoredGames`,
  `BoardEvent.storedGameImported(moves:sanMoves:isComplete:)`, and
  `BoardCapabilities.gameArchive`, with the adapter file-transfer state machine
  and emulator replay behind them.
- **`ChessnutStoredGameDecoder`** — reconstructs completed games from a board's
  snapshot list.
- ChessUp live-play decode is locked by a 90-ply golden test taken from physical
  hardware.
- CI publishes a GitHub Release automatically on a version-tag push.

`BoardEvent` and `BoardCommand` each gained a case; an exhaustive `switch` over
either needs a new arm.

## [0.4.1] — 2026-07-15

### Changed

- Organization migration: `jaredbrewer` references retargeted to
  `fianchettochess`.

## [0.4.0] — 2026-07-13

### Fixed

- Chessnut `applyUCI`: an en-passant capture must move exactly one file.

## [0.3.0] — 2026-07-10

### Added

- **`BoardEvent.promotionPick(piece:)`** — a typed board-reported promotion
  choice (the ChessUp `0x97` frame). When the board reports the piece this way,
  the session can resolve the promotion picker without asking the human. Session
  code must handle this case and must not treat it like `.raw`. An exhaustive
  `switch` over `BoardEvent` needs a new arm.
- `ChessUpPersonality` in the emulator, modelling the hardware-verified
  protocol, and a ChessUp ack-drain hook plus phoneOTB session start.
- The MkDocs documentation site.

### Fixed

- Hardened Chessnut move validation.

### Changed

- ChessUp 2 is hardware-verified; the do-not-ship warnings are retired.

## [0.2.0] — 2026-07-05

### Changed

- **Deployment floor lowered to iOS 13.4 / macOS 10.15.4**, from iOS 16 /
  macOS 13. The floor is now the Swift-concurrency back-deployment minimum that
  `AsyncStream` and `actor` require, plus the `.4` point release for the
  throwing `FileHandle` APIs the emulator uses.

## [0.1.0] — 2026-07-05

First tagged release: the adapter seam (`BoardEvent`, `BoardCommand`,
`BoardCapabilities`, `BoardAdapter`, `BoardTransport`), the board-agnostic
kernels (`OccupancyMoveInference`, `BoardExecutionGate`, `BoardDiffResolver`,
`BoardCorrectionPlanner`, `BoardTakebackDetector`, `BoardSyncGate`,
`BoardReconnectPolicy`, `ChessBoardGeometry`), six adapter modules (Square Off,
Chessnut Air family and Move, DGT Pegasus, Millennium, Certabo, ChessUp), the
`ReplayTransport` / `SimulatedBoard` test harness, and the `boardkit-emulator`
BLE peripheral with per-board personalities and a chaos engine.

[0.18.1]: https://github.com/fianchettochess/BoardKit/releases/tag/0.18.1
[0.18.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.18.0
[0.17.1]: https://github.com/fianchettochess/BoardKit/releases/tag/0.17.1
[0.17.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.17.0
[0.16.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.16.0
[0.15.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.15.0
[0.14.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.14.0
[0.13.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.13.0
[0.12.1]: https://github.com/fianchettochess/BoardKit/releases/tag/0.12.1
[0.12.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.12.0
[0.11.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.11.0
[0.10.1]: https://github.com/fianchettochess/BoardKit/releases/tag/0.10.1
[0.10.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.10.0
[0.9.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.9.0
[0.8.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.8.0
[0.7.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.7.0
[0.6.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.6.0
[0.5.2]: https://github.com/fianchettochess/BoardKit/releases/tag/0.5.2
[0.5.1]: https://github.com/fianchettochess/BoardKit/releases/tag/0.5.1
[0.5.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.5.0
[0.4.1]: https://github.com/fianchettochess/BoardKit/releases/tag/0.4.1
[0.4.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.4.0
[0.3.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.3.0
[0.2.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.2.0
[0.1.0]: https://github.com/fianchettochess/BoardKit/releases/tag/0.1.0
