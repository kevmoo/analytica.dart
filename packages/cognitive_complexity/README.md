Long, complex functions are hard for humans (and AI agents) to understand.
Asking an agent to "refactor the code to make it cleaner" is poorly defined and
leaves the agent to make arbitrary decisions.

This Dart package, GitHub Action, and AI agent skill make finding and fixing
overly complex logic easy, reliable, and repeatable by implementing the
[Cognitive Complexity principles][whitepaper] articulated by SonarSource.

## ✨ Features

- **Modern Dart 3 AST Support**: Natively parses switch expressions, pattern
  guards (`when` clauses), and collection control flow structures.
- **Deterministic Engine**: Calculates complexity algorithmically without LLM
  calls, external network requests, or token latency.
- **Statement Data-Flow Analysis (`data_flow`)**: Evaluates variable inputs,
  mutations, and downstream live outputs for arbitrary statement slices to power
  automated method extraction.
- **Acyclic File Decomposition (`file_split`)**: Analyzes intra-file declaration
  dependencies, LCOM4 cohesion islands, and strongly connected components to
  recommend clean standalone library or `part` cuts.
- **Shallow Helper Detection (`shallow`)**: Detects single-caller pass-through
  micro-helpers and high-arity parameter clumps, simulating exact caller
  Cognitive Complexity after re-inlining.
- **Git Diff Analysis & Ratchet**: Compares working copy changes against a
  target base ref to isolate complexity deltas (Δ) in modified functions.
- **Lightweight GitHub Action**: Exposes workflow annotations and markdown
  summary tables for automated CI quality gates.

## ⚡ Quick Start

### CLI (On-Demand)

Run the scanner directly in any Dart or Flutter project without prior
installation:

```bash
dart run cognitive_complexity@
```

_(Requires Dart SDK **3.12.0 or greater**)_.

### `cognitive_complexity` CLI Options

<!-- CLI_README_START cognitive_complexity -->

```console
$ cognitive_complexity --help
Dart & Flutter Cognitive Complexity Calculator

Usage: dart run cognitive_complexity [options] [<file_or_directory>...]

Without targets, scans lib/ (or every workspace member and packages/*/lib, pkgs/*/lib in monorepos).
Pass "-" as a target to read Dart source from stdin.

Options:
-h, --help                          Print this usage information.
-t, --threshold                     Minimum complexity score to include in output.
                                    (defaults to "0")
-f, --fail-threshold                Exit with non-zero code if any function score exceeds this value.
    --max-file-lines=<lines>        Opt-in maximum physical line count per source file (0 = disabled). Exits with non-zero code when exceeded.
    --max-function-lines=<lines>    Opt-in maximum line span per function/method declaration (0 = disabled). Exits with non-zero code when exceeded.
-d, --git-diff=<git-ref>            Git reference to compare against. Only evaluates modified files and function complexity deltas.
    --fail-on-increase              When using --git-diff, exit with non-zero code if any function increased in complexity. When --fail-threshold is also set, only increases that exceed the threshold fail.
    --format                        Output format.
                                    [text (default), json, github]
-v, --verbose                       With --format=text, add a Breakdown column (branches, nesting, boolean operators, max depth) and tag `_test.dart` entrypoints. JSON output always includes these fields.
    --comment-output=<path>         With --format=github, also write a standalone report to this path, ordered by significance and capped by --max-comment-rows. Intended for posting as a PR comment while the step summary keeps the full table.
    --max-comment-rows=<count>      Maximum table rows in --comment-output (0 = unlimited). GitHub rejects comment bodies over 65536 characters.
                                    (defaults to "0")
    --comment-on-clean              With --comment-output, also write the report when there are no violations or complexity regressions.
    --coverage=<lcov.info>          Optional path to an LCOV coverage file (e.g. coverage/lcov.info from "dart test --coverage-path=coverage/lcov.info" or "flutter test --coverage") to annotate declarations with line coverage. Repeatable for multi-package workspaces.
    --exclude=<glob>                Glob patterns of files/directories to exclude (repeatable or comma-separated).
    --[no-]ignore-generated         Exclude generated files (*.g.dart, *.freezed.dart, *.mocks.dart, etc.).
                                    (defaults to on)
```

<!-- CLI_README_END cognitive_complexity -->

### `data_flow` CLI Options

<!-- CLI_README_START data_flow -->

