import XCTest
@testable import DictateCore

final class PromptsTests: XCTestCase {
    func testAppliedPutsPromptBlankLineThenTranscript() {
        let p = Prompt(name: "M", text: "  Summarize this.\n")
        XCTAssertEqual(p.applied(to: "hello there"), "Summarize this.\n\nhello there")
        XCTAssertEqual(Prompt(name: "Empty", text: " \n").applied(to: "hi"), "hi")
    }

    func testParseHeadingsAndText() {
        let file = """
        Lines before the first heading are ignored.
        #NoSpace is not a heading either
        # Meeting summary
        This is a raw meeting transcript.
        ## Not a new prompt
        Second line.

        # Name only

        # Email
        Turn this into an email.
        """
        let ps = PromptFile.parse(file)
        XCTAssertEqual(ps.map(\.name), ["Meeting summary", "Email"])
        XCTAssertEqual(ps[0].text, "This is a raw meeting transcript.\n## Not a new prompt\nSecond line.")
        XCTAssertEqual(ps[1].text, "Turn this into an email.")
    }

    func testRenderRoundTrips() {
        let ps = Prompt.defaults + [Prompt(name: "Two lines", text: "One.\nTwo.")]
        let back = PromptFile.parse(PromptFile.render(ps))
        XCTAssertEqual(back.map(\.name), ps.map(\.name))
        XCTAssertEqual(back.map(\.text), ps.map(\.text))
    }

    func testCodableKeepsIDs() throws {
        let ps = Prompt.defaults
        let back = try JSONDecoder().decode([Prompt].self, from: JSONEncoder().encode(ps))
        XCTAssertEqual(back, ps)
    }
}
