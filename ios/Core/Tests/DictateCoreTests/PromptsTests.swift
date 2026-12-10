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

    func testRenderKeepsHeadingLikeTextInItsPrompt() {
        let ps = [Prompt(name: "Two\nlines", text: "First.\n# Not a prompt\nLast."), Prompt(name: "Next", text: "Text.")]
        let back = PromptFile.parse(PromptFile.render(ps))
        XCTAssertEqual(back.map(\.name), ["Two lines", "Next"])
        XCTAssertEqual(back[0].text, "First.\n # Not a prompt\nLast.")
    }

    func testSameContentIgnoresIDsAndUnfinishedPrompts() {
        let a = [Prompt(name: "A", text: "one"), Prompt(name: "", text: "")]
        let b = [Prompt(name: "A", text: " one\n")]
        XCTAssertTrue(PromptFile.sameContent(a, b))
        XCTAssertFalse(PromptFile.sameContent(a, [Prompt(name: "A", text: "two")]))
        XCTAssertFalse(PromptFile.sameContent([a[0], Prompt(name: "B", text: "x")], [Prompt(name: "B", text: "x"), a[0]]))
    }

    func testMergedTakesTheFileThenLocalExtras() {
        let shared = [Prompt(name: "Email", text: "Make this an email."), Prompt(name: "Notes", text: "Tidy these notes.")]
        let local = [Prompt(name: "Mine", text: "My own."), Prompt(name: "Notes", text: "Tidy these notes."), Prompt(name: "Half", text: "")]
        XCTAssertEqual(PromptFile.merged(shared: shared, local: local).map(\.name), ["Email", "Notes", "Mine"])
        // A device that never changed the built-in list adds nothing.
        XCTAssertEqual(PromptFile.merged(shared: shared, local: Prompt.defaults).map(\.name), ["Email", "Notes"])
    }

    func testDocumentKeepsTheOldTopLines() {
        let ps = [Prompt(name: "A", text: "one")]
        XCTAssertEqual(PromptFile.document(ps), PromptFile.header + "# A\none\n")
        XCTAssertEqual(PromptFile.document(ps, replacing: "My own note.\n\n# Old\ntext\n"), "My own note.\n\n# A\none\n")
        XCTAssertEqual(PromptFile.document(ps, replacing: "# Old\ntext\n"), PromptFile.header + "# A\none\n")
        XCTAssertEqual(PromptFile.parse(PromptFile.document(ps + [Prompt(name: "", text: "x")])).map(\.name), ["A"])
    }
}

final class SharedPromptsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("shared-prompts-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testReadWithNoFileIsNil() throws {
        XCTAssertNil(try SharedPrompts.read(folder: folder))
    }

    func testWriteThenRead() throws {
        let ps = [Prompt(name: "Email", text: "Make this an email."), Prompt(name: "", text: "unfinished")]
        try SharedPrompts.write(ps, folder: folder)
        let file = try String(contentsOf: SharedPrompts.fileURL(in: folder), encoding: .utf8)
        XCTAssertTrue(file.hasPrefix(PromptFile.header))
        XCTAssertEqual(try SharedPrompts.read(folder: folder)?.map(\.name), ["Email"])
    }

    func testWriteKeepsWhatSomeoneTypedAboveTheFirstPrompt() throws {
        let url = SharedPrompts.fileURL(in: folder)
        try "Keep me.\n\n# Old\ntext\n".write(to: url, atomically: true, encoding: .utf8)
        try SharedPrompts.write([Prompt(name: "New", text: "text")], folder: folder)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Keep me.\n\n# New\ntext\n")
    }

    func testLinkWithNoFileMakesOneFromTheDevice() throws {
        let local = [Prompt(name: "Mine", text: "My own.")]
        XCTAssertEqual(try SharedPrompts.link(local: local, folder: folder).map(\.name), ["Mine"])
        XCTAssertEqual(try SharedPrompts.read(folder: folder)?.map(\.name), ["Mine"])
    }

    func testLinkTakesTheFileAndAddsTheDevicesExtras() throws {
        try SharedPrompts.write([Prompt(name: "Email", text: "Make this an email.")], folder: folder)
        let got = try SharedPrompts.link(local: [Prompt(name: "Mine", text: "My own.")], folder: folder)
        XCTAssertEqual(got.map(\.name), ["Email", "Mine"])
        XCTAssertEqual(try SharedPrompts.read(folder: folder)?.map(\.name), ["Email", "Mine"])
    }

    func testLinkFromTheBuiltInListLeavesTheFileAlone() throws {
        let url = SharedPrompts.fileURL(in: folder)
        try "# Email\nMake this an email.\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(try SharedPrompts.link(local: Prompt.defaults, folder: folder).map(\.name), ["Email"])
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "# Email\nMake this an email.\n")
    }
}