```console
$ data_flow --help
Dart Data-Flow & Method Extraction Analyzer

Analyzes a target slice of code inside a Dart function and deterministically
calculates required parameters (inputs), modified variables (mutations),
and live return values (outputs) for safe method extraction.

Usage: dart run cognitive_complexity:data_flow [options] <file.dart[:start-end]>

Examples:
  # Analyze lines 45 through 80 of auth.dart (Agent-first JSON default)
  dart run cognitive_complexity:data_flow lib/src/auth.dart:45-80

  # Analyze with explicit flags and custom helper name
  dart run cognitive_complexity:data_flow --lines=45-80 --name=_validateToken lib/src/auth.dart

  # Human-readable terminal output
  dart run cognitive_complexity:data_flow --format=text lib/src/auth.dart:45-80

Options:
-h, --help        Print this usage information.
-l, --lines       Target 1-based line range of the code block to extract (e.g. 45-80).
-n, --name        Name for the proposed extracted helper function.
                  (defaults to "_extracted")
-f, --format      Output format.
                  [json (default), text]
    --sdk-path    Path to the Dart SDK root used for analysis. Defaults to auto-discovery (running VM, DART_SDK environment variable, PATH, FLUTTER_ROOT).
```

<!-- CLI_README_END data_flow -->

### `file_split` CLI Options

<!-- CLI_README_START file_split -->

```console
$ file_split --help
Dart File Decomposition & Acyclic Dependency Cut Advisor (file_split)

Usage: dart run cognitive_complexity:file_split [options] <file_or_dir>...

Options:
-h, --help                         Print this usage information.
    --target-lines=<lines>         Target maximum line count per extracted file cluster.
                                   (defaults to "800")
    --min-cluster-lines=<lines>    Minimum line count for a standalone extracted cluster (prevents micro-fragmentation).
                                   (defaults to "40")
    --[no-]use-parts               Allow or prefer `part` / `part of` directives when decomposing oversized classes or tightly coupled SCCs (defaults to auto-detect with user confirmation prompt).
    --format                       Output format (text or json). JSON output is always an array with one report per analyzed file.
                                   [text (default), json]
    --sdk-path                     Path to the Dart SDK root (overrides auto-discovery).
```

<!-- CLI_README_END file_split -->

### `shallow` CLI Options

Each finding is classified by the caller's simulated Cognitive Complexity after
inlining. Treat findings as prompts to review, not a gate to clear:

- `SAFE_INLINE`: the caller stays below `--max-caller-cc`.
- `ZERO_HEADROOM`: the caller lands exactly on `--max-caller-cc`.
- `SIBLING_STEP`: the helper is one step of a sequence, whatever inlining it
  would cost. Another callee of the same caller, in the same file and enclosing
  type, shares 2+ leading camelCase name tokens with it (`_readProcEnviron` /
  `_readProcCwd`), two or more share its leading verb, or one shares its verb
  and arity (both must span more than one line). Calls on another receiver
  (`other.parse()`) don't count. The `Facts:` line names the siblings. Inline
  all of them or none.
- `FLATTEN_AND_INLINE`: the caller lands up to 7 points over the ceiling;
  flatten a guard clause first.
- `LOAD_BEARING`: the helper carries real complexity; keep it.

Only `SAFE_INLINE` counts toward `--only-safe` and `--fail-on-safe-inline`.
`ZERO_HEADROOM` and `SIBLING_STEP` helpers are also not absorbed into the
caller's running score when later siblings are simulated.

<!-- CLI_README_START shallow -->

```console
$ shallow --help
Dart Single-Caller Shallow Helper & Inlining Advisor (shallow)

Detects single-caller pass-through helpers, parameter clumps, and micro-helpers,
and simulates exact caller Cognitive Complexity after re-inlining.

Usage: dart run cognitive_complexity:shallow [options] [file_or_directory...]

Options:
-h, --help                     Print this usage information.
    --max-caller-cc=<score>    Caller Cognitive Complexity ceiling after inlining. Below it a candidate is SAFE_INLINE; exactly on it is ZERO_HEADROOM.
                               (defaults to "15")
    --max-params=<count>       Parameter count threshold at or above which a single-caller function is flagged as HIGH_ARITY.
                               (defaults to "5")
    --only-safe                Only output SAFE_INLINE candidates where inlining keeps caller complexity below --max-caller-cc.
-d, --git-diff=<git-ref>       Git reference to compare against. Only reports shallow helpers in modified files.
    --fail-on-safe-inline      Exit with non-zero code if any SAFE_INLINE single-caller shallow helper is found.
    --format                   Output format (text or json).
                               [text (default), json]
    --exclude=<glob>           Glob patterns of files/directories to exclude (repeatable or comma-separated).
    --[no-]ignore-generated    Exclude generated files (*.g.dart, *.freezed.dart, *.mocks.dart, etc.).
                               (defaults to on)
```

