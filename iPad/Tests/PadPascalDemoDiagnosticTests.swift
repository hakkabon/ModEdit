import XCTest

final class PadPascalDemoDiagnosticTests: XCTestCase {
    @MainActor
    func testPastingMalformedFixedArrayDemoShowsAndRepairsMissingBracket() {
        let app = XCUIApplication()
        app.launch()
        guard let source = createMalformedFixedArrayDemo(in: app) else { return }
        assertFixedArrayBracketRepair(in: app, source: source)
    }

    @MainActor
    func testLateFixedArrayAnalysisCannotRestoreRepairedDiagnostics() {
        let broken = fixedArrayDemoWithoutIndexBracket
        let corrected = broken.replacingOccurrences(of: "Temps[-2 :=", with: "Temps[-2 ]:=")
        let offset = (broken as NSString).range(of: ":=").location
        assertLateAnalysisCannotRestoreRepair(demo: "FixedArrayDemo", broken: broken,
                                              insertion: .init(token: "]", offset: offset, corrected: corrected))
    }

    @MainActor
    func testLateDataTypesAnalysisCannotRestoreRepairedDiagnostics() {
        let corrected = dataTypesDemo
        let broken = String(corrected.dropLast(2)) + "\n"
        assertLateAnalysisCannotRestoreRepair(demo: "DataTypesDemo", broken: broken,
                                              insertion: .init(token: ".", offset: broken.utf16.count - 1, corrected: corrected))
    }

    @MainActor
    func testLateControlFlowAnalysisCannotRestoreRepairedDiagnostics() {
        assertLateAnalysisCannotRestoreRepair(demo: "ControlFlowDemo", broken: controlFlowDemoWithoutCaseColon,
                                              insertion: controlFlowCaseColonInsertion)
    }

    @MainActor
    func testLateSubroutinesAnalysisCannotRestoreMisplacedVarDiagnostic() {
        let broken = subroutinesDemoWithMisplacedVar
        let section = "var\n  X, Y: integer;\n\n"
        let corrected = broken.replacingOccurrences(of: section, with: "")
            .replacingOccurrences(of: "{ Procedure with pass-by-reference (var) }",
                                  with: section + "{ Procedure with pass-by-reference (var) }")
        assertLateAnalysisCannotRestoreDiagnostic(demo: "SubroutinesDemo", broken: broken, corrected: corrected)
    }

    @MainActor
    private func assertLateAnalysisCannotRestoreRepair(demo: String, broken: String, insertion: FreshnessInsertion) {
        assertLateAnalysisCannotRestoreDiagnostic(demo: demo, broken: broken, corrected: insertion.corrected, insertion: insertion)
    }

