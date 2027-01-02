import XCTest

final class PadEditingTests: XCTestCase {
    @MainActor
    func testCreateEditRepairAndReopenDocument() throws {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "DOT graph")

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        replaceText(in: editor, app: app, with: "digraph { a -> b }")
        XCTAssertTrue(app.buttons["a"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 10))
        let export = app.buttons["Export"]
        XCTAssertTrue(export.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(export.isEnabled)

        replaceText(in: editor, app: app, with: "digraph { a -> b")
        let repair = app.buttons["Insert “}”"]
        XCTAssertTrue(repair.waitForExistence(timeout: 10), app.debugDescription)
        repair.tap()
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(editor.value as? String, "digraph { a -> b}")

        let title = (app.navigationBars.firstMatch.identifier as NSString).deletingPathExtension
        app.buttons["CloseDocument"].tap()
        let saved = app.cells[title + ", dot"]
        XCTAssertTrue(saved.waitForExistence(timeout: 15), app.debugDescription)
        saved.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        XCTAssertEqual(editor.value as? String, "digraph { a -> b}")
    }

    @MainActor
    func testMarkdownMetadataRepairUndoPreviewAndReopen() throws {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Markdown document")
        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let broken = "---\ntitle: Hidden metadata\ntags: [one\n---\n\n# iPad authoring\n\nBody with **strong**.\n"
        replaceText(in: editor, app: app, with: broken)
        let preview = app.webViews.firstMatch
        XCTAssertTrue(preview.staticTexts["iPad authoring"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(preview.staticTexts["Hidden metadata"].exists)
        let repair = app.buttons["Insert “]”"]
        XCTAssertTrue(repair.waitForExistence(timeout: 15), app.debugDescription)
        repair.tap()
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15), app.debugDescription)
        let repaired = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(repaired.contains("tags: [one]"))
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(preview.staticTexts["iPad authoring"].waitForExistence(timeout: 15))
        app.buttons["UndoEdit"].tap()
        XCTAssertEqual(editor.value as? String, broken)
        XCTAssertTrue(repair.waitForExistence(timeout: 15))
        app.buttons["RedoEdit"].tap()
        XCTAssertEqual(editor.value as? String, repaired)
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15))
        let title = (app.navigationBars.firstMatch.identifier as NSString).deletingPathExtension
        app.buttons["CloseDocument"].tap()
        let saved = app.cells[title + ", md"]
        XCTAssertTrue(saved.waitForExistence(timeout: 20), app.debugDescription)
        saved.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 20))
        XCTAssertEqual(editor.value as? String, repaired)
        XCTAssertTrue(preview.staticTexts["iPad authoring"].waitForExistence(timeout: 20))
    }

    @MainActor
    func testPascalRepairUndoRedoAndReopen() throws {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")

        let editor = app.textViews["SourceEditor"]
        let noProblems = app.staticTexts["No problems"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(noProblems.waitForExistence(timeout: 15), app.debugDescription)

        let broken = "program Trial;\nbegin\nend"
        replaceText(in: editor, app: app, with: broken)
        XCTAssertEqual(editor.value as? String, broken)
        let repair = app.buttons["Insert “.”"]
        XCTAssertTrue(repair.waitForExistence(timeout: 15), app.debugDescription)
        repair.tap()
        let repaired = broken + "."
        XCTAssertEqual(editor.value as? String, repaired)
        XCTAssertTrue(noProblems.waitForExistence(timeout: 15), app.debugDescription)

        app.buttons["UndoEdit"].tap()
        XCTAssertEqual(editor.value as? String, broken)
        XCTAssertTrue(repair.waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["RedoEdit"].tap()
        XCTAssertEqual(editor.value as? String, repaired)
        XCTAssertTrue(noProblems.waitForExistence(timeout: 15), app.debugDescription)

        let title = (app.navigationBars.firstMatch.identifier as NSString).deletingPathExtension
        app.buttons["CloseDocument"].tap()
        // Files may display the extension as part of the Pascal filename.
        let saved = app.cells.matching(NSPredicate(format: "identifier IN %@",
            [title + ", pas", title + ".pas, pas"])).firstMatch
        guard saved.waitForExistence(timeout: 20) else {
            return XCTFail(app.debugDescription)
        }
        saved.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(editor.value as? String, repaired)
        XCTAssertTrue(noProblems.waitForExistence(timeout: 15), app.debugDescription)
    }

    @MainActor
    func testPascalProblemShowsMissingBracketSpelling() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        guard editor.waitForExistence(timeout: 30) else { return XCTFail(app.debugDescription) }

        let source = "program M; var a: array[1..2] of integer; begin a[1:= 42 end."
        editor.tap()
        for _ in 0..<2 where editor.value as? String != source {
            editor.typeKey("a", modifierFlags: .command)
            editor.typeText(source)
        }
        guard editor.value as? String == source else { return XCTFail(app.debugDescription) }

        let problem = app.buttons["Problem-pascal.syntax.0"]
        guard problem.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(problem.label, "Missing “]”.")
        XCTAssertTrue(app.staticTexts["warning: Missing “]”."].exists)

        let repair = app.buttons["Insert “]”"]
        guard repair.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        repair.tap()
        XCTAssertEqual(editor.value as? String, source.replacingOccurrences(of: "a[1:", with: "a[1]:"))
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15))
    }

    @MainActor
    func testPastingMalformedFixedArrayDemoShowsAndRepairsMissingBracket() {
        let app = XCUIApplication()
        app.launch()
        guard let source = createMalformedFixedArrayDemo(in: app) else { return }
        assertFixedArrayBracketRepair(in: app, source: source)
    }

    @MainActor
    func testOpeningMalformedFixedArrayDemoFromFilesShowsDiagnosticBeforeEditing() {
        let app = XCUIApplication()
        app.launch()
        guard let source = createMalformedFixedArrayDemo(in: app) else { return }
        guard saveAndReopenPascalDocumentFromFiles(in: app) else { return }

        XCTAssertEqual(app.textViews["SourceEditor"].value as? String, source)
        assertFixedArrayBracketRepair(in: app, source: source)
    }

    @MainActor
    func testOpeningDataTypesDemoWithMissingPeriodRepairsBeforeTrailingNewline() {
        let app = XCUIApplication()

        let repaired = dataTypesDemo
        let source = String(repaired.dropLast(2)) + "\n"
        guard openPascalFixture(in: app, named: "DataTypesDemo", source: source) else { return }
        assertDataTypesPeriodRepair(in: app, source: source, repaired: repaired)
    }

    @MainActor
    func testPastingDataTypesDemoWithMissingPeriodPreservesNewlineAndQuotes() {
        let app = XCUIApplication()
        let repaired = dataTypesDemo
        let source = String(repaired.dropLast(2)) + "\n"
        guard openPascalFixture(in: app, named: "DataTypesDemo", source: source),
              copyIntoNewPascalDocument(in: app, source: source) else { return }
        assertDataTypesPeriodRepair(in: app, source: source, repaired: repaired)
    }

    @MainActor
    func testOpeningControlFlowDemoRepairsMissingCaseLabelColon() {
        let app = XCUIApplication()
        let source = controlFlowDemoWithoutCaseColon
        guard openPascalFixture(in: app, named: "ControlFlowDemo", source: source) else { return }
        assertControlFlowCaseColonRepair(in: app, source: source)
    }

    @MainActor
    func testPastingControlFlowDemoRepairsMissingCaseLabelColon() {
        let app = XCUIApplication()
        let source = controlFlowDemoWithoutCaseColon
        guard openPascalFixture(in: app, named: "ControlFlowDemo", source: source),
              copyIntoNewPascalDocument(in: app, source: source) else { return }
        assertControlFlowCaseColonRepair(in: app, source: source)
    }

    @MainActor
    func testOpeningSubroutinesDemoDiagnosesMisplacedVariableSectionBeforeEditing() {
        let app = XCUIApplication()
        let source = subroutinesDemoWithMisplacedVar
        guard openPascalFixture(in: app, named: "SubroutinesDemo", source: source) else { return }
        assertSubroutinesMisplacedVarDiagnostic(in: app, source: source)
    }

    @MainActor
    func testPastingSubroutinesDemoDiagnosesMisplacedVariableSection() {
        let app = XCUIApplication()
        let source = subroutinesDemoWithMisplacedVar
        guard openPascalFixture(in: app, named: "SubroutinesDemo", source: source),
              copyIntoNewPascalDocument(in: app, source: source) else { return }
        assertSubroutinesMisplacedVarDiagnostic(in: app, source: source)
    }

    private var subroutinesDemoWithMisplacedVar: String {
        """
        program SubroutinesDemo;

        { Procedure with pass-by-reference (var) }
        procedure Swap(var A, B: integer);
        var
          Temp: integer;
        begin
          Temp := A;
          A := B;
          B := Temp;
        end;

        { Function returning a value }
        function Factorial(N: integer): longint;
        var
          i: integer;
          Res: longint;
        begin
          Res := 1;
          for i := 2 to N do
            Res := Res * i;
          Factorial := Res; { Assign return value to function name (or Result in modern modes) }
        end;

        var
          X, Y: integer;

        begin
          X := 10;
          Y := 25;
          Swap(X, Y);
          writeln('After swap: X = ', X, ', Y = ', Y);
          writeln('5! = ', Factorial(5));
        end.

        """
    }

    @MainActor
    private func assertSubroutinesMisplacedVarDiagnostic(in app: XCUIApplication, source: String) {
        let editor = app.textViews["SourceEditor"]
        XCTAssertEqual(editor.value as? String, source)
        let problem = app.buttons["Problem-pascal.syntax.0"]
        guard problem.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(problem.label, "Variable declarations must precede procedure and function declarations in this block.")
        XCTAssertEqual(app.staticTexts["ProblemExcerpt-pascal.syntax.0-25"].label, "var")
        let range = app.descendants(matching: .any)["ProblemRange-pascal.syntax.0-25"].firstMatch
        XCTAssertEqual(range.label, "Underlined var")
        XCTAssertEqual(editor.value as? String, source)
    }

    private var controlFlowDemoWithoutCaseColon: String {
        """
         program ControlFlowDemo;

        var
          i, Sum: integer;
          Grade: char;

        begin
          { For loop: calculate sum of 1 to 10 }
          Sum := 0;
          for i := 1 to 10 do
            Sum := Sum + i;
          writeln('Sum 1..10 = ', Sum);

          { Repeat-Until loop: runs at least once }
          i := 5;
          repeat
            write(i, ' ');
            i := i - 1;
          until i = 0;
          writeln;

          { Case statement }
          Grade := 'B';
          case Grade of
            'A' writeln('Excellent');
            'B', 'C': writeln('Good');
            'D': writeln('Needs Improvement');
          else
            writeln('Invalid Grade');
          end;
        end.

        """
    }

    @MainActor
    private func assertControlFlowCaseColonRepair(in app: XCUIApplication, source: String) {
        let editor = app.textViews["SourceEditor"]
        XCTAssertEqual(editor.value as? String, source)
        let problem = app.buttons["Problem-pascal.syntax.0"]
        guard problem.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(problem.label, "Missing “:”.")
        let excerpt = app.staticTexts["ProblemExcerpt-pascal.syntax.0-25"]
        XCTAssertTrue(excerpt.label.hasSuffix("'A' writeln('Excellent');"), excerpt.label)

        let repair = app.buttons["Insert “:”"]
        guard repair.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        repair.tap()
        let repaired = source.replacingOccurrences(of: "'A' writeln", with: "'A' :writeln")
        XCTAssertEqual(editor.value as? String, repaired)
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15), app.debugDescription)
    }

    private var dataTypesDemo: String {
        """
        program DataTypesDemo;

        type
          TDay = (Mon, Tue, Wed, Thu, Fri, Sat, Sun);
          TDays = set of TDay;

          TStudent = record
            ID: integer;
            Name: string[50];
            Scores: array[1..3] of real;
          end;

        var
          Weekend: TDays;
          Today: TDay;
          Student: TStudent;
          Avg: real;

        begin
          { Set membership check }
          Weekend := [Sat, Sun];
          Today := Sat;
          if Today in Weekend then
            writeln('It is the weekend!');

          { Record initialization }
          Student.ID := 101;
          Student.Name := 'Ada Lovelace';
          Student.Scores[1] := 95.5;
          Student.Scores[2] := 98.0;
          Student.Scores[3] := 100.0;

          Avg := (Student.Scores[1] + Student.Scores[2] + Student.Scores[3]) / 3.0;
          writeln(Student.Name, ' (ID ', Student.ID, ') Average: ', Avg:0:2);
        end.

        """
    }

    @MainActor
    private func openPascalFixture(in app: XCUIApplication, named name: String, source: String) -> Bool {
        let title = name + "-" + UUID().uuidString
        app.launchEnvironment["MODEDIT_UI_TEST_PASCAL_FILE"] = title + ".pas"
        app.launchEnvironment["MODEDIT_UI_TEST_PASCAL_SOURCE"] = source
        app.launch()
        return openPascalDocumentFromFiles(in: app, title: title)
    }

    @MainActor
    private func assertDataTypesPeriodRepair(in app: XCUIApplication, source: String, repaired: String) {
        let editor = app.textViews["SourceEditor"]
        XCTAssertEqual(editor.value as? String, source)
        let problem = app.buttons["Problem-pascal.syntax.0"]
        guard problem.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(problem.label, "Missing “.”.")
        let excerpt = app.staticTexts["ProblemExcerpt-pascal.syntax.0-35"]
        XCTAssertEqual(excerpt.label, "end")
        XCTAssertFalse(app.staticTexts["ProblemExcerpt-pascal.syntax.0-36"].exists)

        let repair = app.buttons["Insert “.”"]
        guard repair.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        repair.tap()
        XCTAssertEqual(editor.value as? String, repaired)
        let noProblems = app.staticTexts["No problems"]
        XCTAssertTrue(noProblems.waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["UndoEdit"].tap()
        XCTAssertEqual(editor.value as? String, source)
        XCTAssertTrue(problem.waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["RedoEdit"].tap()
        XCTAssertEqual(editor.value as? String, repaired)
        XCTAssertTrue(noProblems.waitForExistence(timeout: 15), app.debugDescription)
    }

    @MainActor
    private func saveAndReopenPascalDocumentFromFiles(in app: XCUIApplication) -> Bool {
        let title = (app.navigationBars.firstMatch.identifier as NSString).deletingPathExtension
        let close = app.buttons["CloseDocument"]
        close.tap()
        guard close.waitForNonExistence(timeout: 15) else {
            XCTFail(app.debugDescription)
            return false
        }

        // Start a new app process so diagnosing the file cannot depend on
        // the parser session that saw the pasted fixture.
        app.terminate()
        app.launch()
        return openPascalDocumentFromFiles(in: app, title: title)
    }

    @MainActor
    private func openPascalDocumentFromFiles(in app: XCUIApplication, title: String) -> Bool {
        let file = app.cells.matching(NSPredicate(format: "identifier IN %@",
            [title + ", pas", title + ".pas, pas"]))
        if !file.firstMatch.isHittable {
            let search = app.buttons["Search"]
            guard search.waitForExistence(timeout: 10) else {
                XCTFail(app.debugDescription)
                return false
            }
            search.tap()
            let field = app.searchFields.firstMatch
            guard field.waitForExistence(timeout: 5) else {
                XCTFail(app.debugDescription)
                return false
            }
            field.typeText(title)
            let filter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Name Contains")).firstMatch
            guard filter.waitForExistence(timeout: 5) else {
                XCTFail(app.debugDescription)
                return false
            }
            filter.tap()
        }
        guard file.firstMatch.waitForExistence(timeout: 15) else {
            XCTFail(app.debugDescription)
            return false
        }
        // Files search can find same-named documents in iCloud and on-device.
        let local = file.matching(NSPredicate(format: "label CONTAINS %@", "On My iPad")).firstMatch
        (local.exists ? local : file.firstMatch).tap()

        let editor = app.textViews["SourceEditor"]
        guard editor.waitForExistence(timeout: 30) else {
            XCTFail(app.debugDescription)
            return false
        }
        return true
    }

    @MainActor
    private func createMalformedFixedArrayDemo(in app: XCUIApplication) -> String? {
        // Keep the full demo in the test so both tests can create their own
        // malformed document without preinstalled files.
        let source = """
        program FixedArrayDemo;

        type
          { Index range can include negative numbers }
          TTemperatureLog = array[-2..2] of real;

        var
          Temps: TTemperatureLog;
          DayOffset: integer;
          Total: real;

        begin
          Temps[-2 := 18.5;
          Temps[-1] := 19.0;
          Temps[0]  := 21.2; { Today }
          Temps[1]  := 20.8;
          Temps[2]  := 22.0;

          Total := 0.0;
          for DayOffset := -2 to 2 do
          begin
            writeln('Day ', DayOffset:2, ': ', Temps[DayOffset]:0:1, ' C');
            Total := Total + Temps[DayOffset];
          end;

          writeln('5-Day Average: ', (Total / 5.0):0:2, ' C');
        end.

        """

        // Copy from the app itself because the device restricts clipboard
        // access from the XCTest runner process.
        createDocument(in: app, named: "Markdown document")
        let editor = app.textViews["SourceEditor"]
        guard editor.waitForExistence(timeout: 30) else {
            XCTFail(app.debugDescription)
            return nil
        }
        editor.tap()
        for _ in 0..<2 where editor.value as? String != source {
            editor.typeKey("a", modifierFlags: .command)
            editor.typeText(source)
        }
        guard editor.value as? String == source else {
            XCTFail("Could not enter the paste fixture.")
            return nil
        }
        return copyIntoNewPascalDocument(in: app, source: source) ? source : nil
    }

    @MainActor
    private func copyIntoNewPascalDocument(in app: XCUIApplication, source: String) -> Bool {
        let editor = app.textViews["SourceEditor"]
        guard editor.value as? String == source else {
            XCTFail("The source to copy does not match the fixture.")
            return false
        }
        editor.tap()
        editor.typeKey("a", modifierFlags: .command)
        editor.typeKey("c", modifierFlags: .command)
        app.buttons["CloseDocument"].tap()
        guard editor.waitForNonExistence(timeout: 15) else {
            XCTFail(app.debugDescription)
            return false
        }

        createDocument(in: app, named: "Pascal source")
        guard editor.waitForExistence(timeout: 30) else {
            XCTFail(app.debugDescription)
            return false
        }
        let noProblems = app.staticTexts["No problems"]
        guard noProblems.waitForExistence(timeout: 15) else {
            XCTFail(app.debugDescription)
            return false
        }

        editor.tap()
        editor.typeKey("a", modifierFlags: .command)
        editor.typeKey("v", modifierFlags: .command)
        guard editor.value as? String == source else {
            XCTFail("Could not paste the fixture.")
            return false
        }
        return true
    }

    @MainActor
    private func assertFixedArrayBracketRepair(in app: XCUIApplication, source: String) {
        let editor = app.textViews["SourceEditor"]
        let problem = app.buttons["Problem-pascal.syntax.0"]
        guard problem.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(problem.label, "Missing “]”.")
        XCTAssertTrue(app.staticTexts["ProblemExcerpt-pascal.syntax.0-13"].exists)

        let repair = app.buttons["Insert “]”"]
        guard repair.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        repair.tap()
        XCTAssertEqual(editor.value as? String, source.replacingOccurrences(of: "Temps[-2 :=", with: "Temps[-2 ]:="))
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15), app.debugDescription)
    }

    @MainActor
    func testPascalProblemAndRepairShowAuthoredOperator() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        guard editor.waitForExistence(timeout: 30) else { return XCTFail(app.debugDescription) }
        let source = "program M; var a: array[1..2] of integer; begin a[1+] := 42 end."
        editor.tap()
        for _ in 0..<2 where editor.value as? String != source {
            editor.typeKey("a", modifierFlags: .command)
            editor.typeText(source)
        }
        guard editor.value as? String == source else { return XCTFail(app.debugDescription) }

        let problem = app.buttons["Problem-pascal.syntax.0"]
        guard problem.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(problem.label, "Unexpected “+”.")
        XCTAssertTrue(app.staticTexts["warning: Unexpected “+”."].exists)

        let repair = app.buttons["Remove “+”"]
        guard repair.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        repair.tap()
        XCTAssertEqual(editor.value as? String, source.replacingOccurrences(of: "1+", with: "1"))
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15))
    }

    @MainActor
    func testPascalGoToDefinitionSelectsDeclaration() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")

        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        // Stop typing at the reference to exercise navigation during an edit
        // without depending on font metrics or the current scroll position.
        let source = "program Trial;\nvar counter: Integer;\nbegin\ncounter := counter"
        replaceText(in: editor, app: app, with: source)
        XCTAssertEqual(editor.value as? String, source)

        let definition = app.buttons.matching(NSPredicate(format: "identifier == %@ AND enabled == true",
            "GoToDefinition")).firstMatch
        guard definition.waitForExistence(timeout: 15) else {
            return XCTFail(app.debugDescription)
        }
        definition.tap()
        guard !app.alerts["No definition found"].exists else {
            return XCTFail("The Pascal reference did not resolve.")
        }

        // Typing replaces the selected declaration name, leaving the reference intact.
        editor.typeText("total")
        XCTAssertEqual(editor.value as? String, source.replacingOccurrences(of: "var counter:", with: "var total:"))
    }

    @MainActor
    func testPascalFindReferencesRevealsSelectedUsage() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")

        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let source = "program Trial;\nvar counter: Integer;\nbegin\ncounter := counter"
        replaceText(in: editor, app: app, with: source)
        XCTAssertEqual(editor.value as? String, source)

        let command = app.buttons.matching(NSPredicate(format: "identifier == %@ AND enabled == true",
            "FindReferences")).firstMatch
        guard command.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        command.tap()
        let firstUse = app.buttons["PascalReference-4:1"]
        XCTAssertTrue(firstUse.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["PascalReference-4:12"].exists, app.debugDescription)
        XCTAssertFalse(app.buttons["PascalReference-2:5"].exists)
        firstUse.tap()
        XCTAssertTrue(firstUse.waitForNonExistence(timeout: 10))
        XCTAssertEqual(editor.value as? String, source)
        editor.typeText("total")
        XCTAssertEqual(editor.value as? String, source.replacingOccurrences(of: "counter := counter", with: "total := counter"))
    }

    @MainActor
    func testPascalRenameUndoAndRedo() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")

        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let source = "program Trial; var counter: Integer;\nbegin counter := counter end."
        replaceText(in: editor, app: app, with: source)
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15), app.debugDescription)

        // Select the declaration on the first line, away from the keyboard.
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 205, dy: 21)).doubleTap()
        app.buttons["RenameSymbol"].tap()
        let prompt = app.alerts["Rename Symbol"]
        guard prompt.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        let name = prompt.textFields.firstMatch
        XCTAssertEqual(name.value as? String, "counter")
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 7) + "total")
        prompt.buttons["Rename"].tap()

        let renamed = source.replacingOccurrences(of: "counter", with: "total")
        let renamedValue = NSPredicate(format: "value == %@", renamed)
        expectation(for: renamedValue, evaluatedWith: editor)
        waitForExpectations(timeout: 15)
        app.buttons["UndoEdit"].tap()
        XCTAssertEqual(editor.value as? String, source)
        app.buttons["RedoEdit"].tap()
        XCTAssertEqual(editor.value as? String, renamed)
    }

    @MainActor
    func testPascalSymbolInformationShowsProviderHover() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")

        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let command = app.buttons.matching(NSPredicate(format: "identifier == %@ AND enabled == true",
            "PascalSymbolInformation")).firstMatch
        let information = app.alerts["Symbol Information"]

        let completeProgram = "program Trial; begin end."
        replaceText(in: editor, app: app, with: completeProgram)
        guard command.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        command.tap()
        XCTAssertTrue(information.staticTexts["No Pascal symbol at this position."].waitForExistence(timeout: 10))
        information.buttons["OK"].tap()
        XCTAssertEqual(editor.value as? String, completeProgram)

        let source = "program Trial;\nvar counter: Integer;\nbegin\ncounter := counter"
        replaceText(in: editor, app: app, with: source)
        XCTAssertEqual(editor.value as? String, source)
        guard command.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        command.tap()
        XCTAssertTrue(information.staticTexts["variable counter"].waitForExistence(timeout: 10), app.debugDescription)
        information.buttons["OK"].tap()
        XCTAssertEqual(editor.value as? String, source)
    }

    @MainActor
    func testPascalOutlineRevealsLocalDeclaration() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")

        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let source = """
        program Trial;
        var counter: Integer;
        procedure Work;
        var localCount: Integer;
        begin localCount := 1 end;
        begin counter := 2; Work end.
        """
        replaceText(in: editor, app: app, with: source)
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["PascalDocumentOutline"].tap()

        let declaration = app.buttons["PascalDeclaration-4:5"]
        guard declaration.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(app.buttons["PascalDeclaration-2:5"].exists)
        XCTAssertTrue(app.buttons["PascalDeclaration-3:11"].exists)
        XCTAssertFalse(app.buttons["PascalDeclaration-5:7"].exists)
        declaration.tap()
        XCTAssertTrue(declaration.waitForNonExistence(timeout: 10))
        XCTAssertEqual(editor.value as? String, source)
        editor.typeText("localTotal")
        XCTAssertEqual(editor.value as? String,
                       source.replacingOccurrences(of: "var localCount:", with: "var localTotal:"))
    }

    @MainActor
    func testPascalFoldAndUnfoldPreserveSource() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")

        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let source = """
        program Trial;
        procedure Work;
        var hiddenValue: Integer;
        begin
          hiddenValue := 123
        end;
        begin
          Work
        end.
        """
        replaceText(in: editor, app: app, with: source)
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["PascalDocumentOutline"].tap()
        let routine = app.buttons["PascalDeclaration-2:11"]
        guard routine.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        routine.tap()
        XCTAssertTrue(routine.waitForNonExistence(timeout: 10))

        app.buttons["FoldPascalSyntax"].tap()
        let unfold = app.buttons["UnfoldPascalSyntax"]
        guard unfold.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(editor.value as? String, source)
        let folded = XCTAttachment(screenshot: editor.screenshot())
        folded.name = "Folded Pascal procedure"
        folded.lifetime = .keepAlways
        add(folded)

        unfold.tap()
        XCTAssertTrue(unfold.waitForNonExistence(timeout: 10))
        XCTAssertEqual(editor.value as? String, source)
        let unfolded = XCTAttachment(screenshot: editor.screenshot())
        unfolded.name = "Unfolded Pascal procedure"
        unfolded.lifetime = .keepAlways
        add(unfolded)
    }

    @MainActor
    func testPascalExpandSelectionGrowsThroughParserRanges() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")

        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let routine = "procedure Work;\nbegin\nend"
        let source = "program Trial;\n" + routine + ";\nbegin Work end."
        replaceText(in: editor, app: app, with: source)
        let expand = app.buttons["ExpandPascalSelection"]
        let outline = app.buttons["PascalDocumentOutline"]
        let declaration = app.buttons["PascalDeclaration-2:11"]

        // Replacing the selection proves its exact bounds without relying on
        // screen coordinates or UIKit’s selection handles.
        for (steps, selected) in [(1, "procedure Work"), (2, routine)] {
            guard app.staticTexts["No problems"].waitForExistence(timeout: 15) else {
                return XCTFail(app.debugDescription)
            }
            outline.tap()
            guard declaration.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
            declaration.tap()
            XCTAssertTrue(declaration.waitForNonExistence(timeout: 10))
            for _ in 0..<steps { expand.tap() }
            XCTAssertEqual(editor.value as? String, source)
            editor.typeText("Chosen")
            XCTAssertEqual(editor.value as? String, source.replacingOccurrences(of: selected, with: "Chosen"))
            app.buttons["UndoEdit"].tap()
            XCTAssertEqual(editor.value as? String, source)
        }
    }

    @MainActor
    func testPascalRoutineHeaderStaysVisibleWhileScrolling() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")

        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let body = (1...80).map { "{ row \($0) }" }.joined(separator: "\n")
        let source = "program Trial;\nprocedure Work;\nbegin\n" + body + "\nend;\nbegin Work end."
        replaceText(in: editor, app: app, with: source)
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 20), app.debugDescription)
        app.buttons["PascalDocumentOutline"].tap()
        let routine = app.buttons["PascalDeclaration-2:11"]
        guard routine.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        routine.tap()
        XCTAssertTrue(routine.waitForNonExistence(timeout: 10))

        let top = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let bottom = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        bottom.press(forDuration: 0.1, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.1)
        let heading = app.staticTexts["PascalStickyRoutine"]
        guard heading.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(heading.label, "procedure Work")
        let initialY = heading.frame.minY

        bottom.press(forDuration: 0.1, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertEqual(heading.label, "procedure Work")
        XCTAssertEqual(heading.frame.minY, initialY, accuracy: 1)
        XCTAssertEqual(editor.value as? String, source)
    }

    @MainActor
    func testPascalCSTNodeRevealsOriginalSource() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")

        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let source = "program Trial;\nprocedure Work;\nbegin end;\nbegin Work end."
        replaceText(in: editor, app: app, with: source)
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["PascalDocumentOutline"].tap()
        let declaration = app.buttons["PascalDeclaration-2:11"]
        guard declaration.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        declaration.tap()
        app.buttons["PascalSyntaxTree"].tap()
        XCTAssertTrue(app.staticTexts["Pascal CST"].waitForExistence(timeout: 10))
        let tree = app.scrollViews["PascalCSTList"]
        let top = tree.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.20))
        let bottom = tree.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.72))
        let branch = app.buttons["PascalCSTBranch-procedure_declaration-2:1"].firstMatch
        for _ in 0..<3 where !branch.isHittable {
            top.press(forDuration: 0.1, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        let header = app.buttons["PascalCSTNode-procedure_introduction-2:1"].firstMatch
        guard branch.waitForExistence(timeout: 10), header.exists else { return XCTFail(app.debugDescription) }
        branch.tap()
        XCTAssertTrue(header.waitForNonExistence(timeout: 5))
        branch.tap()
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        header.tap()
        let covered = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND value == %@",
            "PascalToken-", "Current source selection"))
        XCTAssertTrue(covered["PascalToken-2:1"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(covered["PascalToken-2:11"].exists)
        XCTAssertTrue(app.staticTexts["Pascal CST"].exists)

        // The inspector is read-only. Typing afterwards proves the exact range
        // selected by the node without relying on selection handle coordinates.
        XCTAssertEqual(editor.value as? String, source)
        editor.typeText("procedure Other")
        XCTAssertEqual(editor.value as? String, source.replacingOccurrences(of: "procedure Work", with: "procedure Other"))
    }

    @MainActor
    func testPascalCaretHighlightsCSTWithoutLeavingEditor() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")

        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let source = "program Trial;\nprocedure Work;\nbegin end;\nbegin Work end."
        replaceText(in: editor, app: app, with: source)
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["PascalSyntaxTree"].tap()
        XCTAssertTrue(app.staticTexts["Pascal CST"].waitForExistence(timeout: 10))

        let highlighted = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND value == %@",
            "PascalCSTNode-", "Current source selection")).firstMatch
        guard highlighted.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(highlighted.identifier.hasSuffix("-4:15"), highlighted.debugDescription)

        // Move the caret to the program header without touching the inspector.
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 105, dy: 21)).tap()
        let separator = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@ AND value == %@",
            "PascalCSTNode-", "-1:14", "Current source selection")).firstMatch
        guard separator.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(separator.label.contains("SEMICOLON"), separator.debugDescription)
        let token = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND value == %@", "PascalToken-1:14", "Current source selection"))
            .firstMatch
        XCTAssertTrue(token.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(editor.value as? String, source)

        // Type without refocusing the source view after the inspector follows.
        editor.typeText("X")
        guard let edited = editor.value as? String else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(edited.split(separator: "\n").first?.contains("X") == true)
        XCTAssertTrue(app.staticTexts["Pascal CST"].exists)
    }

    @MainActor
    func testPascalTokenStreamRevealsSourceAndHighlightsCST() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")

        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let source = "program Trial;\nprocedure Work;\nbegin end;\nbegin Work end."
        replaceText(in: editor, app: app, with: source)
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["PascalSyntaxTree"].tap()
        XCTAssertTrue(app.staticTexts["Token Stream"].waitForExistence(timeout: 10), app.debugDescription)

        let end = app.buttons["PascalToken-4:12"]
        guard end.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        end.tap()
        let node = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@ AND value == %@",
            "PascalCSTNode-", "-4:12", "Current source selection")).firstMatch
        XCTAssertTrue(node.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(node.label.contains("END"))
        XCTAssertEqual(editor.value as? String, source)
        editor.typeText("END")
        XCTAssertEqual(editor.value as? String, String(source.dropLast(4)) + "END.")
    }

    @MainActor
    func testPascalRecoveryShowsMissingTokenAtInsertionPoint() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let broken = "program Trial;\nbegin\nend"
        replaceText(in: editor, app: app, with: broken)
        XCTAssertTrue(app.buttons["Insert “.”"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["PascalSyntaxTree"].tap()

        let missing = app.buttons["PascalToken-Missing-3:4"].firstMatch
        guard missing.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(missing.label.contains("Missing  ."), missing.debugDescription)
        missing.tap()
        XCTAssertTrue(app.buttons["PascalCST-Missing-3:4"].firstMatch.exists)
        XCTAssertEqual(editor.value as? String, broken)
        editor.typeText(".")
        XCTAssertEqual(editor.value as? String, broken + ".")
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15))
        XCTAssertTrue(missing.waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testPascalRecoveryShowsSkippedTokenAtOriginalRange() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let broken = "program Demo; + type R = record Value: integer end; var x: R; begin x.Value := 1 end."
        replaceText(in: editor, app: app, with: broken)
        app.buttons["PascalSyntaxTree"].tap()

        let skipped = app.buttons["PascalCST-Skipped-1:15"].firstMatch
        let tree = app.scrollViews["PascalCSTList"]
        guard tree.waitForExistence(timeout: 20) else { return XCTFail(app.debugDescription) }
        for _ in 0..<4 where !skipped.isHittable { tree.swipeDown(velocity: .fast) }
        guard skipped.isHittable else { return XCTFail(app.debugDescription) }
        skipped.tap()

        let token = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND value == %@",
            "PascalToken-Skipped-1:15", "Current source selection")).firstMatch
        guard token.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(token.label.contains("Skipped  \"+\""), token.debugDescription)
        XCTAssertEqual(editor.value as? String, broken)
        editor.typeText(" ")
        XCTAssertEqual(editor.value as? String, broken.replacingOccurrences(of: "+", with: " "))
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15))
        XCTAssertTrue(token.waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testPascalGhostPeriodAppliesByTapAndUndoRestoresHint() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let broken = "program Trial;\nbegin\nend"
        replaceText(in: editor, app: app, with: broken)

        let hint = app.buttons["PascalRecoveryHint-\(broken.utf16.count)"]
        guard hint.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(hint.label, "insert .")
        let insertion = app.descendants(matching: .any)["ProblemRange-pascal.syntax.0-3"].firstMatch
        XCTAssertTrue(insertion.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(insertion.label, "Insertion point")
        XCTAssertEqual(app.staticTexts["ProblemExcerpt-pascal.syntax.0-3"].label, "end")
        XCTAssertEqual(editor.value as? String, broken)
        let screenshot = XCTAttachment(screenshot: editor.screenshot())
        screenshot.name = "Virtual Pascal period at EOF"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        hint.tap()
        XCTAssertTrue(hint.waitForNonExistence(timeout: 10))
        XCTAssertEqual(editor.value as? String, broken + ".")
        app.buttons["UndoEdit"].tap()
        XCTAssertEqual(editor.value as? String, broken)
        XCTAssertTrue(hint.waitForExistence(timeout: 15))
        let redo = app.buttons["RedoEdit"]
        (redo.exists ? redo : app.buttons["assistantRedo"]).tap()
        XCTAssertEqual(editor.value as? String, broken + ".")
        XCTAssertTrue(hint.waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testPascalGhostColonAppliesProviderEditAtOriginalRange() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let broken = "program Demo;\ntype R = record Value integer end;\nvar x: R;\nbegin x.Value := 1 end."
        replaceText(in: editor, app: app, with: broken)

        let hint = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label == %@", "PascalRecoveryHint-", "insert :")).firstMatch
        guard hint.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(editor.value as? String, broken)
        let screenshot = XCTAttachment(screenshot: editor.screenshot())
        screenshot.name = "Virtual Pascal colon between source tokens"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        hint.tap()
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15), app.debugDescription)
        guard let repaired = editor.value as? String else { return XCTFail(app.debugDescription) }
        let originalColonCount = broken.filter { $0 == ":" }.count
        XCTAssertEqual(repaired.filter { $0 == ":" }.count, originalColonCount + 1)
        XCTAssertTrue(repaired.contains("Value") && repaired.contains("integer"))
        app.buttons["UndoEdit"].tap()
        XCTAssertEqual(editor.value as? String, broken)
        XCTAssertTrue(hint.waitForExistence(timeout: 15), app.debugDescription)
    }

    @MainActor
    func testPascalDiagnosticUnderlineOpensMatchingProblem() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let broken = "program Demo; + type R = record Value: integer end; var x: R; begin x.Value := 1 end."
        replaceText(in: editor, app: app, with: broken)

        let underline = app.buttons["PascalDiagnostic-pascal.syntax.0"].firstMatch
        let problem = app.buttons["Problem-pascal.syntax.0"]
        guard underline.waitForExistence(timeout: 15), problem.exists else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(underline.label, problem.label)
        let toggle = app.buttons["ToggleProblems"]
        if toggle.exists {
            toggle.tap()
        } else {
            app.buttons["more"].tap()
            let problems = app.buttons["Problems"]
            guard problems.waitForExistence(timeout: 5) else { return XCTFail(app.debugDescription) }
            problems.tap()
        }
        XCTAssertTrue(problem.waitForNonExistence(timeout: 10))

        let screenshot = XCTAttachment(screenshot: editor.screenshot())
        screenshot.name = "Pascal diagnostic underline on skipped operator"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        underline.tap()
        let selectedProblem = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND value == %@", "Problem-pascal.syntax.0", "Selected problem")).firstMatch
        guard selectedProblem.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        let excerpt = app.staticTexts["ProblemExcerpt-pascal.syntax.0-1"]
        XCTAssertEqual(excerpt.label, broken)
        let range = app.descendants(matching: .any)["ProblemRange-pascal.syntax.0-1"].firstMatch
        XCTAssertEqual(range.label, "Underlined +")
        let problemScreenshot = XCTAttachment(screenshot: app.scrollViews["PadProblemsList"].screenshot())
        problemScreenshot.name = "Pascal Problems excerpt and range underline"
        problemScreenshot.lifetime = .keepAlways
        add(problemScreenshot)
        XCTAssertEqual(editor.value as? String, broken)

        // Typing proves that the tap selected only the provider's reported span.
        editor.typeText(" ")
        XCTAssertEqual(editor.value as? String, broken.replacingOccurrences(of: "+", with: " "))
        XCTAssertTrue(app.staticTexts["No problems"].waitForExistence(timeout: 15))
        XCTAssertTrue(underline.waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testPascalQuickFixAppearsUnderItsLinkedDiagnostic() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        // The provider identifies a declaration-order error and separately
        // offers a local fix for the missing colon.
        let broken = "program D; procedure P; begin end; var count integer; begin count := 1 end."
        replaceText(in: editor, app: app, with: broken)

        let order = app.descendants(matching: .any)["ProblemGroup-pascal.syntax.0"].firstMatch
        let missingColon = app.descendants(matching: .any)["ProblemGroup-pascal.syntax.1"].firstMatch
        let fix = missingColon.buttons["Insert “:”"]
        guard fix.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(order.exists)
        XCTAssertFalse(order.buttons["Insert “:”"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Insert “:”").count, 1)
        fix.tap()

        XCTAssertEqual(editor.value as? String, broken.replacingOccurrences(of: "count integer", with: "count :integer"))
        XCTAssertTrue(order.waitForExistence(timeout: 10))
        XCTAssertTrue(fix.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Problem-pascal.syntax.0"].label.contains("Variable declarations must precede"))
    }

    @MainActor
    func testPascalPreviousAndNextProblemRevealSourceAndWrap() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)

        let broken = "program D; procedure P; begin end; var count integer; begin count := 1 end."
        replaceText(in: editor, app: app, with: broken)
        let next = app.buttons["NextPascalProblem"]
        let previous = app.buttons["PreviousPascalProblem"]
        let first = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND value == %@", "Problem-pascal.syntax.0", "Selected problem")).firstMatch
        let second = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND value == %@", "Problem-pascal.syntax.1", "Selected problem")).firstMatch
        guard app.buttons["Problem-pascal.syntax.1"].waitForExistence(timeout: 15) else {
            return XCTFail(app.debugDescription)
        }

        next.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10), app.debugDescription)
        next.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 10), app.debugDescription)
        previous.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10), app.debugDescription)
        previous.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(first.exists)
        XCTAssertEqual(editor.value as? String, broken)

        // Typing proves that navigation moved the caret to the provider’s
        // insertion point rather than only highlighting the Problems row.
        editor.typeText(":")
        XCTAssertEqual(editor.value as? String, broken.replacingOccurrences(of: "count integer", with: "count :integer"))
        XCTAssertTrue(app.buttons["Problem-pascal.syntax.0"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Problem-pascal.syntax.1"].exists)
    }

    @MainActor
    func testPascalHardwareShortcutsNavigateProblemsWithEditorFocus() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)

        let broken = "program D; procedure P; begin end; var count integer; begin count := 1 end."
        editor.tap()
        editor.typeKey("a", modifierFlags: .command)
        editor.typeText(broken)
        XCTAssertEqual(editor.value as? String, broken)
        let problem = app.buttons["Problem-pascal.syntax.1"]
        guard problem.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        let toggle = app.buttons["ToggleProblems"]
        if toggle.exists {
            toggle.tap()
        } else {
            app.buttons["more"].tap()
            app.buttons["Problems"].tap()
        }
        XCTAssertTrue(problem.waitForNonExistence(timeout: 10))

        let first = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND value == %@", "Problem-pascal.syntax.0", "Selected problem")).firstMatch
        let second = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND value == %@", "Problem-pascal.syntax.1", "Selected problem")).firstMatch
        editor.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: [.command, .option])
        XCTAssertTrue(first.waitForExistence(timeout: 10), app.debugDescription)
        editor.typeKey(XCUIKeyboardKey.upArrow.rawValue, modifierFlags: [.command, .option])
        XCTAssertTrue(second.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(editor.value as? String, broken)

        // Continue typing without tapping the editor between keyboard commands.
        editor.typeText(":")
        XCTAssertEqual(editor.value as? String, broken.replacingOccurrences(of: "count integer", with: "count :integer"))
    }

    @MainActor
    func testPascalHardwareQuickFixAppliesSelectedProblemAndUndoes() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)

        let broken = "program D; procedure P; begin end; var count integer; begin count := 1 end."
        editor.tap()
        editor.typeKey("a", modifierFlags: .command)
        editor.typeText(broken)
        XCTAssertEqual(editor.value as? String, broken)
        guard app.buttons["Problem-pascal.syntax.1"].waitForExistence(timeout: 15) else {
            return XCTFail(app.debugDescription)
        }
        editor.typeKey(XCUIKeyboardKey.upArrow.rawValue, modifierFlags: [.command, .option])
        let selected = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND value == %@", "Problem-pascal.syntax.1", "Selected problem")).firstMatch
        guard selected.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }

        editor.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [.command, .option])
        XCTAssertEqual(editor.value as? String, broken.replacingOccurrences(of: "count integer", with: "count :integer"))
        XCTAssertTrue(app.buttons["Problem-pascal.syntax.0"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Problem-pascal.syntax.1"].exists)

        app.buttons["UndoEdit"].tap()
        XCTAssertEqual(editor.value as? String, broken)
        XCTAssertTrue(app.buttons["Insert “:”"].waitForExistence(timeout: 15))
    }

    @MainActor
    private func replaceText(in editor: XCUIElement, app: XCUIApplication, with text: String) {
        editor.tap()
        editor.press(forDuration: 1)
        let selectAll = app.menuItems["Select All"]
        if selectAll.waitForExistence(timeout: 3) { selectAll.tap() }
        editor.typeText(text)
    }
}

