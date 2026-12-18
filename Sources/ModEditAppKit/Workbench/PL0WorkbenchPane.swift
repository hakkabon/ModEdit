import PL0Experiments
import PL0Execution
import ModEditCore
import PL0Language
import SwiftUI

/// Inspects parser tokens, tree structure, engine behavior and timing.
@MainActor
struct PL0WorkbenchPane: View {
    let revision: UInt64
    let edit: SourceEdit?
    @ObservedObject var model: EditorModel
    let source: () -> String
    let lineAndColumn: (Int) -> (line: Int, column: Int)
    let reveal: (SourceRange) -> Void

    @State private var result: ParseResult?
    @State private var sourceLinks: PL0InspectorSourceLinks?
    @State private var selectedLink: PL0InspectorSourceLinks.Row?
    @State private var semantics: PL0SemanticModel?
    @State private var recognizers: [PL0RecognitionSummary] = []
    @State private var selectedView = WorkbenchView.syntaxTree
    @State private var collapsedSyntaxNodes: Set<String> = []
    @State private var showsTokenColumn = false
    @State private var selectedEngine = ParserEngine.referenceLL
    @State private var adapter = PL0WorkbenchAdapter()
    @State private var runtime = RuntimeState.idle
    @State private var grammarWorkbenchSession: GrammarWorkbenchHotReloadSession?
    @State private var grammarWorkbenchStatus = GrammarWorkbenchHotReloadStatus.disconnected
    @State private var grammarSource = ""
    @State private var ecosystemComparison = EcosystemComparisonState.idle

    private enum WorkbenchView: String, CaseIterable, Identifiable {
        case syntaxTree = "Syntax"
        case semantics = "Semantics"
        case comparison = "Compare"
        case trace = "Trace"
        case grammarWorkbench = "Grammar WB"
        case runtime = "Output"
        var id: Self { self }
    }

    private enum RuntimeState: Sendable {
        case idle
        case running
        case success(PL0Program, PL0ExecutionResult)
        case failure(String)
    }