<!-- CLI_README_END shallow -->

### Library API

Add `cognitive_complexity` to your `pubspec.yaml`:

```dart @example example/analyze_path.dart
import 'package:cognitive_complexity/cognitive_complexity.dart';

void main() {
  final analyzer = ComplexityAnalyzer();
  final results = analyzer.analyzePath('lib');

  for (final res in results) {
    print(
      '${res.name}: score is ${res.score} (${res.filePath}:L${res.startLine})',
    );
  }
}
```

### Suppressing Findings

Use comment directives (shared across `package:analytica` tools) to suppress
complexity or line-limit checks for irreducible state machines, generated lookup
tables, or individual functions:

- **File-level suppression**: Place `// cognitive_complexity:ignore_for_file`
  anywhere in the file.
- **Declaration-level suppression**: Place `// cognitive_complexity:ignore` on
  the line immediately preceding a function, method, or constructor.

### GitHub Actions

Add automated complexity audits to `.github/workflows/complexity.yml`:

```yaml
name: Cognitive Complexity Audit

on:
  pull_request:
    branches: [main]

jobs:
  audit:
    runs-on: ubuntu-latest
    permissions:
      pull-requests: write # Required for sticky PR comment summaries
      contents: read
    steps:
      - name: Checkout Repository
        uses: actions/checkout@v7
        with:
          fetch-depth: 0 # Full history required for diff-base merge-base comparison

      - name: Setup Dart SDK
        uses: dart-lang/setup-dart@v1

      - name: Run Complexity Scanner
        uses: kevmoo/analytica.dart/packages/cognitive_complexity@main
        with:
          diff-base: origin/${{ github.base_ref }}
          fail-threshold: 15
          fail-on-increase: true
```

#### Action Inputs Reference

| Input                | Default  | Description                                                                           |
| :------------------- | :------: | :------------------------------------------------------------------------------------ |
| `targets`            |  _Auto_  | Directories or files to scan. Auto-discovers `lib/` or workspace package libs.        |
| `threshold`          |   `0`    | Minimum score required to include a declaration in summary tables.                    |
| `fail-threshold`     |   `15`   | Maximum complexity ceiling allowed before failing the build.                          |
| `max-file-lines`     |   `0`    | Opt-in maximum physical line count per source file (`0` = disabled).                  |
| `max-function-lines` |   `0`    | Opt-in maximum line span per function/method declaration (`0` = disabled).            |
| `scan-mode`          |  `diff`  | Scan mode: `diff` (PR/base diff) or `full` (scan all `targets`, skipping diff).       |
| `diff-base`          |  _Auto_  | Git ref to compare against (e.g. `origin/main`). Auto-detects PR base.                |
| `fail-on-increase`   | `false`  | When `true`, blocks PR merge on complexity increases exceeding `fail-threshold`.      |
| `format`             | `github` | Output format: `github` (annotations + step summary), `text`, or `json`.              |
| `comment-mode`       |  `auto`  | PR comment policy: `auto` (violations/increases), `on-violation`, `always`, or `off`. |
| `max-comment-rows`   |   `0`    | Maximum table rows in the sticky PR comment (0 = unlimited).                          |
| `coverage`           |  _None_  | Optional LCOV path (or newline-separated list) to annotate declaration coverage.      |

## 🧠 AI Agent Integration

This repository packages an agent skill (`dart-cognitive-complexity`) to train
AI pair programmers on Cognitive Complexity scoring and refactoring patterns:

Install using either the dart skills CLI:

```bash
dart run skills@ add kevmoo/analytica.dart --skill dart-cognitive-complexity
```

Or npx skills:

```bash
npx skills add kevmoo/analytica.dart --skill dart-cognitive-complexity
```

## 📚 Documentation & Guides

Explore in-depth documentation in the [`doc/`](doc/) directory:

- 📐 [Scoring Model & Specification](doc/scoring.md): Complete scoring table,
  nesting multipliers, and Dart 3 AST nuances.
- 💻 [CLI Reference & CI Ratcheting](doc/cli.md): Command-line options, git diff
  delta evaluation, and exit codes.
- 🔄 [Statement Data-Flow Analysis](doc/data_flow.md): Statement slicing,
  variable lifecycles, and automated method extraction helper.

[whitepaper]: https://www.sonarsource.com/docs/CognitiveComplexity.pdf
