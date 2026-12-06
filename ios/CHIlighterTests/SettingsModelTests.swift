import XCTest
@testable import CHIlighter

/// The rules of the Settings page and the introduction that are not about
/// scoring: what is stored when, how keywords are added and removed, what the
/// introduction's button says.
@MainActor
final class SettingsModelTests: XCTestCase {
    private let offline = OpenAlex { _ in throw URLError(.notConnectedToInternet) }

    private func model(_ user: UserStore, onboarding: Bool) -> SettingsModel {
        SettingsModel(user: user, program: Program.bundled!, onboarding: onboarding, openAlex: offline)
    }

    func testSomeoneNewWhoLeavesHalfWayHasNothingStored() {
        let user = UserStore(fileURL: nil)
        let m = model(user, onboarding: true)
        XCTAssertEqual(m.obLabel.text, "Get started")
        XCTAssertFalse(m.next())
        XCTAssertEqual(m.obLabel.text, "Skip this step")
        XCTAssertTrue(m.obLabel.skip)
        XCTAssertFalse(m.next())
        XCTAssertEqual(m.obLabel.text, "Skip for now")
        XCTAssertNil(user.profile)               // nothing entered: still the introduction next time
        m.kwInput = "haptics"
        m.addKeywords()
        XCTAssertEqual(m.obLabel.text, "Show my program")
        XCTAssertEqual(user.profile?.keywords.map(\.k), ["haptics"])
        XCTAssertTrue(m.next())
    }

    func testSkippingStoresABlankProfile() {
        let user = UserStore(fileURL: nil)
        let m = model(user, onboarding: true)
        m.finish()
        XCTAssertEqual(user.profile, Profile())
    }

    func testAddingSeveralAtOnce() {
        let user = UserStore(fileURL: nil)
        user.profile = Profile()
        let m = model(user, onboarding: false)
        m.kwInput = " haptics , ,Haptics,  virtual   reality ,,"
        m.addKeywords()
        XCTAssertEqual(m.profile.keywords.map(\.k), ["haptics", "virtual reality"])
        XCTAssertEqual(m.kwInput, "")
        XCTAssertEqual(m.kwCount, "Matching…")
        XCTAssertNil(m.counts)
    }

    func testRemovingAKeywordFromTheirPapersMutesIt() {
        let user = UserStore(fileURL: nil)
        user.papers = PaperVector(terms: ["haptic"], weights: [1], n: 1)
        user.profile = Profile(author: PickedAuthor(key: "id:A1", name: "A", sub: ""),
                               keywords: [Keyword(k: "Haptic feedback", auto: true), Keyword(k: "VR", auto: false)])
        let m = model(user, onboarding: false)
        m.removeKeyword(at: 0)
        XCTAssertEqual(m.profile.muted, ["haptic feedback"])
        m.kwInput = "haptic feedbacks"            // asked for after all: no longer muted
        m.addKeywords()
        XCTAssertEqual(m.profile.muted, [])
        m.removePicked()
        XCTAssertNil(user.papers)
        XCTAssertNil(user.profile?.author)
        XCTAssertEqual(user.profile?.keywords.map(\.k), ["VR", "haptic feedbacks"])
    }

    func testNothingToMatch() {
        let user = UserStore(fileURL: nil)
        user.profile = Profile()
        let m = model(user, onboarding: false)
        XCTAssertEqual(m.kwCount, "Add keywords to highlight matching papers.")
    }

    func testAMatchingPassStoresScores() async throws {
        let user = UserStore(fileURL: nil)
        user.profile = Profile(author: nil, keywords: [Keyword(k: "haptics", auto: false)])
        let m = model(user, onboarding: false)
        for _ in 0..<100 where m.counts == nil { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(m.counts, [100])
        XCTAssertTrue(m.kwCount.hasSuffix("papers are highlighted for you."))
        XCTAssertTrue(user.hasScores)
        XCTAssertEqual(user.scoresVersion, Program.bundled!.version)
    }

    func testTypingAScholarLink() {
        let user = UserStore(fileURL: nil)
        user.profile = Profile()
        let m = model(user, onboarding: false)
        m.typeWho("https://scholar.google.com/citations?user=x")
        m.submitWho()
        XCTAssertEqual(m.whoStatus, .init(text: "Google Scholar links cannot be read from here. Type your name instead.", error: true))
        m.typeWho("0000-0002-1825-0097")
        m.submitWho()
        XCTAssertEqual(m.results.map(\.name), ["ORCID 0000-0002-1825-0097"])
    }
}