    private enum EcosystemComparisonState: Sendable {
        case idle
        case running
        case success(EcosystemParserComparison)
        case failure(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("PL/0 Parser Inspector")
                    .font(.headline)
                Picker("Parser", selection: $selectedEngine) {
                    ForEach(ParserEngine.allCases, id: \.self) { engine in
                        Text(engine.rawValue).tag(engine)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                Spacer()
                Button("Run", action: runProgram)
                    .controlSize(.small)
                    .disabled(isRunning)
                if grammarWorkbenchStatus.state == .connected {
                    Circle().fill(.green).frame(width: 7, height: 7)
                        .help("Grammar Workbench connected")
                }
                if let result {
                    Text(summary(result))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(10)

            Picker("Workbench view", selection: $selectedView) {
                ForEach(WorkbenchView.allCases) { item in Text(item.rawValue).tag(item) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            Divider()
            if let result, result.version == revision { content(for: result) }
            else {
                ProgressView("Parsing…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: selectedView == .trace ? 560 : 300,
               idealWidth: selectedView == .trace ? 760 : 390)
        .task(id: ParseRequest(revision: revision, engine: selectedEngine)) {
            await refresh()
        }
        .onChange(of: selectedEngine) { engine in
            result = nil
            selectedLink = nil
            semantics = nil
            runtime = .idle
            ecosystemComparison = .idle
            recognizers = []
            adapter = PL0WorkbenchAdapter(engine: engine)
        }
        .onChange(of: revision) { _ in
            runtime = .idle
            ecosystemComparison = .idle
            semantics = nil
            selectedLink = nil
        }
        .onChange(of: model.selection) { selection in
            if let link = selectedLink,
               selection != NSRange(location: link.range.location, length: link.range.length) {
                selectedLink = nil
            }
        }
        .onChange(of: selectedView) { view in
            if view == .comparison, recognizers.isEmpty, let result {
                recognizers = PL0WorkbenchAdapter.recognizers(for: result)
            }
        }
        .task { await watchGrammarWorkbench() }
        .onDisappear {
            let session = grammarWorkbenchSession
            Task { await session?.disconnect() }
        }
    }

    @ViewBuilder
    private func content(for result: ParseResult) -> some View {
        switch selectedView {
        case .syntaxTree:
            sourceLinkContent()
        case .semantics:
            semanticContent
        case .comparison:
            comparisonContent(result)
        case .trace:
            traceContent(result)
        case .grammarWorkbench:
            grammarWorkbenchContent
        case .runtime:
            runtimeContent
        }
    }

    @ViewBuilder
    private func sourceLinkContent() -> some View {
        if let links = sourceLinks {
            let highlight = links.highlight(selection: model.selection, explicit: selectedLink)
            VStack(alignment: .leading, spacing: 0) {
                Toggle("Token stream", isOn: $showsTokenColumn)
                    .toggleStyle(.checkbox)
                    .padding(10)
                HSplitView {
                    sourceLinkList(links.syntaxRows, highlighted: highlight.syntaxIDs,
                                   anchor: highlight.syntaxAnchor, isTree: true)
                        .frame(minWidth: 180)
                    if showsTokenColumn {
                        sourceLinkList(links.tokens, highlighted: highlight.tokenIDs,
                                       anchor: highlight.tokenAnchor)
                            .frame(minWidth: 160, idealWidth: 230)
                    }
                }
            }
        }
    }

    private func sourceLinkList(_ rows: [PL0InspectorSourceLinks.Row],
                                highlighted: Set<String>, anchor: String?,
                                isTree: Bool = false) -> some View {
        let branches = Set(rows.indices.dropLast().compactMap { index in
            rows[index + 1].depth > rows[index].depth ? rows[index].id : nil
        })
        let visible = rows.filter { row in
            !isTree || !syntaxAncestors(of: row.id, in: rows).contains {
                collapsedSyntaxNodes.contains($0)
            }
        }
        return GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(visible) { link in
                            HStack(spacing: 3) {
                                if isTree {
                                    Button {
                                        if collapsedSyntaxNodes.contains(link.id) {
                                            collapsedSyntaxNodes.remove(link.id)
                                        } else {
                                            collapsedSyntaxNodes.insert(link.id)
                                        }
                                    } label: {
                                        Image(systemName: collapsedSyntaxNodes.contains(link.id)
                                              ? "chevron.right" : "chevron.down")
                                            .frame(width: 14, height: 18)
                                    }
                                    .buttonStyle(.plain)
                                    .opacity(branches.contains(link.id) ? 1 : 0)
                                    .disabled(!branches.contains(link.id))
                                    .accessibilityLabel(collapsedSyntaxNodes.contains(link.id) ? "Expand" : "Collapse")
                                    .accessibilityValue(link.label)
                                    .padding(.leading, CGFloat(link.depth) * 12)
                                }
                                sourceLinkRow(link, highlighted: highlighted.contains(link.id))
                            }
                            .id(link.id)
                        }
                    }
                    // A two-axis scroll view proposes an unbounded size.
                    // Give labels their intrinsic width and fill the viewport
                    // from its top leading edge, even when most branches collapse.
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: max(0, geometry.size.width - 20),
                           minHeight: max(0, geometry.size.height - 20), alignment: .topLeading)
                    .padding(10)
                }
                .task(id: anchor) {
                    if let anchor {
                        if isTree {
                            collapsedSyntaxNodes.subtract(syntaxAncestors(of: anchor, in: rows))
                            await Task.yield()
                        }
                        proxy.scrollTo(anchor)
                    }
                }
            }
        }
    }

    private func syntaxAncestors(of id: String, in rows: [PL0InspectorSourceLinks.Row]) -> [String] {
        var ancestors: [PL0InspectorSourceLinks.Row] = []
        for row in rows {
            while let last = ancestors.last, last.depth >= row.depth { ancestors.removeLast() }
            if row.id == id { return ancestors.map(\.id) }
            ancestors.append(row)
        }
        return []
    }

    private func sourceLinkRow(_ link: PL0InspectorSourceLinks.Row, highlighted: Bool) -> some View {
        let position = lineAndColumn(link.range.location)
        return Button {
            selectedLink = link
            reveal(link.range)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(position.line):\(position.column)")
                    .underline()
                    .foregroundStyle(Color.accentColor)
                Text(link.label)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .fixedSize(horizontal: true, vertical: false)
            .font(.caption.monospaced())
            .padding(.vertical, 3)
            .padding(.horizontal, 5)
            .contentShape(Rectangle())
            .background(highlighted ? Color.accentColor.opacity(0.26) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help("Reveal source at line \(position.line), column \(position.column)")
        .accessibilityAddTraits(highlighted ? .isSelected : [])
        .id(link.id)
    }

    @ViewBuilder
    private var semanticContent: some View {
        if let semantics {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text("\(semantics.symbols.count) symbols · \(semantics.references.count) references · \(semantics.scopes.count) scopes")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(semanticReuseSummary(semantics.reuseMetrics))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(semantics.reuseMetrics.incremental
                                         ? Color.green : Color.secondary)
                    ForEach(semantics.scopes) { scope in
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Scope \(scope.id) · parent \(scope.parentID.map { String($0) } ?? "none") · UTF-16 \(scope.range.location)..<\(scope.range.end)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            ForEach(semantics.symbols.filter { $0.scopeID == scope.id }) { symbol in
                                Button { reveal(symbol.declarationRange) } label: {
                                    Text("\(symbol.kind.rawValue) \(symbol.name) · level \(symbol.lexicalLevel)\(symbol.slot.map { " · slot \($0)" } ?? "")")
                                        .font(.caption.monospaced())
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ProgressView("Analyzing semantics…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var grammarWorkbenchContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Label(grammarWorkbenchTitle,
                      systemImage: grammarWorkbenchStatus.state == .connected
                        ? "bolt.horizontal.circle.fill" : "bolt.slash.circle")
                    .font(.headline)
                    .foregroundStyle(grammarWorkbenchStatus.state == .connected
                                     ? Color.green : Color.secondary)
                Text(grammarWorkbenchStatus.message)
                    .font(.caption)
                    .textSelection(.enabled)
                if grammarWorkbenchStatus.state == .connected {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                        GridRow { Text("Grammar revision"); Text("\(grammarWorkbenchStatus.grammarRevision)") }
                        GridRow { Text("Reloads"); Text("\(grammarWorkbenchStatus.reloadCount)") }
                        GridRow { Text("Document revision"); Text(grammarWorkbenchStatus.documentRevision.map(String.init) ?? "—") }
                        GridRow { Text("Parse status"); Text(grammarWorkbenchStatus.parseStatus ?? "—") }
                        GridRow { Text("Tokens"); Text("\(grammarWorkbenchStatus.tokenCount)") }
                        GridRow { Text("Diagnostics"); Text("\(grammarWorkbenchStatus.lexicalDiagnosticCount + grammarWorkbenchStatus.syntaxDiagnosticCount)") }
                        GridRow {
                            Text("Native artifact")
                            Text(grammarWorkbenchStatus.matchesNativeGrammar ? "matched" : "different")
                                .foregroundStyle(grammarWorkbenchStatus.matchesNativeGrammar
                                                 ? Color.green : Color.orange)
                        }
                    }
                    .font(.caption.monospacedDigit())
                    Button("Reload Now") { Task { await reloadGrammarWorkbench() } }
                        .controlSize(.small)
                } else if Self.grammarWorkbenchConfiguration == nil {
                    Text("Set MODEDIT_GRAMMAR_WORKBENCH_SERVICE to the grammar-workbench-service executable. The bundled PL/0 language-kit grammar is used unless MODEDIT_PL0_GRAMMAR supplies an experimental override.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Divider()
                Text("Grammar replacements are compiled atomically by Grammar Workbench. A rejected file leaves the previous grammar revision active.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var grammarWorkbenchTitle: String {
        switch grammarWorkbenchStatus.state {
        case .disconnected: "Grammar Workbench not configured"
        case .connecting: "Connecting to Grammar Workbench"
        case .connected: "Grammar Workbench hot reload"
        case .failed: "Grammar Workbench connection failed"
        }
    }

    private struct ParseRequest: Hashable {
        let revision: UInt64
        let engine: ParserEngine
    }

    @ViewBuilder
    private func comparisonContent(_ result: ParseResult) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Grammar recognition").font(.headline)
                ForEach(recognizers) { recognizer in
                    comparisonRow(name: recognizer.name, accepted: recognizer.accepted,
                                  detail: recognizer.detail)
                }
                Divider()
                ecosystemComparisonContent
                Divider()
                Text("Selected engine: \(result.parser.displayName)")
                    .font(.caption.monospaced())
                Text("LR and Earley are adapters over the directly linked ecosystem packages. The comparison runs the complete linked engine family in-process and preserves each engine's result.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var ecosystemComparisonContent: some View {
        HStack {
            Text("Ecosystem engines").font(.headline)
            Spacer()
            Button("Compare Engines", action: runEcosystemComparison)
                .controlSize(.small)
                .disabled(isComparingEcosystem)
        }
        switch ecosystemComparison {
        case .idle:
            Text("Ready to run the ten directly linked ecosystem parser engines against this revision.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .running:
            ProgressView("Running ten parser engines…")
                .controlSize(.small)
        case let .failure(message):
            Label(message, systemImage: "xmark.octagon.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .textSelection(.enabled)
        case let .success(comparison):
            Text("Agreement: \(comparison.agreement.rawValue) · grammar \(comparison.grammarFingerprint)")
                .font(.caption.monospaced())
                .foregroundStyle(comparison.agreement == .divergent ? Color.orange : Color.secondary)
            ForEach(comparison.engines) { observation in
                ecosystemComparisonRow(observation)
            }
        }
    }

    private func ecosystemComparisonRow(_ observation: EcosystemParserObservation) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: observation.accepted
                  ? "checkmark.circle.fill"
                  : observation.supported ? "xmark.circle.fill" : "minus.circle.fill")
                .foregroundStyle(observation.accepted
                                 ? Color.green : observation.supported ? Color.red : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(observation.parser.displayName).font(.subheadline.bold())
                if observation.supported {
                    Text(ecosystemDetail(observation))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                } else {
                    Text(observation.unsupportedReason ?? "unsupported")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func comparisonRow(name: String, accepted: Bool, detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: accepted ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(accepted ? .green : .red)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline.bold())
                Text(detail).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func traceContent(_ result: ParseResult) -> some View {
        switch result.algorithmArtifact {
        case let .lr(artifact):
            GeometryReader { geometry in
                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("LR · \(artifact.trace.count) events · reused \(artifact.reusedTokenCount) tokens")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        ForEach(artifact.trace) { event in
                            Text("\(event.id)  \(event.action.rawValue)  t\(event.tokenIndex) s\(event.state) depth \(event.stackDepth)  \(event.detail)")
                                .font(.caption.monospaced())
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: max(0, geometry.size.width - 20),
                           minHeight: max(0, geometry.size.height - 20), alignment: .topLeading)
                    .padding(10)
                    .textSelection(.enabled)
                }
            }
        case let .earley(artifact):
            GeometryReader { geometry in
                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Earley · \(artifact.trace.count) events · reused \(artifact.reusedChartColumnCount) columns · \(artifact.forest?.nodes.count ?? 0) forest nodes · \(artifact.forest?.nodes.filter { $0.kind == .packed }.count ?? 0) packed alternatives")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        ForEach(artifact.trace) { event in
                            Text("\(event.id)  \(event.action.rawValue)  chart[\(event.chartIndex)]  \(event.production)  dot \(event.dot) origin \(event.origin)")
                                .font(.caption.monospaced())
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: max(0, geometry.size.width - 20),
                           minHeight: max(0, geometry.size.height - 20), alignment: .topLeading)
                    .padding(10)
                    .textSelection(.enabled)
                }
            }
        case nil:
            VStack(spacing: 8) {
                Label("Reference parser", systemImage: "list.bullet.rectangle")
                    .font(.headline)
                Text("Select Generated SLR(1) or Earley Chart to inspect its native trace.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var runtimeContent: some View {
        switch runtime {
        case .idle:
            VStack(spacing: 8) {
                Label("Program not run", systemImage: "play.circle")
                    .font(.headline)
                Text("Compile and execute the current PL/0 source.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .running:
            ProgressView("Compiling and running…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failure(message):
            ScrollView {
                Label(message, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        case let .success(program, execution):
            GeometryReader { geometry in
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        Text("Completed · \(execution.executedInstructionCount) instructions · max stack \(execution.maximumStackDepth)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text("Globals").font(.headline)
                        if execution.globals.isEmpty {
                            Text("No global variables").foregroundStyle(.secondary)
                        } else {
                            ForEach(execution.globals) { value in
                                Text("\(value.name) = \(value.value)")
                                    .font(.caption.monospaced())
                            }
                        }
                        Divider()
                        Text("Bytecode").font(.headline)
                        ForEach(program.instructions) { instruction in
                            Button { reveal(instruction.range) } label: {
                                Text(instruction.listing)
                                    .font(.caption.monospaced())
                                    .fixedSize(horizontal: true, vertical: false)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    // Both scroll axes leave content unconstrained. Use the
                    // viewport as its minimum size so short listings stay at the
                    // top-left and wider instructions can still scroll intact.
                    .frame(minWidth: max(0, geometry.size.width - 20),
                           minHeight: max(0, geometry.size.height - 20), alignment: .topLeading)
                    .padding(10)
                    .textSelection(.enabled)
                }
            }
        }
    }

    private func refresh() async {
        do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
        guard !Task.isCancelled else { return }
        let snapshot = SourceSnapshot(version: revision, text: source(), edit: edit)
        let analysis = await adapter.analyze(
            snapshot, includeRecognizers: selectedView == .comparison)
        let parsed = analysis.parse
        guard !Task.isCancelled, parsed.version == revision else { return }
        sourceLinks = PL0InspectorSourceLinks(parsed)
        selectedLink = nil
        result = parsed
        semantics = analysis.semantics
        recognizers = analysis.recognizers
        if let grammarWorkbenchSession {
            do {
                grammarWorkbenchStatus = try await grammarWorkbenchSession.updateDocument(
                    snapshot.text, revision: revision)
            } catch {
                grammarWorkbenchStatus = await grammarWorkbenchSession.status()
            }
        }
    }

    private static var grammarWorkbenchConfiguration: (service: URL, grammar: URL?)? {
        let environment = ProcessInfo.processInfo.environment
        guard let service = environment["MODEDIT_GRAMMAR_WORKBENCH_SERVICE"],
              !service.isEmpty else { return nil }
        let grammar = environment["MODEDIT_PL0_GRAMMAR"].flatMap {
            $0.isEmpty ? nil : URL(fileURLWithPath: $0)
        }
        return (URL(fileURLWithPath: service), grammar)
    }

    private var isComparingEcosystem: Bool {
        if case .running = ecosystemComparison { true } else { false }
    }

    private func ecosystemDetail(_ observation: EcosystemParserObservation) -> String {
        var parts = [observation.status, "\(observation.derivations) derivation(s)"]
        if let forestNodes = observation.forestNodes {
            parts.append("\(forestNodes) forest nodes")
        }
        if observation.ambiguous == true { parts.append("ambiguous") }
        if observation.productionIdentified { parts.append("production IDs") }
        return parts.joined(separator: " · ")
    }

    private func runEcosystemComparison() {
        let requestedRevision = revision
        let snapshot = SourceSnapshot(version: requestedRevision, text: source())
        ecosystemComparison = .running
        Task {
            do {
                let comparison = try await adapter.compare(snapshot)
                guard requestedRevision == revision else { return }
                ecosystemComparison = .success(comparison)
            } catch {
                guard requestedRevision == revision else { return }
                ecosystemComparison = .failure(String(describing: error))
            }
        }
    }

    private func watchGrammarWorkbench() async {
        guard let configuration = Self.grammarWorkbenchConfiguration else { return }
        grammarWorkbenchStatus = GrammarWorkbenchHotReloadStatus(
            state: .connecting, message: "Launching Grammar Workbench service…")
        do {
            let transport = try GrammarWorkbenchProcessTransport(
                executableURL: configuration.service)
            let session = GrammarWorkbenchHotReloadSession(transport: transport)
            grammarWorkbenchSession = session
            grammarSource = try configuration.grammar.map {
                try String(contentsOf: $0, encoding: .utf8)
            } ?? PL0LanguageKit.bundled.artifact.source
            grammarWorkbenchStatus = try await session.connect(
                grammar: grammarSource, document: source(), revision: revision)
            guard let grammarURL = configuration.grammar else { return }
            var modification = try modificationDate(grammarURL)
            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(500))
                let next = try modificationDate(grammarURL)
                guard next != modification else { continue }
                modification = next
                await reloadGrammarWorkbench()
            }
        } catch is CancellationError {
            return
        } catch {
            grammarWorkbenchStatus = GrammarWorkbenchHotReloadStatus(
                state: .failed, message: String(describing: error))
        }
    }

    private func reloadGrammarWorkbench() async {
        guard let configuration = Self.grammarWorkbenchConfiguration,
              let grammarWorkbenchSession else { return }
        do {
            let candidate = try configuration.grammar.map {
                try String(contentsOf: $0, encoding: .utf8)
            } ?? PL0LanguageKit.bundled.artifact.source
            grammarWorkbenchStatus = try await grammarWorkbenchSession.reload(
                grammar: candidate)
            grammarSource = candidate
        } catch {
            grammarWorkbenchStatus = await grammarWorkbenchSession.status()
        }
    }

    private func modificationDate(_ url: URL) throws -> Date {
        let values = try url.resourceValues(forKeys: [.contentModificationDateKey])
        return values.contentModificationDate ?? .distantPast
    }

    private var isRunning: Bool {
        if case .running = runtime { true } else { false }
    }

    private func runProgram() {
        let requestedRevision = revision
        let snapshot = SourceSnapshot(version: requestedRevision, text: source())
        runtime = .running
        selectedView = .runtime
        Task {
            let completed: RuntimeState
            do {
                let execution = try await adapter.compileAndRun(snapshot)
                completed = .success(execution.program, execution.result)
            } catch {
                completed = .failure(String(describing: error))
            }
            guard requestedRevision == revision else { return }
            runtime = completed
        }
    }

    private func elapsed(_ result: ParseResult) -> String {
        let total = result.metrics.lexingNanoseconds + result.metrics.parsingNanoseconds
        return String(format: "%.3f ms", Double(total) / 1_000_000)
    }

    private func summary(_ result: ParseResult) -> String {
        let lex = result.metrics.incrementalLexing
        let parse = result.metrics.incrementalParsing
        let lexReuse = lex.incremental
            ? " · scan \(lex.scannedUTF16Length) · lex reuse \(lex.reusedPrefixTokenCount + lex.reusedSuffixTokenCount)"
            : " · full lex"
        let parseReuse = parse.incremental
            ? " · parse reuse \(parse.reusedNodeCount)n/\(parse.reusedTokenCount)t"
            : " · full parse"
        let semanticReuse = semantics.map {
            let metrics = $0.reuseMetrics
            return metrics.incremental
                ? " · sem reuse \(metrics.reusedSymbolCount)s/\(metrics.reusedReferenceCount)r"
                : " · full sem"
        } ?? ""
        return "v\(result.version) · \(result.metrics.tokenCount) tokens\(lexReuse)\(parseReuse)\(semanticReuse) · \(elapsed(result))"
    }

    private func semanticReuseSummary(_ metrics: PL0SemanticReuseMetrics) -> String {
        guard metrics.incremental else {
            return "Full semantic analysis · \(metrics.rebuiltSymbolCount) symbols · \(metrics.rebuiltReferenceCount) references"
        }
        return "Semantic reuse from v\(metrics.baseVersion.map(String.init) ?? "—") · \(metrics.reusedSymbolCount) symbols · \(metrics.reusedReferenceCount) references · \(metrics.dependencyInvalidationCount) invalidated"
    }

}