final class PadPascalCompletionTests: XCTestCase {
    @MainActor
    func testPascalCompletionReplacesMemberPrefix() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")

        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)
        let source = """
        program Trial;
        type TItem = record Value: Integer; Next: Integer end;
             TOther = record Vast: Integer end;
        var item: TItem; other: TOther;
        begin item.Va
        """
        editor.tap()
        // Key delivery can drop a character during a device connection hiccup.
        // Assert the fixture before treating any result as a completion failure.
        for _ in 0..<2 where editor.value as? String != source {
            editor.typeKey("a", modifierFlags: .command)
            editor.typeText(source)
        }
        guard editor.value as? String == source else { return XCTFail(app.debugDescription) }

        let command = app.buttons.matching(NSPredicate(format: "identifier == %@ AND enabled == true",
            "CompletePascal")).firstMatch
        guard command.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        command.tap()
        let value = app.buttons["PascalCompletion-Value"]
        guard value.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertFalse(app.buttons["PascalCompletion-Next"].exists)
        XCTAssertFalse(app.buttons["PascalCompletion-Vast"].exists)
        value.tap()
        XCTAssertTrue(value.waitForNonExistence(timeout: 10))

        let completed = source + "lue"
        XCTAssertEqual(editor.value as? String, completed)
        app.buttons["UndoEdit"].tap()
        XCTAssertEqual(editor.value as? String, source)
        app.buttons["RedoEdit"].tap()
        XCTAssertEqual(editor.value as? String, completed)
    }

    @MainActor
    func testPascalHardwareCompletionOpensAndAcceptsSuggestion() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30), app.debugDescription)

        let source = "program M; var Value, Variant: integer; begin Va"
        editor.tap()
        // Key delivery can drop a character during a device connection hiccup.
        // Assert the fixture before treating any result as a completion failure.
        for _ in 0..<2 where editor.value as? String != source {
            editor.typeKey("a", modifierFlags: .command)
            editor.typeText(source)
        }
        guard editor.value as? String == source else { return XCTFail(app.debugDescription) }
        let ready = app.buttons.matching(NSPredicate(format: "identifier == %@ AND enabled == true",
            "CompletePascal")).firstMatch
        guard ready.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }

        editor.typeKey("k", modifierFlags: [.command, .option])
        let first = app.buttons["PascalCompletion-Value"]
        let second = app.buttons["PascalCompletion-Variant"]
        guard first.waitForExistence(timeout: 10), second.exists else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(first.isSelected)

        app.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: [])
        XCTAssertTrue(second.isSelected)
        app.typeKey(XCUIKeyboardKey.upArrow.rawValue, modifierFlags: [])
        XCTAssertTrue(first.isSelected)
        app.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: [])
        app.typeKey("k", modifierFlags: [.command, .option])

        guard second.waitForNonExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(editor.value as? String, source + "riant")

        editor.typeKey("k", modifierFlags: [.command, .option])
        guard second.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        // Done shares the dismissal action with Escape. The synthesized
        // Escape key did not close the sheet in the physical-device UI test.
        app.buttons["Done"].tap()
        guard second.waitForNonExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(editor.value as? String, source + "riant")
        editor.typeText(" := 1")
        XCTAssertEqual(editor.value as? String, source + "riant := 1")
    }

    @MainActor
    func testTypingDotOpensPascalMemberCompletion() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        guard editor.waitForExistence(timeout: 30) else { return XCTFail(app.debugDescription) }

        let source = "program M; type R = record Value, Width: integer end; var item: R; begin item"
        editor.tap()
        for _ in 0..<2 where editor.value as? String != source {
            editor.typeKey("a", modifierFlags: .command)
            editor.typeText(source)
        }
        guard editor.value as? String == source else { return XCTFail(app.debugDescription) }

        editor.typeKey(".", modifierFlags: [])
        let value = app.buttons["PascalCompletion-Value"]
        let width = app.buttons["PascalCompletion-Width"]
        guard value.waitForExistence(timeout: 15), width.exists else { return XCTFail(app.debugDescription) }
        editor.typeText("w")
        XCTAssertEqual(editor.value as? String, source + ".w")
        guard value.waitForNonExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(width.isSelected)

        editor.typeText("i")
        XCTAssertEqual(editor.value as? String, source + ".wi")
        XCTAssertTrue(width.exists)
        editor.typeText("x")
        XCTAssertEqual(editor.value as? String, source + ".wix")
        let noMatches = app.staticTexts["No matching members"]
        guard noMatches.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertFalse(width.exists)

        let backspace = XCUIKeyboardKey.delete.rawValue
        editor.typeText(backspace)
        XCTAssertEqual(editor.value as? String, source + ".wi")
        guard width.waitForExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertFalse(noMatches.exists)

        editor.typeText(String(repeating: backspace, count: 2))
        XCTAssertEqual(editor.value as? String, source + ".")
        guard value.waitForExistence(timeout: 10), width.exists else { return XCTFail(app.debugDescription) }

        let members = app.staticTexts["Members"]
        editor.typeText(backspace)
        XCTAssertEqual(editor.value as? String, source)
        guard members.waitForNonExistence(timeout: 10) else { return XCTFail(app.debugDescription) }

        editor.typeKey(".", modifierFlags: [])
        guard value.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        editor.typeKey("w", modifierFlags: [])
        editor.typeKey("i", modifierFlags: [])
        guard value.waitForNonExistence(timeout: 10), width.exists else { return XCTFail(app.debugDescription) }

        // Keep the list while moving within the prefix. Crossing the dot
        // moves the caret into the receiver and closes the list.
        editor.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: [])
        XCTAssertTrue(width.exists)
        XCTAssertFalse(value.exists)
        editor.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: [])
        guard value.waitForExistence(timeout: 10), width.exists else { return XCTFail(app.debugDescription) }
        editor.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: [])
        guard members.waitForNonExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(editor.value as? String, source + ".wi")

        for _ in 0..<3 {
            editor.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [])
        }
        XCTAssertFalse(members.exists)
        editor.typeText(String(repeating: backspace, count: 3))
        guard editor.value as? String == source else { return XCTFail(app.debugDescription) }
        editor.typeKey(".", modifierFlags: [])
        guard value.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }

        editor.typeKey("w", modifierFlags: [])
        editor.typeKey("i", modifierFlags: [])
        guard value.waitForNonExistence(timeout: 10), width.exists else { return XCTFail(app.debugDescription) }
        editor.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: [])
        XCTAssertTrue(width.exists)
        editor.typeKey(XCUIKeyboardKey.tab.rawValue, modifierFlags: [])
        guard width.waitForNonExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(editor.value as? String, source + ".Width")

        editor.typeText(" := 1")
        XCTAssertEqual(editor.value as? String, source + ".Width := 1")

        let program = "program M; begin end"
        for _ in 0..<2 where editor.value as? String != program {
            editor.typeKey("a", modifierFlags: .command)
            editor.typeText(program)
        }
        guard editor.value as? String == program else { return XCTFail(app.debugDescription) }
        editor.typeKey(".", modifierFlags: [])
        let ready = app.buttons.matching(NSPredicate(format: "identifier == %@ AND enabled == true",
            "CompletePascal")).firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Members"].exists)
        XCTAssertEqual(editor.value as? String, program + ".")
    }

    @MainActor
    func testPascalMemberHighlightSurvivesFiltering() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        guard editor.waitForExistence(timeout: 30) else { return XCTFail(app.debugDescription) }

        let source = "program M; type R = record Value, Way, Width: integer end; var item: R; begin item"
        editor.tap()
        for _ in 0..<2 where editor.value as? String != source {
            editor.typeKey("a", modifierFlags: .command)
            editor.typeText(source)
        }
        guard editor.value as? String == source else { return XCTFail(app.debugDescription) }
        editor.typeKey(".", modifierFlags: [])

        let value = app.buttons["PascalCompletion-Value"]
        let way = app.buttons["PascalCompletion-Way"]
        let width = app.buttons["PascalCompletion-Width"]
        guard value.waitForExistence(timeout: 15), way.exists, width.exists else { return XCTFail(app.debugDescription) }
        editor.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: [])
        editor.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: [])
        XCTAssertTrue(width.isSelected)

        editor.typeText("w")
        guard value.waitForNonExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(width.isSelected)

        editor.typeText("a")
        guard width.waitForNonExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(way.isSelected)

        editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2))
        guard value.waitForExistence(timeout: 10), width.exists else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(way.isSelected)
        editor.typeKey(XCUIKeyboardKey.tab.rawValue, modifierFlags: [])
        guard way.waitForNonExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(editor.value as? String, source + ".Way")
    }

    @MainActor
    func testPascalDotAcceptsHighlightedMemberAndOpensNextReceiver() {
        checkPascalMemberChainHistory(useKeyboard: false)
    }

    @MainActor
    func testPascalMemberChainKeyboardUndoAndRedo() {
        checkPascalMemberChainHistory(useKeyboard: true)
    }

    @MainActor
    private func checkPascalMemberChainHistory(useKeyboard: Bool) {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        guard editor.waitForExistence(timeout: 30) else { return XCTFail(app.debugDescription) }

        let source = """
        program M;
        type Inner = record Amount, Count: integer end;
             Outer = record Pack: integer; Part: Inner end;
        var item: Outer;
        begin item
        """
        editor.tap()
        for _ in 0..<2 where editor.value as? String != source {
            editor.typeKey("a", modifierFlags: .command)
            editor.typeText(source)
        }
        guard editor.value as? String == source else { return XCTFail(app.debugDescription) }

        editor.typeKey(".", modifierFlags: [])
        let pack = app.buttons["PascalCompletion-Pack"]
        let part = app.buttons["PascalCompletion-Part"]
        guard pack.waitForExistence(timeout: 15), part.exists else { return XCTFail(app.debugDescription) }
        editor.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: [])
        XCTAssertTrue(part.isSelected)
        editor.typeText("p")
        XCTAssertTrue(pack.exists)
        XCTAssertTrue(part.isSelected)
        XCTAssertEqual(editor.value as? String, source + ".p")

        editor.typeKey(".", modifierFlags: [])
        let amount = app.buttons["PascalCompletion-Amount"]
        let count = app.buttons["PascalCompletion-Count"]
        guard amount.waitForExistence(timeout: 15), count.exists else { return XCTFail(app.debugDescription) }
        XCTAssertFalse(pack.exists)
        XCTAssertFalse(part.exists)
        XCTAssertEqual(editor.value as? String, source + ".Part.")
        XCTAssertTrue(amount.isSelected)
        editor.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: [])
        XCTAssertTrue(count.isSelected)

        editor.typeText("c")
        guard amount.waitForNonExistence(timeout: 10), count.isSelected else { return XCTFail(app.debugDescription) }
        editor.typeKey(".", modifierFlags: [])
        guard count.waitForNonExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(editor.value as? String, source + ".Part.Count.")
        let ready = app.buttons.matching(NSPredicate(format: "identifier == %@ AND enabled == true",
            "CompletePascal")).firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Members"].exists)

        func undo() {
            if useKeyboard { editor.typeKey("z", modifierFlags: .command) }
            else { app.buttons["UndoEdit"].tap() }
        }

        func redo() {
            if useKeyboard { editor.typeKey("z", modifierFlags: [.command, .shift]) }
            else { app.buttons["RedoEdit"].tap() }
        }

        undo()
        XCTAssertEqual(editor.value as? String, source + ".Part.c")
        guard count.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertFalse(amount.exists)
        XCTAssertTrue(count.isSelected)

        undo()
        XCTAssertEqual(editor.value as? String, source + ".Part.")
        guard amount.waitForExistence(timeout: 15), count.exists else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(count.isSelected)

        undo()
        XCTAssertEqual(editor.value as? String, source + ".p")
        guard pack.waitForExistence(timeout: 15), part.exists else { return XCTFail(app.debugDescription) }
        XCTAssertFalse(amount.exists)
        XCTAssertTrue(part.isSelected)

        redo()
        XCTAssertEqual(editor.value as? String, source + ".Part.")
        guard amount.waitForExistence(timeout: 15), count.exists else { return XCTFail(app.debugDescription) }
        XCTAssertFalse(part.exists)
        XCTAssertTrue(count.isSelected)

        redo()
        XCTAssertEqual(editor.value as? String, source + ".Part.c")
        guard amount.waitForNonExistence(timeout: 15), count.exists else { return XCTFail(app.debugDescription) }

        redo()
        XCTAssertEqual(editor.value as? String, source + ".Part.Count.")
        guard app.staticTexts["Members"].waitForNonExistence(timeout: 15) else { return XCTFail(app.debugDescription) }

        editor.typeText(XCUIKeyboardKey.delete.rawValue + " := 1")
        XCTAssertEqual(editor.value as? String, source + ".Part.Count := 1")
    }

    @MainActor
    func testPascalMemberRedoHighlightsFirstMatchWithoutHistory() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        guard editor.waitForExistence(timeout: 30) else { return XCTFail(app.debugDescription) }

        let source = "program M; type R = record Amount, Axis: integer end; var item: R; begin item"
        editor.tap()
        for _ in 0..<2 where editor.value as? String != source {
            editor.typeKey("a", modifierFlags: .command)
            editor.typeText(source)
        }
        guard editor.value as? String == source else { return XCTFail(app.debugDescription) }

        editor.typeKey(".", modifierFlags: [])
        let amount = app.buttons["PascalCompletion-Amount"]
        let axis = app.buttons["PascalCompletion-Axis"]
        guard amount.waitForExistence(timeout: 15), axis.exists else { return XCTFail(app.debugDescription) }
        editor.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: [])
        XCTAssertTrue(axis.isSelected)

        app.buttons["Done"].tap()
        guard amount.waitForNonExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        editor.typeText("a")
        XCTAssertEqual(editor.value as? String, source + ".a")
        XCTAssertFalse(amount.exists)

        editor.typeKey("z", modifierFlags: .command)
        XCTAssertNotEqual(editor.value as? String, source + ".a")
        editor.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertEqual(editor.value as? String, source + ".a")
        guard amount.waitForExistence(timeout: 15), axis.exists else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(amount.isSelected)
        XCTAssertFalse(axis.isSelected)
    }

    @MainActor
    func testPascalMemberHighlightStaysVisibleWhenFilteringAndRestoringHistory() {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        guard editor.waitForExistence(timeout: 30) else { return XCTFail(app.debugDescription) }

        let source = """
        program M;
        type Inner = record Aaa, Aab, Aza, Azb, Azc, Azd, Aze, Azz: integer end;
             Outer = record Part: Inner end;
        var item: Outer;
        begin item
        """
        editor.tap()
        for _ in 0..<2 where editor.value as? String != source {
            editor.typeKey("a", modifierFlags: .command)
            editor.typeText(source)
        }
        guard editor.value as? String == source else { return XCTFail(app.debugDescription) }

        editor.typeKey(".", modifierFlags: [])
        guard app.buttons["PascalCompletion-Part"].waitForExistence(timeout: 15) else {
            return XCTFail(app.debugDescription)
        }
        editor.typeKey(".", modifierFlags: [])
        let first = app.buttons["PascalCompletion-Aaa"]
        let last = app.buttons["PascalCompletion-Azz"]
        guard first.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(first.isSelected)
        XCTAssertFalse(last.isHittable)

        func checkLastIsVisible() {
            guard last.wait(for: \.isHittable, toEqual: true, timeout: 10) else {
                return XCTFail(app.debugDescription)
            }
            XCTAssertTrue(last.isSelected)
        }

        for _ in 0..<7 { editor.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: []) }
        checkLastIsVisible()

        editor.typeText("az")
        XCTAssertEqual(editor.value as? String, source + ".Part.az")
        checkLastIsVisible()

        func waitForSource(_ expected: String) -> Bool {
            app.textViews.matching(NSPredicate(format: "identifier == %@ AND value == %@",
                                               "SourceEditor", expected)).firstMatch.waitForExistence(timeout: 10)
        }

        editor.typeKey("z", modifierFlags: .command)
        guard waitForSource(source + ".Part.") else { return XCTFail(app.debugDescription) }
        checkLastIsVisible()

        editor.typeKey("z", modifierFlags: [.command, .shift])
        guard waitForSource(source + ".Part.az") else { return XCTFail(app.debugDescription) }
        checkLastIsVisible()

        editor.typeKey(XCUIKeyboardKey.tab.rawValue, modifierFlags: [])
        XCTAssertEqual(editor.value as? String, source + ".Part.Azz")
    }

    @MainActor
    func testPascalMemberChainThroughArrayIndex() {
        checkPascalMemberChain(receiver: "items[i]")
    }

    @MainActor
    func testPascalMemberChainThroughPointerDereference() {
        checkPascalMemberChain(receiver: "node^")
    }

    @MainActor
    func testPascalMemberChainThroughIndexedPointer() {
        checkPascalMemberChain(receiver: "items[i]^", itemType: "^Outer")
    }

    @MainActor
    func testPascalMemberChainThroughIndexedFieldOnDereferencedRecord() {
        checkPascalMemberChain(receiver: "node^.Children[i]", nodeType: "^Parent")
    }

    @MainActor
    func testPascalMemberChainThroughTupleIndices() {
        checkPascalMemberChain(receiver: "grid[i,j]")
    }

    @MainActor
    func testPascalMemberChainThroughSuccessiveIndices() {
        checkPascalMemberChain(receiver: "grid[i][j]")
    }

    @MainActor
    func testPascalMemberChainThroughTupleIndexedPointer() {
        checkPascalMemberChain(receiver: "grid[i,j]^", gridElementType: "^Outer")
    }

    @MainActor
    func testPascalMemberChainThroughSuccessivelyIndexedPointer() {
        checkPascalMemberChain(receiver: "grid[i][j]^", gridElementType: "^Outer")
    }

    @MainActor
    func testPascalMemberChainThroughTupleIndexedPointerField() {
        checkPascalMemberChain(receiver: "node^.Children[i,j]^", nodeType: "^PointerParent")
    }

    @MainActor
    func testPascalMemberChainThroughSuccessivelyIndexedPointerField() {
        checkPascalMemberChain(receiver: "node^.Children[i][j]^", nodeType: "^PointerParent")
    }

    @MainActor
    func testPascalMemberChainThroughIncompleteTupleIndex() {
        checkPascalMemberChain(receiver: "node^.Children[i,j+]^", nodeType: "^PointerParent")
    }

    @MainActor
    func testPascalMemberChainThroughIncompleteSuccessiveIndex() {
        checkPascalMemberChain(receiver: "node^.Children[i][j+]^", nodeType: "^PointerParent")
    }

    @MainActor
    func testPascalMemberChainThroughUnclosedTupleIndex() {
        checkPascalMemberChain(receiver: "node^.Children[i,j^", nodeType: "^PointerParent")
    }

    @MainActor
    func testPascalMemberChainThroughUnclosedSuccessiveIndex() {
        checkPascalMemberChain(receiver: "node^.Children[i][j^", nodeType: "^PointerParent")
    }

    @MainActor
    func testPascalMemberChainThroughUnclosedTupleIndexWithMissingOperand() {
        checkPascalMemberChain(receiver: "node^.Children[i,j+^", nodeType: "^PointerParent")
    }

    @MainActor
    func testPascalMemberChainThroughUnclosedSuccessiveIndexWithMissingOperand() {
        checkPascalMemberChain(receiver: "node^.Children[i][j+^", nodeType: "^PointerParent")
    }

    @MainActor
    func testPascalMemberChainThroughUnclosedTupleIndexWithEarlierMissingOperand() {
        checkPascalMemberChain(receiver: "node^.Children[i+,j^", nodeType: "^PointerParent")
    }

    @MainActor
    func testPascalMemberChainThroughUnclosedSuccessiveIndexWithEarlierMissingOperand() {
        checkPascalMemberChain(receiver: "node^.Children[i+][j^", nodeType: "^PointerParent")
    }

    @MainActor
    func testPascalMemberChainThroughUnclosedTupleIndexWithTwoMissingOperands() {
        checkPascalMemberChain(receiver: "node^.Children[i+,j+^", nodeType: "^PointerParent")
    }

    @MainActor
    func testPascalMemberChainThroughUnclosedSuccessiveIndexWithTwoMissingOperands() {
        checkPascalMemberChain(receiver: "node^.Children[i+][j+^", nodeType: "^PointerParent")
    }

    @MainActor
    private func checkPascalMemberChain(receiver: String, itemType: String = "Outer", nodeType: String = "^Outer",
                                       gridElementType: String = "Outer") {
        let app = XCUIApplication()
        app.launch()
        createDocument(in: app, named: "Pascal source")
        let editor = app.textViews["SourceEditor"]
        guard editor.waitForExistence(timeout: 30) else { return XCTFail(app.debugDescription) }

        let source = """
        program M;
        type Inner = record Amount, Value: integer end;
             Outer = record Pack: integer; Part: Inner end;
             Parent = record Children: array[1..2] of Outer end;
             PointerParent = record Children: array[1..2,1..2] of ^Outer end;
        var items: array[1..2] of \(itemType); node: \(nodeType);
            grid: array[1..2,1..2] of \(gridElementType); i,j: integer;
        begin \(receiver)
        """
        editor.tap()
        for _ in 0..<2 where editor.value as? String != source {
            editor.typeKey("a", modifierFlags: .command)
            editor.typeText(source)
        }
        guard editor.value as? String == source else { return XCTFail(app.debugDescription) }

        editor.typeKey(".", modifierFlags: [])
        let pack = app.buttons["PascalCompletion-Pack"]
        let part = app.buttons["PascalCompletion-Part"]
        let amount = app.buttons["PascalCompletion-Amount"]
        let value = app.buttons["PascalCompletion-Value"]
        guard part.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(pack.isSelected)
        XCTAssertFalse(value.exists)

        editor.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: [])
        editor.typeText("p")
        XCTAssertTrue(pack.exists)
        XCTAssertTrue(part.isSelected)
        editor.typeKey(".", modifierFlags: [])
        guard value.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(editor.value as? String, source + ".Part.")
        XCTAssertFalse(part.exists)

        XCTAssertTrue(amount.isSelected)
        editor.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: [])
        XCTAssertTrue(value.isSelected)

        editor.typeKey("z", modifierFlags: .command)
        guard part.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(editor.value as? String, source + ".p")
        XCTAssertTrue(pack.exists)
        XCTAssertTrue(part.isSelected)
        XCTAssertFalse(value.exists)

        editor.typeKey("z", modifierFlags: [.command, .shift])
        guard value.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(editor.value as? String, source + ".Part.")
        XCTAssertTrue(amount.exists)
        XCTAssertTrue(value.isSelected)
        XCTAssertFalse(part.exists)

        editor.typeKey(XCUIKeyboardKey.tab.rawValue, modifierFlags: [])
        guard value.waitForNonExistence(timeout: 10) else { return XCTFail(app.debugDescription) }
        editor.typeText(" := 1")
        XCTAssertEqual(editor.value as? String, source + ".Part.Value := 1")
    }
}

@MainActor
func createDocument(in app: XCUIApplication, named type: String) {
    // A prior test or normal launch may restore an open document.
    if app.textViews["SourceEditor"].exists { app.buttons["CloseDocument"].tap() }
    let landingCreate = app.buttons["Create Document"]
    if landingCreate.waitForExistence(timeout: 5) {
        landingCreate.tap()
    } else {
        let sidebar = app.buttons["ToggleSidebar"]
        if sidebar.waitForExistence(timeout: 15) { sidebar.tap() }
        let local = app.cells["DOC.sidebar.item.On My iPad"]
        if local.waitForExistence(timeout: 3) { local.tap() }
        let create = app.buttons["FullDocumentManagerViewControllerNavigationBarCreateButtonIdentifier"]
        XCTAssertTrue(create.waitForExistence(timeout: 30), app.debugDescription)
        create.tap()
    }
    let choice = app.buttons[type]
    if choice.waitForExistence(timeout: 5) { choice.tap() }
    else if app.staticTexts[type].exists { app.staticTexts[type].tap() }
}