    @MainActor
    private func assertLateAnalysisCannotRestoreDiagnostic(demo: String, broken: String, corrected: String,
                                                           insertion: FreshnessInsertion? = nil) {
        let app = XCUIApplication()
        app.launchEnvironment["MODEDIT_UI_TEST_LATE_PASCAL_RESULT"] = "1"
        guard openPascalFixture(in: app, named: demo, source: broken) else { return }

        let editor = app.textViews["SourceEditor"]
        XCTAssertEqual(editor.value as? String, broken)
        let heading = app.staticTexts["Problems"]
        let held = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Older result held"), object: heading)
        guard XCTWaiter.wait(for: [held], timeout: 15) == .completed else { return XCTFail(app.debugDescription) }

        editor.tap()
        editor.typeKey("a", modifierFlags: .command)
        editor.typeText(corrected)
        XCTAssertEqual(editor.value as? String, corrected)

        // The held result resumes only after clean analysis publishes. Wait
        // for its publication attempt to finish before checking the UI.
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Older result finished"), object: heading)
        guard XCTWaiter.wait(for: [finished], timeout: 15) == .completed else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(app.staticTexts["No problems"].exists)
        XCTAssertFalse(app.buttons["Problem-pascal.syntax.0"].exists)
        XCTAssertFalse(app.buttons["PascalDiagnostic-pascal.syntax.0"].firstMatch.exists)
        if let insertion {
            XCTAssertFalse(app.buttons["Insert “\(insertion.token)”"].exists)
            XCTAssertFalse(app.buttons["PascalRecoveryHint-\(insertion.offset)"].exists)
            editor.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [.command, .option])
        }
        XCTAssertEqual(editor.value as? String, corrected)
    }

    @MainActor
    func testFixedArrayPasteCorrectionUndoAndRedoKeepDiagnosticsCurrent() {
        let broken = fixedArrayDemoWithoutIndexBracket
        let corrected = broken.replacingOccurrences(of: "Temps[-2 :=", with: "Temps[-2 ]:=")
        let offset = (broken as NSString).range(of: ":=").location
        assertPasteCorrectionFreshness(demo: "FixedArrayDemo", broken: broken, line: 13,
                                       insertion: .init(token: "]", offset: offset, corrected: corrected))
    }

    @MainActor
    func testDataTypesPasteCorrectionUndoAndRedoKeepDiagnosticsCurrent() {
        let repaired = dataTypesDemo
        let broken = String(repaired.dropLast(2)) + "\n"
        assertPasteCorrectionFreshness(demo: "DataTypesDemo", broken: broken, line: 35,
                                       insertion: .init(token: ".", offset: broken.utf16.count - 1, corrected: repaired))
    }

    @MainActor
    func testControlFlowPasteCorrectionUndoAndRedoKeepDiagnosticsCurrent() {
        assertPasteCorrectionFreshness(demo: "ControlFlowDemo", broken: controlFlowDemoWithoutCaseColon, line: 25,
                                       insertion: controlFlowCaseColonInsertion)
    }

    private var controlFlowCaseColonInsertion: FreshnessInsertion {
        let broken = controlFlowDemoWithoutCaseColon
        let label = "'A' "
        let corrected = broken.replacingOccurrences(of: label + "writeln", with: label + ":writeln")
        let offset = (broken as NSString).range(of: label + "writeln").location + label.utf16.count
        return .init(token: ":", offset: offset, corrected: corrected)
    }

    private struct FreshnessInsertion {
        let token: String
        let offset: Int
        let corrected: String
    }

    @MainActor
    private func assertPasteCorrectionFreshness(demo: String, broken: String, line: Int,
                                                insertion: FreshnessInsertion? = nil) {
        let app = XCUIApplication()
        guard openPascalFixture(in: app, named: demo, source: broken),
              copyIntoNewPascalDocument(in: app, source: broken) else { return }
        let editor = app.textViews["SourceEditor"]
        let problem = app.buttons["Problem-pascal.syntax.0"]
        let excerpt = app.staticTexts["ProblemExcerpt-pascal.syntax.0-\(line)"]
        let inline = app.buttons["PascalDiagnostic-pascal.syntax.0"].firstMatch
        let hint = insertion.map { app.buttons["PascalRecoveryHint-\($0.offset)"] }
        let repair = insertion.map { app.buttons["Insert “\($0.token)”"] }
        let noProblems = app.staticTexts["No problems"]

        func assertCleared(source: String) {
            XCTAssertEqual(editor.value as? String, source)
            guard noProblems.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
            XCTAssertFalse(problem.exists)
            XCTAssertFalse(excerpt.exists)
            XCTAssertFalse(inline.exists)
            XCTAssertFalse(repair?.exists ?? false)
            XCTAssertFalse(hint?.exists ?? false)
        }

        func undoAndRevealDiagnostic() -> Bool {
            editor.typeKey("z", modifierFlags: .command)
            XCTAssertEqual(editor.value as? String, broken)
            guard problem.waitForExistence(timeout: 15) else {
                XCTFail(app.debugDescription)
                return false
            }
            XCTAssertTrue(excerpt.exists)
            if let insertion, let hint, let repair {
                XCTAssertEqual(problem.label, "Missing “\(insertion.token)”.")
                XCTAssertTrue(repair.exists)
                problem.tap()
                guard hint.waitForExistence(timeout: 10) else {
                    XCTFail(app.debugDescription)
                    return false
                }
                XCTAssertEqual(hint.label, "insert \(insertion.token)")
            } else {
                assertSubroutinesMisplacedVarDiagnostic(in: app, source: broken)
                problem.tap()
                guard inline.waitForExistence(timeout: 10) else {
                    XCTFail(app.debugDescription)
                    return false
                }
            }
            return true
        }

        // Replace the paste without waiting for its diagnostics to appear.
        let valid = "program demo; begin end."
        editor.typeKey("a", modifierFlags: .command)
        editor.typeText(valid)
        assertCleared(source: valid)
        guard undoAndRevealDiagnostic() else { return }

        if let insertion {
            // Invoke the selected repair immediately after typing the same
            // token. Applying a stale repair would duplicate it.
            editor.typeText(insertion.token)
            editor.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [.command, .option])
            assertCleared(source: insertion.corrected)
            guard undoAndRevealDiagnostic() else { return }
        }

        editor.typeKey("z", modifierFlags: [.command, .shift])
        if insertion != nil {
            editor.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [.command, .option])
        }
        assertCleared(source: insertion?.corrected ?? valid)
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
        assertDataTypesPeriodRepair(in: app, source: source, repaired: repaired, useKeyboardHistory: true)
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

    @MainActor
    func testSubroutinesPasteCorrectionUndoAndRedoKeepDiagnosticsCurrent() {
        assertPasteCorrectionFreshness(demo: "SubroutinesDemo", broken: subroutinesDemoWithMisplacedVar, line: 25)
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
    private func assertDataTypesPeriodRepair(in app: XCUIApplication, source: String, repaired: String,
                                             useKeyboardHistory: Bool = false) {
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
        if useKeyboardHistory {
            editor.typeKey("z", modifierFlags: .command)
        } else {
            app.buttons["UndoEdit"].tap()
        }
        XCTAssertEqual(editor.value as? String, source)
        XCTAssertTrue(problem.waitForExistence(timeout: 15), app.debugDescription)
        if useKeyboardHistory {
            editor.typeKey("z", modifierFlags: [.command, .shift])
        } else {
            app.buttons["RedoEdit"].tap()
        }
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
        let selectedFile = local.exists ? local : file.firstMatch
        selectedFile.tap()

        let editor = app.textViews["SourceEditor"]
        // Files can ignore the initial tap while refreshing its grid.
        if !editor.waitForExistence(timeout: 5), selectedFile.isHittable {
            selectedFile.tap()
        }
        guard editor.waitForExistence(timeout: 25) else {
            XCTFail(app.debugDescription)
            return false
        }
        return true
    }

    private var fixedArrayDemoWithoutIndexBracket: String {
        """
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
    }

    @MainActor
    private func createMalformedFixedArrayDemo(in app: XCUIApplication) -> String? {
        let source = fixedArrayDemoWithoutIndexBracket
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
}
