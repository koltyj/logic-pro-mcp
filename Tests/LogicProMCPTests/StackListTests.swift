import CoreGraphics
import XCTest
@testable import LogicProMCP

/// Stacks in a track list that behaves like Logic 13's: closing a stack hides everything inside it,
/// numbers stay, and a nested stack's arrow is indented by 13 points.
final class StackListTests: XCTestCase {
    private final class Rail {
        struct Track {
            let name: String
            var level = 0
            var isStack = false
            var kind = StackKind.folder
        }
        let tracks: [Track]
        var open: Set<Int>
        private(set) var touched: [Int] = []
        /// Stacks whose arrow stops working after this many changes.
        var changesLeft = Int.max
        var showsRecordEnable = true
        /// What the user does to the list while the first stack is open or closed for the check.
        var meanwhile: ([StackList.Row]) -> [StackList.Row] = { $0 }
        private var reads = 0

        init(_ tracks: [Track], open: Set<Int>) {
            self.tracks = tracks
            self.open = open
        }

        var rows: [StackList.Row] {
            var rows: [StackList.Row] = [], hiddenBelow: Int?
            for (offset, track) in tracks.enumerated() {
                if let level = hiddenBelow, track.level > level { continue }
                hiddenBelow = nil
                let number = offset + 1
                let extra: Set<StackKind.Control> = showsRecordEnable ? [.pan, .recordEnable] : [.pan]
                let controls: Set<StackKind.Control> = track.isStack && track.kind == .folder ? [.common, .arrow, .volume]
                    : Set([.common, .volume]).union(extra).union(track.isStack ? [.arrow] : [])
                rows.append(.init(number: number, name: track.name, header: .init(controls: controls, size: CGSize(width: 325, height: 65)),
                                  arrow: track.isStack ? .init(x: 264 + 13 * CGFloat(track.level), isOpen: open.contains(number)) : nil))
                if track.isStack, !open.contains(number) { hiddenBelow = track.level }
            }
            return rows
        }

        func read() -> Result<[StackList.Row], AXFailure> {
            reads += 1
            return .success(reads == 2 ? meanwhile(rows) : rows)
        }

        func set(_ number: Int, _ isOpen: Bool) -> String? {
            guard open.contains(number) != isOpen else { return nil }
            guard changesLeft > 0 else { return "Could not click" }
            changesLeft -= 1
            touched.append(number)
            if isOpen { open.insert(number) } else { open.remove(number) }
            return nil
        }
    }

    private func contents(_ rail: Rail, _ index: Int, adding: [Int] = []) async -> Result<StackList.Contents, AXFailure> {
        await StackList.contents(of: index, adding: adding, read: { rail.read() }, setOpen: { rail.set($0, $1) })
    }

    private func proof(_ rail: Rail, _ index: Int) async -> Result<(stack: StackList.Row, wasOpened: Bool), AXFailure> {
        await StackList.proveFolder(at: index, read: { rail.read() }, setOpen: { rail.set($0, $1) })
    }

    private func message<T>(_ result: Result<T, AXFailure>) -> String {
        if case .failure(let failure) = result { return failure.message }
        return "accepted"
    }

    /// Vocals 1 (2, 3), Sub 4 (Drums 5 (6), Keys 7 (8, 9)), Pad 10.
    private func nested(open: Set<Int>) -> Rail {
        Rail([.init(name: "Vocals", isStack: true), .init(name: "Lead", level: 1), .init(name: "Dbl", level: 1),
              .init(name: "Sub", isStack: true), .init(name: "Drums", level: 1, isStack: true), .init(name: "Kick", level: 2),
              .init(name: "Keys", level: 1, isStack: true), .init(name: "Piano", level: 2), .init(name: "Organ", level: 2),
              .init(name: "Pad")], open: open)
    }

    /// In a live test the refusal came after every stack had been closed, and Vocals stayed closed.
    func testAStackInsideAnotherIsRefusedBeforeAnyStackIsTouched() async {
        for index in [6, 3] {
            let rail = nested(open: [1, 4, 5, 7])
            let result = await contents(rail, index)
            XCTAssertTrue(message(result).contains(index == 6 ? "is inside another stack" : "contains another stack"), message(result))
            XCTAssertEqual(rail.touched, [])
            XCTAssertEqual(rail.open, [1, 4, 5, 7])
        }
    }

    func testAClosedStackThatHidesAnotherIsRefusedAndClosedAgain() async {
        let rail = nested(open: [1, 5, 7])
        let result = await contents(rail, 3, adding: [10])
        XCTAssertTrue(message(result).contains("contains another stack"), message(result))
        XCTAssertEqual(rail.open, [1, 5, 7])
    }

    /// Other stacks, nested or not, stay as they are.
    func testOnlyTheStackItselfIsOpenedOrClosed() async throws {
        for open in [[1, 4, 5, 7], [4, 5, 7], [1], []] as [Set<Int>] {
            let rail = nested(open: open)
            let found = try await contents(rail, 0).get()
            XCTAssertEqual(found, .init(first: 2, last: 3, taken: []))
            XCTAssertEqual(rail.open, open)
            XCTAssertEqual(rail.touched, [1, 1])
        }
    }

