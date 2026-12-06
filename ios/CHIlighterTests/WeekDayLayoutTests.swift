import XCTest
@testable import CHIlighter

/// The week's timetable and the Day view's rows, against the rules of the
/// site's _heatmap, showClock and _session_row.
@MainActor
final class WeekDayLayoutTests: XCTestCase {
    private var program: Program { Program.bundled! }
    private let phone = HeatMetrics.of(framed: false, width: 402)

    func testNowBarIsInsideTheBlockThatIsOn() throws {
        let thu = try XCTUnwrap(program.day("2026-04-16"))
        let tops = phone.tops(thu)
        // 10:20 in the 9:00-10:30 block: 80/90 of its height
        let y = try XCTUnwrap(HeatCanvas.nowY(thu, now: WallTime("2026-04-16T10:20"), metrics: phone, tops: tops))
        XCTAssertEqual(y, tops[0] + phone.height(thu.heat[0]) * 80 / 90, accuracy: 0.01)
    }

    func testNowBarSitsInTheGapBeforeABlockThatHasNotBegun() throws {
        let thu = try XCTUnwrap(program.day("2026-04-16"))
        let tops = phone.tops(thu)
        let y = try XCTUnwrap(HeatCanvas.nowY(thu, now: WallTime("2026-04-16T10:50"), metrics: phone, tops: tops))
        XCTAssertEqual(y, tops[1] - phone.blockGap / 2, accuracy: 0.01)
        let early = try XCTUnwrap(HeatCanvas.nowY(thu, now: WallTime("2026-04-16T07:00"), metrics: phone, tops: tops))
        XCTAssertEqual(early, -phone.blockGap / 2, accuracy: 0.01)
    }

    func testNowBarGoesAfterTheLastBlockOnceTheDayIsOver() throws {
        let thu = try XCTUnwrap(program.day("2026-04-16"))
        let tops = phone.tops(thu)
        let y = try XCTUnwrap(HeatCanvas.nowY(thu, now: WallTime("2026-04-16T21:00"), metrics: phone, tops: tops))
        XCTAssertEqual(y, phone.totalHeight(thu) + phone.blockGap / 2, accuracy: 0.01)
    }

    func testColumnsShareTheWidthAndAPatchStandsApart() throws {
        let mon = try XCTUnwrap(program.day("2026-04-13"))
        // 11:15: 26 talk columns and the 111-item patch (grow 7.2)
        let block = mon.heat[1]
        let frames = HeatCanvas.columnFrames(block, x: 0, width: 300)
        XCTAssertEqual(frames.count, block.cols.count)
        let last = try XCTUnwrap(frames.last)
        XCTAssertEqual(last.x + last.w, 300, accuracy: 0.01)
        let talk = frames[0].w
        XCTAssertEqual(last.w / talk, 7.2, accuracy: 0.01)
        XCTAssertEqual(last.x - (frames[frames.count - 2].x + frames[frames.count - 2].w), 2 + 4, accuracy: 0.01)
    }

    func testTalkDashesLineUpAcrossSessions() {
        let width: CGFloat = 362
        let seven = DashCanvas.frames(count: 7, layout: .talks(columns: 7), width: width)
        let six = DashCanvas.frames(count: 6, layout: .talks(columns: 7), width: width)
        XCTAssertEqual(seven[5].minX, six[5].minX, accuracy: 0.01)
        XCTAssertEqual(seven[6].maxX, width, accuracy: 0.01)
        // other small sessions stretch theirs
        XCTAssertEqual(DashCanvas.frames(count: 2, layout: .fill, width: width)[1].maxX, width, accuracy: 0.01)
    }

    func testAGridShowsTwoRowsAtMost() {
        let frames = DashCanvas.frames(count: 80, layout: .grid, width: 340)
        let cols = Int((340 + 3) / 17)
        XCTAssertEqual(frames.count, cols * 2)
        XCTAssertEqual(DashCanvas.height(count: 80, layout: .grid, width: 340), 23)
        XCTAssertEqual(DashCanvas.height(count: 12, layout: .grid, width: 340), 11)
    }

    func testARowsFilterTextHasItsItemsTitles() throws {
        let groups = DayRows.of("2026-04-16", in: program)
        let row = try XCTUnwrap(groups.flatMap(\.rows).first { $0.id == "s285" })
        XCTAssertTrue(row.text.hasPrefix("09:00paperp1 - room 117 assistive tech"))
        XCTAssertTrue(DayRows.matches(row.text, DayRows.words("Cerebral PALSY")))
        XCTAssertFalse(DayRows.matches(row.text, DayRows.words("cerebral zzqx")))
    }

    func testTheNowLineGroupIsTheFirstStillRunning() throws {
        let groups = DayRows.of("2026-04-16", in: program)
        let now = WallTime("2026-04-16T10:20")
        XCTAssertEqual(groups.firstIndex { $0.end > now }, 0)
        let later = WallTime("2026-04-16T10:40")
        XCTAssertEqual(groups.first { $0.end > later }?.start.hhmm, "11:15")
    }
}
