# PL/0 syntax-directed compilation

The kit's optional execution product now compiles its normalized parser-owned
CST and the semantic facts already supplied by editing. ModEdit's Run/Compile
APIs need no changes. Source versions and grammar fingerprints must agree;
existing diagnostics still prevent compilation.

The parser supplies operator roles as well as declaration/reference roles. The
lowerer follows nesting and child order for precedence and associativity, uses
bound symbol IDs and semantic slots/levels/constants, and emits branches and
procedure addresses. It does not recognize PL/0 grammar from token order.
The VM and its runtime bounds remain unchanged. Compiler, syntax adapter,
lowerer and VM have separate discoverable files in PL0Execution.

Bytecode source locations for operators, literals and names remain tied to their
syntax ranges; block/control-flow instructions use the owning construct's span.
Additional operator children can change CST inspection/serialization shapes.
Bytecode is still rebuilt for a compile request; no incremental bytecode or IR
reuse is claimed. Existing parser/semantic reuse remains upstream.

See the sibling kit's Docs/SyntaxCompilation.md for invariants and the reading
path. The candidate passes 111 kit tests and the full 419-test editor suite;
focused checks also run after the final file-only organization.

Published integration: ModEdit requires PL0-LanguageKit 0.17.2. Its manifest,
ecosystem snapshot and public lockfiles record that release. The local PL/0
override is removed; normal builds need no sibling checkout.
ModEdit remains uncommitted and unpushed.

Published-release verification: normal macOS packaging/resources, the normal
iPad simulator build and all 30 PL/0-focused editor tests pass against 0.17.2
with no editable dependencies.