    func testATrackIsFoundInTheStackThatHoldsIt() async throws {
        let rail = nested(open: [1, 4, 5, 7])
        let found = try await contents(rail, 0, adding: [3, 9, 10]).get()
        XCTAssertEqual(found.taken, [9, 3], "Organ is two stacks deep, Dbl is in Vocals, Pad is loose")
        XCTAssertEqual(rail.open, [1, 4, 5, 7])
        XCTAssertEqual(Set(rail.touched), [1, 4])
    }

    /// Nothing follows the last stack, so no gap in the numbers shows how many tracks it holds.
    func testTheLastStackIsCountedWhetherItIsOpenOrClosed() async throws {
        for open in [[], [2]] as [Set<Int>] {
            let rail = Rail([.init(name: "Beat"), .init(name: "Toms", isStack: true), .init(name: "Tom 1", level: 1), .init(name: "Tom 2", level: 1)],
                            open: open)
            let found = try await contents(rail, 1).get()
            XCTAssertEqual(found, .init(first: 3, last: 4, taken: []))
            XCTAssertEqual(rail.open, open)
        }
    }

    /// The state organize leaves behind: every track inside a closed folder stack.
    private func organized(_ kind: StackKind = .folder) -> Rail {
        Rail([.init(name: "Drums", isStack: true, kind: kind), .init(name: "Kick", level: 1), .init(name: "Snare", level: 1),
              .init(name: "Bass", isStack: true, kind: kind), .init(name: "Sub", level: 1)], open: [])
    }

    func testAClosedFolderIsOpenedForTheProofWhenNoOtherTrackIsVisible() async throws {
        let rail = organized()
        let opened = try await proof(rail, 0).get()
        XCTAssertEqual(opened.stack.name, "Drums")
        XCTAssertTrue(opened.wasOpened)
        XCTAssertEqual(rail.open, [1], "open until it is flattened, and Bass stays closed")
    }

    func testAFolderThatStillCannotBeProvenIsClosedAgain() async {
        let rail = organized()
        rail.showsRecordEnable = false
        let result = await proof(rail, 0)
        XCTAssertTrue(message(result).contains("Turn on Record Enable"), message(result))
        XCTAssertEqual(rail.open, [])
        XCTAssertEqual(rail.touched, [1, 1])
    }

    func testASummingStackIsRefusedWithoutOpeningIt() async {
        let rail = organized(.summing)
        for result in [message(await proof(rail, 0)), message(await contents(rail, 0))] {
            XCTAssertTrue(result.contains("is a summing stack"), result)
        }
        XCTAssertEqual(rail.touched, [])
    }

    /// The row from before was looked up in the newer list, which crashed the server when that was shorter.
    func testAListThatMovesWhileTheStackIsOpenIsRefused() async {
        let changes: [(String, ([StackList.Row]) -> [StackList.Row])] = [
            ("shorter", { $0.filter { $0.name == "Bass" } }),
            ("moved up", { $0.filter { $0.name != "Drums" } }),
            ("moved down", { [$0[0]] + $0 }),
            ("lost", { $0.filter { $0.name != "Bass" } }),
            ("listed twice", { $0 + $0.filter { $0.name == "Bass" } }),
            ("empty", { _ in [] }),
        ]
        for (what, change) in changes {
            for read in [{ rail in self.message(await self.contents(rail, 1)) }, { rail in self.message(await self.proof(rail, 1)) }]
                as [(Rail) async -> String] {
                let rail = organized()
                rail.meanwhile = change
                let result = await read(rail)
                XCTAssertEqual(result, "The track list changed, so nothing was changed. Try again.", what)
                XCTAssertEqual(rail.open, [], what)
            }
        }
    }

    /// The only track that disappeared was above the empty stack, and the range up to it crashed the server.
    func testAnEmptyStackIsRefusedWhileOtherStacksChange() async {
        let tracks: [Rail.Track] = [.init(name: "A", isStack: true), .init(name: "Kick", level: 1), .init(name: "B", isStack: true),
                                    .init(name: "Bass", level: 1), .init(name: "Empty", isStack: true), .init(name: "Pad")]
        for changes in [false, true] {
            let rail = Rail(tracks, open: [1, 5])
            // The user closes A and opens B, so "Empty" stays in its row.
            if changes { rail.meanwhile = { _ in Rail(tracks, open: [3]).rows } }
            let result = await contents(rail, 3)
            XCTAssertTrue(message(result).contains("Could not count the tracks in stack 3"), message(result))
            XCTAssertEqual(rail.open, [1, 5])
        }
    }

    func testAStackThatIsRefusedLeavesTheStackAboveATrackAlone() async {
        let rail = nested(open: [1, 5, 7])
        let result = await contents(rail, 3, adding: [2])
        XCTAssertTrue(message(result).contains("contains another stack"), message(result))
        XCTAssertEqual(rail.touched, [4, 4], "Vocals is only opened or closed once Sub is known to be fine")
    }

    func testAStackThatCannotBePutBackIsNamed() async {
        let rail = nested(open: [1])
        rail.changesLeft = 1
        let result = await contents(rail, 0)
        XCTAssertTrue(message(result).contains("Stack 'Vocals' was open before"), message(result))
        let stuck = nested(open: [1])
        stuck.changesLeft = 0
        let untouched = await contents(stuck, 0)
        XCTAssertEqual(message(untouched), "Could not click. Nothing was changed.")
    }
}
