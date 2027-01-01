import XCTest

final class PadPascalExpectedTokenTests: XCTestCase {
    private enum ExpectedList {
        case short(prefix: String)
        case expanded(prefix: String, includes: [String], fullList: String? = nil)

        static func continuation(_ token: String, alternative: String = "+") -> Self {
            .expanded(prefix: "“\(token)”,", includes: [token, alternative])
        }
    }

    @MainActor
    func testBoundariesAndIncompleteExpression() {
        let block = ExpectedList.expanded(
            prefix: "“end”, “;”, identifier, unsigned integer, or 8 more.",
            includes: [],
            fullList: "Expected “;”, “begin”, “case”, “end”, “for”, “goto”, identifier, “if”, “repeat”, unsigned integer, “while”, or “with”."
        )
        assertExpectedList(block, source: "program M; begin begin begin",
                           heading: "Unexpected end of input.", absentRepair: "Insert “end”")
        assertExpectedList(block, after: "", absentRepair: "Remove “]”")
        assertExpectedList(.expanded(
            prefix: "identifier, string literal, unsigned integer, unsigned real, or ",
            includes: ["(", "not"]
        ), after: "x :=")
    }

    @MainActor
    func testClauseContinuations() {
        assertExpectedList(.continuation("then"), after: "if x = 1")
        assertExpectedList(.continuation("do"), after: "while x = 1")
        assertExpectedList(.continuation("of"), after: "case x")
        assertExpectedList(.expanded(prefix: "“downto”, “to”,", includes: ["downto", "to", "+"]), after: "for i := 1")
        assertExpectedList(.continuation("do"), after: "for i := 1 to 10")
        assertExpectedList(.continuation("do"), after: "for i := 10 downto 1")
        assertExpectedList(.continuation("until"), after: "repeat x := 1")
        assertExpectedList(.continuation("else"), after: "if x = 1 then x := 2")
    }

    @MainActor
    func testCaseAndCompoundStatements() {
        assertExpectedList(.short(prefix: "“:” or “,”."), after: "case x of 1, 2", closing: "end end.")
        assertExpectedList(.continuation(";"), after: "case x of 1: x := 2")
        assertExpectedList(.continuation("end"), after: "case x of 1: x := 2 else x := 3")
        assertExpectedList(.short(prefix: "“;” or “end”."), after: "case x of 1: x := 2 end")
        assertExpectedList(.short(prefix: "“;” or “end”."), after: "begin x := 2 end")
        assertExpectedList(.short(prefix: "“else”,"), after: "if x = 1 then begin x := 2 end")
    }

    @MainActor
    func testCompletedControlFlowBodies() {
        assertExpectedList(.continuation(";"), after: "if x = 1 then x := 2 else x := 3")
        assertExpectedList(.continuation(";"), after: "while x = 1 do x := 2")
        assertExpectedList(.continuation(";"), after: "for i := 1 to 10 do x := 2")
        assertExpectedList(.continuation(";"), after: "for i := 10 downto 1 do x := 2")
        assertExpectedList(.continuation(";"), after: "repeat x := 1 until x = 2")
        assertExpectedList(.continuation(";"), after: "with item do value := 2")
    }

    @MainActor
    func testSimpleAndLabeledStatements() {
        assertExpectedList(.short(prefix: "“;” or “end”."), after: "goto 10")
        assertExpectedList(.short(prefix: "“else”,"), after: "if x = 1 then goto 10")
        assertExpectedList(.short(prefix: "“;” or “end”."), after: "WriteLn(1)")
        assertExpectedList(.continuation(";", alternative: ":="), after: "WriteLn")
        assertExpectedList(.continuation(";"), after: "x := 1; x := (x + 2)")
        assertExpectedList(.continuation(";"), after: "10: x := 2")
        assertExpectedList(.short(prefix: "“;” or “end”."), after: "10: WriteLn(1)")
        assertExpectedList(.short(prefix: "“:”."), after: "10")
    }

    @MainActor
    private func assertExpectedList(_ expected: ExpectedList, after clause: String,
                                    closing: String = "end.", absentRepair: String? = nil) {
        // Three stray tokens exceed the provider's two-edit recovery budget.
        assertExpectedList(expected, source: "program M; begin \(clause) ] ] ] \(closing)",
                           heading: "Unexpected “]”.", absentRepair: absentRepair)
    }

    @MainActor
    private func assertExpectedList(_ expected: ExpectedList, source: String,
                                    heading: String, absentRepair: String?) {
        XCTContext.runActivity(named: source) { _ in
            let app = XCUIApplication()
            app.launch()
            defer { app.terminate() }
            createDocument(in: app, named: "Pascal source")
            let editor = app.textViews["SourceEditor"]
            guard editor.waitForExistence(timeout: 30) else { return XCTFail(app.debugDescription) }

            editor.tap()
            for _ in 0..<2 where editor.value as? String != source {
                editor.typeKey("a", modifierFlags: .command)
                editor.typeText(source)
            }
            guard editor.value as? String == source else { return XCTFail(app.debugDescription) }

            let problem = app.buttons["Problem-pascal.syntax.0"]
            guard problem.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
            let message = problem.label
            let toggle = app.buttons["ProblemExpectedToggle-pascal.syntax.0"]
            let full = app.staticTexts["ProblemExpectedFull-pascal.syntax.0"]
            XCTAssertFalse(full.exists)
            switch expected {
            case .short(let prefix):
                XCTAssertTrue(message.hasPrefix("\(heading) Expected \(prefix)"), message)
                XCTAssertFalse(toggle.exists)
            case .expanded(let prefix, let includes, let fullList):
                XCTAssertTrue(message.hasPrefix("\(heading) Expected \(prefix)"), message)
                guard toggle.exists else { return XCTFail(message) }
                assertExpansion(toggle: toggle, full: full, message: message, includes: includes, fullList: fullList)
            }

            if let absentRepair {
                XCTAssertTrue(message.contains("no safe repair") || message.contains("No repair was found"), message)
                let visible = app.staticTexts.matching(NSPredicate(format: "label == %@", "error: " + message)).firstMatch
                XCTAssertTrue(visible.exists)
                XCTAssertFalse(app.buttons[absentRepair].exists)
            }
            XCTAssertEqual(editor.value as? String, source)
        }
    }

    @MainActor
    private func assertExpansion(toggle: XCUIElement, full: XCUIElement, message: String,
                                 includes: [String], fullList: String?) {
        let showTitle = toggle.label
        guard let omitted = message.firstMatch(of: /or ([0-9]+) more\./),
              let omittedCount = Int(omitted.1) else { return XCTFail(message) }
        XCTAssertEqual(showTitle, "Show all \(omittedCount + 4) expected tokens")
        toggle.tap()
        guard full.waitForExistence(timeout: 5) else { return XCTFail(message) }
        let expanded = full.label
        // A quoted comma is a token, so count labels rather than separators.
        let labels = expanded.matches(of: /“[^”]+”|\b(?:identifier|unsigned integer|unsigned real|string literal)\b/)
        XCTAssertEqual(labels.count, omittedCount + 4, expanded)
        XCTAssertTrue(expanded.contains(", or "), expanded)
        XCTAssertFalse(expanded.contains("unsigned_integer"), expanded)
        for token in includes {
            XCTAssertTrue(expanded.contains("“\(token)”"), expanded)
        }
        if let fullList { XCTAssertEqual(expanded, fullList) }
        toggle.tap()
        XCTAssertTrue(full.waitForNonExistence(timeout: 5))
        XCTAssertEqual(toggle.label, showTitle)
    }
}
