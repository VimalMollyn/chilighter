import XCTest
@testable import CHIlighter

final class ProgramTests: XCTestCase {
    func testProgramLoads() throws {
        let program = try XCTUnwrap(Program.bundled)
        XCTAssertFalse(program.days.isEmpty)
        XCTAssertFalse(program.items.isEmpty)
        // every session of every day is there, and every item of every session
        for day in program.days {
            XCTAssertEqual(program.sessions(of: day).count, day.sessions.count)
        }
        for sess in program.sessions {
            XCTAssertEqual(program.entries(of: sess).count, sess.items.count)
        }
    }

    func testWallTime() {
        let t = WallTime("2026-04-15T11:05")
        XCTAssertEqual(t.day, "2026-04-15")
        XCTAssertEqual(t.hhmm, "11:05")
        XCTAssertEqual(t.minutes, 665)
        XCTAssertEqual(t.ampm, "11:05 AM")
        XCTAssertEqual(t.weekday, "Wed")
        XCTAssertEqual(WallTime("2026-04-15T00:30").ampm, "12:30 AM")
        XCTAssertEqual(WallTime("2026-04-15T13:00").ampm, "1:00 PM")
        XCTAssertEqual(CalendarDay.title("2026-04-13"), "Mon, April 13")
        XCTAssertTrue(WallTime.isValid("2026-04-15T11:05"))
        XCTAssertFalse(WallTime.isValid("2026-04-15 11:05"))
    }
}
