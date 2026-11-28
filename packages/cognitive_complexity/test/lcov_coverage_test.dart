import 'dart:convert';
import 'dart:io';

import 'package:analytica/testing.dart';
import 'package:checks/checks.dart';
import 'package:cognitive_complexity/cognitive_complexity.dart';
import 'package:cognitive_complexity/src/complexity/cli.dart';
import 'package:cognitive_complexity/src/complexity/github_reporter.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;

void main() {
  group('DeclarationCoverage', _declarationCoverageTests);
  group('LcovCoverage.parse', _lcovParseTests);
  group('LcovCoverage scoping and merging', _lcovScopingAndMergeTests);
  group('CLI --coverage integration', () {
    _regularCliTests();
    _diagnosticAndScopeCliTests();
    _gitDiffCliTests();
    _validationCliTests();
  });
}

void _declarationCoverageTests() {
  test('computes percent, short format, toString, and JSON for loaded '
      'coverage', () {
    const cov = DeclarationCoverage(
      loaded: true,
      coveredLines: 5,
      executableLines: 12,
      uncoveredLines: [48, 49, 50, 52, 61, 62],
    );

    check(cov.percent).equals(41.7);
    check(cov.formatShort()).equals('42% (5/12)');
    check(cov.toString()).equals('DeclarationCoverage(42% (5/12))');
    check(cov.formatUncoveredRanges()).equals('L48-50, L52, L61-62');
    check(cov.toJson()).deepEquals({
      'loaded': true,
      'covered_lines': 5,
      'executable_lines': 12,
      'percent': 41.7,
      'uncovered_lines': [48, 49, 50, 52, 61, 62],
    });
  });

  test('clamps partial formatShort percentages to 1%..99% while keeping '
      'percent exact', () {
    const almostFull = DeclarationCoverage(
      loaded: true,
      coveredLines: 249,
      executableLines: 250,
      uncoveredLines: [120],
    );
    check(almostFull.percent).equals(99.6);
    check(almostFull.formatShort()).equals('99% (249/250)');
    check(almostFull.formatUncoveredRanges()).equals('L120');

    const barelyCovered = DeclarationCoverage(
      loaded: true,
      coveredLines: 1,
      executableLines: 250,
      uncoveredLines: [10, 11],
    );
    check(barelyCovered.percent).equals(0.4);
    check(barelyCovered.formatShort()).equals('1% (1/250)');
    check(barelyCovered.formatUncoveredRanges()).equals('L10-11');

    const full = DeclarationCoverage(
      loaded: true,
      coveredLines: 10,
      executableLines: 10,
      uncoveredLines: [],
    );
    check(full.formatShort()).equals('100% (10/10)');
    check(full.formatUncoveredRanges()).isEmpty;
  });

  test('treats unloaded file as 0.0% coverage', () {
    const cov = DeclarationCoverage(
      loaded: false,
      coveredLines: 0,
      executableLines: 0,
      uncoveredLines: [],
    );

    check(cov.percent).equals(0.0);
    check(cov.formatShort()).equals('0% (unloaded)');
    check(cov.toString()).equals('DeclarationCoverage(0% (unloaded))');
    check(cov.formatUncoveredRanges()).isEmpty;
  });

  test('returns null percent and n/a when loaded file has 0 executable lines '
      'in declaration', () {
    const cov = DeclarationCoverage(
      loaded: true,
      coveredLines: 0,
      executableLines: 0,
      uncoveredLines: [],
    );

    check(cov.percent).isNull;
    check(cov.formatShort()).equals('n/a');
  });

  test('caps formatUncoveredRanges when disjoint ranges exceed maxRanges and '
      'omits ranges at 0% coverage', () {
    const cov = DeclarationCoverage(
      loaded: true,
      coveredLines: 1,
      executableLines: 8,
      uncoveredLines: [2, 4, 6, 8, 10, 12, 13],
    );

    check(
      cov.formatUncoveredRanges(maxRanges: 3),
    ).equals('L2, L4, L6, +3 more');
    check(
      cov.formatUncoveredRanges(maxRanges: 0),
    ).equals('L2, L4, L6, L8, L10, L12-13');

    const zeroCovered = DeclarationCoverage(
      loaded: true,
      coveredLines: 0,
      executableLines: 3,
      uncoveredLines: [40, 42, 45],
    );
    check(zeroCovered.formatUncoveredRanges()).isEmpty;
    check(
      zeroCovered.toJson()['uncovered_lines'],
    ).isA<List<int>>().deepEquals([40, 42, 45]);
  });
}

void _lcovParseTests() {
  test('parses SF/DA records, checksums, and merges duplicate SF blocks', () {
    const lcov = '''
TN:suite_1
SF:lib/a.dart
FN:1,foo
FNDA:1,foo
DA:2,1
DA:3,0,deadbeef
DA:4,0
BRDA:3,0,0,1
LF:3
LH:1
end_of_record
SF:lib/a.dart
DA:3,2
DA:5,0
end_of_record
''';
    final coverage = LcovCoverage.parse(lcov, baseDirectory: '/repo');

    final cov = coverage.coverageFor(
      filePath: 'lib/a.dart',
      startLine: 1,
      endLine: 6,
    )!;
    check(cov.loaded).isTrue;
    check(cov.executableLines).equals(4);
    check(cov.coveredLines).equals(2);
    check(cov.uncoveredLines).deepEquals([4, 5]);
    check(cov.percent).equals(50.0);

    final unloaded = coverage.coverageFor(
      filePath: 'lib/missing.dart',
      startLine: 1,
      endLine: 10,
    )!;
    check(unloaded.loaded).isFalse;
    check(unloaded.percent).equals(0.0);
  });

  test('merges uncovered lines across non-executable gaps unless a covered '
      'line sits between them, and skips ranges at 0%', () {
    const lcov = '''
SF:lib/a.dart
DA:10,1
DA:12,0
DA:15,0
DA:18,1
DA:20,0
DA:24,0
DA:28,0
DA:40,0
DA:45,0
DA:50,0
end_of_record
''';
    final coverage = LcovCoverage.parse(lcov, baseDirectory: '/repo');

    final partial = coverage.coverageFor(
      filePath: 'lib/a.dart',
      startLine: 10,
      endLine: 30,
    )!;
    check(partial.coveredLines).equals(2);
    check(partial.executableLines).equals(7);
    check(partial.uncoveredLines).deepEquals([12, 15, 20, 24, 28]);
    check(partial.formatUncoveredRanges()).equals('L12-15, L20-28');

    final zero = coverage.coverageFor(
      filePath: 'lib/a.dart',
      startLine: 40,
      endLine: 55,
    )!;
    check(zero.coveredLines).equals(0);
    check(zero.executableLines).equals(3);
    check(zero.formatUncoveredRanges()).isEmpty;
    check(
      zero.toJson()['uncovered_lines'],
    ).isA<List<int>>().deepEquals([40, 45, 50]);
  });

  test(
    'normalizes Windows backslashes and resolves packageDirectory',
    () async {
      await d.dir('pkg', [
        d.dir('lib', [d.file('sample.dart', 'void f() {}\n')]),
        d.dir('coverage', [
          d.file('lcov.info', r'''
SF:lib\sample.dart
DA:1,3
end_of_record
'''),
        ]),
      ]).create();

      final pkgDir = p.join(d.sandbox, 'pkg');
      final lcovPath = p.join(pkgDir, 'coverage', 'lcov.info');
      final samplePath = p.join(pkgDir, 'lib', 'sample.dart');

      final fromFile = LcovCoverage.fromFile(
        lcovPath,
        baseDirectory: d.sandbox,
      );
      final cov = fromFile.coverageFor(
        filePath: samplePath,
        startLine: 1,
        endLine: 1,
      )!;
      check(cov.loaded).isTrue;
      check(cov.coveredLines).equals(1);
      check(cov.executableLines).equals(1);

      final parsed = LcovCoverage.parse(
        'SF:lib/sample.dart\nDA:1,2\nend_of_record\n',
        baseDirectory: d.sandbox,
        packageDirectory: pkgDir,
      );
      final parsedCov = parsed.coverageFor(
        filePath: samplePath,
        startLine: 1,
        endLine: 1,
      );
      check(
        parsedCov,
      ).isNotNull().has('coveredLines', (c) => c.coveredLines).equals(1);
    },
  );

  test('fromFile throws FormatException on directory and FileSystemException '
      'when missing', () async {
    await d.dir('cov_dir').create();

    check(
        () => LcovCoverage.fromFile(p.join(d.sandbox, 'cov_dir')),
      ).throws<FormatException>().has('message', (e) => e.message)
      ..contains('--coverage-path=coverage/lcov.info')
      ..contains('flutter test --coverage');

    check(
      () => LcovCoverage.fromFile(p.join(d.sandbox, 'nope.info')),
    ).throws<FileSystemException>();
  });

  test('accepts TN-only empty LCOV, skips malformed/overflow DA lines, and '
      'rejects non-LCOV content', () {
    final tnOnly = LcovCoverage.parse(
      'TN:empty_suite\n\n',
      baseDirectory: '/repo',
    );
    check(
      tnOnly.coverageFor(filePath: 'lib/a.dart', startLine: 1, endLine: 10),
    ).isNull;

    final withBadDa = LcovCoverage.parse('''
SF:lib/a.dart
DA:0,1
DA:1,-5
DA:2,99999999999999999999999999
DA:3,1
end_of_record
''', baseDirectory: '/repo');
    final cov = withBadDa.coverageFor(
      filePath: 'lib/a.dart',
      startLine: 1,
      endLine: 5,
    )!;
    check(cov.executableLines).equals(1);
    check(cov.coveredLines).equals(1);

    check(
        () => LcovCoverage.parse('{"type":"CodeCoverage","coverage":[]}'),
      ).throws<FormatException>().has('message', (e) => e.message)
      ..contains('No LCOV coverage records')
      ..contains('--coverage-path=coverage/lcov.info');
  });

  test(
    'filters DA lines to [startLine, endLine] and supports absolute SF',
    () async {
      await d.dir('abs_pkg', [
        d.dir('lib', [d.file('two.dart', '// line 1\n')]),
      ]).create();
      final absFile = p.join(d.sandbox, 'abs_pkg', 'lib', 'two.dart');
      final coverage = LcovCoverage.parse('''
SF:$absFile
DA:1,1
DA:5,1
DA:7,0
DA:10,1
DA:12,0
end_of_record
''');
      final first = coverage.coverageFor(
        filePath: absFile,
        startLine: 5,
        endLine: 10,
      )!;
      check(first.loaded).isTrue;
      check(first.executableLines).equals(3);
      check(first.coveredLines).equals(2);
      check(first.uncoveredLines).deepEquals([7]);
    },
  );
}

void _lcovScopingAndMergeTests() {
  test('scopes 0% (unloaded) to LCOV lib/ roots and returns null for test/, '
      'bin/, and uncovered sibling packages', () async {
    await d.dir('ws', [
      d.file('pubspec.yaml', 'name: ws\n'),
      d.dir('packages', [
        d.dir('pkg_a', [
          d.file('pubspec.yaml', 'name: pkg_a\n'),
          d.dir('lib', [
            d.file('covered.dart', 'void a() {}\n'),
            d.file('unloaded.dart', 'void b() {}\n'),
            d.dir('src', [
              d.dir('lib', [d.file('nested.dart', 'void n() {}\n')]),
            ]),
          ]),
          d.dir('bin', [d.file('cli.dart', 'void main() {}\n')]),
          d.dir('test', [d.file('a_test.dart', 'void main() {}\n')]),
        ]),
        d.dir('pkg_b', [
          d.file('pubspec.yaml', 'name: pkg_b\n'),
          d.dir('lib', [d.file('other.dart', 'void c() {}\n')]),
        ]),
      ]),
    ]).create();

    final wsDir = p.join(d.sandbox, 'ws');
    final nestedFile = p.join(
      wsDir,
      'packages',
      'pkg_a',
      'lib',
      'src',
      'lib',
      'nested.dart',
    );
    final coverage = LcovCoverage.parse('''
SF:$nestedFile
DA:1,1
end_of_record
''', baseDirectory: wsDir);

    // Absent sibling under pkg_a/lib (even though SF was inside lib/src/lib/)
    final unloaded = coverage.coverageFor(
      filePath: p.join(wsDir, 'packages', 'pkg_a', 'lib', 'unloaded.dart'),
      startLine: 1,
      endLine: 1,
    );
    check(unloaded).isNotNull().has('loaded', (c) => c.loaded).isFalse;

    // Out-of-scope files return null
    check(
      coverage.coverageFor(
        filePath: p.join(wsDir, 'packages', 'pkg_a', 'test', 'a_test.dart'),
        startLine: 1,
        endLine: 1,
      ),
    ).isNull;
    check(
      coverage.coverageFor(
        filePath: p.join(wsDir, 'packages', 'pkg_a', 'bin', 'cli.dart'),
        startLine: 1,
        endLine: 1,
      ),
    ).isNull;
    check(
      coverage.coverageFor(
        filePath: p.join(wsDir, 'packages', 'pkg_b', 'lib', 'other.dart'),
        startLine: 1,
        endLine: 1,
      ),
    ).isNull;
  });

  test('resolves nested coverage/unit/lcov.info and symlinked LCOV files to '
      'their owning package without colliding with monorepo root', () async {
    await d.dir('mono', [
      d.file('pubspec.yaml', 'name: mono\n'),
      d.dir('lib', [d.file('main.dart', 'void rootMain() {}\n')]),
      d.dir('packages', [
        d.dir('foo', [
          d.file('pubspec.yaml', 'name: foo\n'),
          d.dir('lib', [d.file('main.dart', 'void pkgMain() {}\n')]),
          d.dir('coverage', [
            d.dir('unit', [
              d.file('lcov.info', '''
SF:lib/main.dart
DA:1,5
end_of_record
'''),
            ]),
          ]),
        ]),
      ]),
    ]).create();

    final monoDir = p.join(d.sandbox, 'mono');
    final nestedLcov = p.join(
      monoDir,
      'packages',
      'foo',
      'coverage',
      'unit',
      'lcov.info',
    );
    final linkPath = p.join(d.sandbox, 'latest.lcov');
    Link(linkPath).createSync(nestedLcov);

    for (final path in [nestedLcov, linkPath]) {
      final coverage = LcovCoverage.fromFile(path, baseDirectory: monoDir);
      final pkgCov = coverage.coverageFor(
        filePath: p.join(monoDir, 'packages', 'foo', 'lib', 'main.dart'),
        startLine: 1,
        endLine: 1,
      );
      check(pkgCov).isNotNull()
        ..has('loaded', (c) => c.loaded).isTrue
        ..has('coveredLines', (c) => c.coveredLines).equals(1);

      check(
        coverage.coverageFor(
          filePath: p.join(monoDir, 'lib', 'main.dart'),
          startLine: 1,
          endLine: 1,
        ),
      ).isNull;
    }
  });

  test('fromFiles merges per-package LCOVs with colliding SF:lib/main.dart '
      'paths, sums hits, and unions covered lib/ roots', () async {
    await d.dir('multi', [
      d.dir('packages', [
        d.dir('a', [
          d.file('pubspec.yaml', 'name: a\n'),
          d.dir('lib', [
            d.file('main.dart', 'void a1() {}\nvoid a2() {}\n'),
            d.file('unloaded_a.dart', 'void ua() {}\n'),
          ]),
          d.dir('coverage', [
            d.file('lcov.info', '''
SF:lib/main.dart
DA:1,1
DA:2,0
end_of_record
'''),
          ]),
        ]),
        d.dir('b', [
          d.file('pubspec.yaml', 'name: b\n'),
          d.dir('lib', [
            d.file('main.dart', 'void b1() {}\n'),
            d.file('unloaded_b.dart', 'void ub() {}\n'),
          ]),
          d.dir('coverage', [
            d.file('lcov.info', '''
SF:lib/main.dart
DA:1,4
end_of_record
'''),
            d.file('extra.info', '''
SF:${p.join(d.sandbox, 'multi', 'packages', 'a', 'lib', 'main.dart')}
DA:2,2
end_of_record
'''),
          ]),
        ]),
      ]),
    ]).create();

    final multiDir = p.join(d.sandbox, 'multi');
    final coverage = LcovCoverage.fromFiles([
      p.join(multiDir, 'packages', 'a', 'coverage', 'lcov.info'),
      p.join(multiDir, 'packages', 'b', 'coverage', 'lcov.info'),
      p.join(multiDir, 'packages', 'b', 'coverage', 'extra.info'),
    ], baseDirectory: multiDir);

    final aMain = coverage.coverageFor(
      filePath: p.join(multiDir, 'packages', 'a', 'lib', 'main.dart'),
      startLine: 1,
      endLine: 2,
    )!;
    check(aMain.coveredLines).equals(2);
    check(aMain.executableLines).equals(2);

    final bMain = coverage.coverageFor(
      filePath: p.join(multiDir, 'packages', 'b', 'lib', 'main.dart'),
      startLine: 1,
      endLine: 1,
    )!;
    check(bMain.coveredLines).equals(1);

    check(
      coverage.coverageFor(
        filePath: p.join(multiDir, 'packages', 'a', 'lib', 'unloaded_a.dart'),
        startLine: 1,
        endLine: 1,
      ),
    ).isNotNull().has('loaded', (c) => c.loaded).isFalse;
    check(
      coverage.coverageFor(
        filePath: p.join(multiDir, 'packages', 'b', 'lib', 'unloaded_b.dart'),
        startLine: 1,
        endLine: 1,
      ),
    ).isNotNull().has('loaded', (c) => c.loaded).isFalse;

    check(() => LcovCoverage.fromFiles(const [])).throws<FormatException>();
  });
}

void _regularCliTests() {
  test('annotates text, json, and github regular reports with merged ranges, '
      '0% (unloaded) under lib/, and em-dash outside lib/', () async {
    await d.dir('proj', [
      d.file('pubspec.yaml', 'name: proj\n'),
      d.dir('lib', [
        d.file('covered.dart', '''
int classify(int x) {
  if (x > 0) {
    return 1;
  } else if (x < 0) {
    return -1;
  }
  return 0;
}
'''),
        d.file('unloaded.dart', '''
int untested(int x) {
  if (x > 0) {
    return x;
  }
  return 0;
}
'''),
      ]),
      d.dir('test', [
        d.file('covered_test.dart', '''
int testHelper(int x) {
  if (x > 0) return 1;
  return 0;
}
'''),
      ]),
      d.dir('coverage', [
        d.file('lcov.info', '''
SF:lib/covered.dart
DA:1,1
DA:2,1
DA:3,1
DA:4,0
DA:5,0
DA:7,0
end_of_record
'''),
      ]),
    ]).create();

    final projDir = p.join(d.sandbox, 'proj');
    final lcovPath = p.join(projDir, 'coverage', 'lcov.info');
    final libDir = p.join(projDir, 'lib');
    final testDir = p.join(projDir, 'test');

    // 1. Text format (merged range L4-7 across non-executable line 6!)
    final textOut = StringBuffer();
    final textErr = StringBuffer();
    final textCode = await runCli(
      [
        '--coverage=$lcovPath',
        '--verbose',
        '--max-function-lines=100',
        libDir,
        testDir,
      ],
      out: textOut,
      err: textErr,
      environment: const {},
    );
    check(textCode).equals(0);
    check(textErr.toString()).isEmpty;
    check(textOut.toString())
      ..contains('Lines')
      ..contains('Coverage')
      ..contains('Breakdown')
      ..contains('50% (3/6)')
      ..contains('[uncovered: L4-7]')
      ..contains('0% (unloaded)')
      ..contains('—');

    // 2. JSON format: in-scope have coverage, out-of-scope test omits it
    final jsonOut = StringBuffer();
    final jsonCode = await runCli(
      ['--format=json', '--coverage=$lcovPath', libDir, testDir],
      out: jsonOut,
      err: StringBuffer(),
      environment: const {},
    );
    check(jsonCode).equals(0);
    final decoded = jsonDecode(jsonOut.toString()) as List<dynamic>;
    final byName = {
      for (final item in decoded.cast<Map<String, dynamic>>())
        item['name'] as String: item,
    };
    check(
      byName['classify']!['coverage'],
    ).isA<Map<String, dynamic>>().deepEquals({
      'loaded': true,
      'covered_lines': 3,
      'executable_lines': 6,
      'percent': 50.0,
      'uncovered_lines': [4, 5, 7],
    });
    check(
      byName['untested']!['coverage'],
    ).isA<Map<String, dynamic>>().deepEquals({
      'loaded': false,
      'covered_lines': 0,
      'executable_lines': 0,
      'percent': 0.0,
      'uncovered_lines': <int>[],
    });
    check(byName['testHelper']!.containsKey('coverage')).isFalse;

    // 3. JSON format without --coverage omits the coverage key
    final baselineOut = StringBuffer();
    check(
      await runCli(
        ['--format=json', libDir],
        out: baselineOut,
        err: StringBuffer(),
        environment: const {},
      ),
    ).equals(0);
    for (final item
        in (jsonDecode(baselineOut.toString()) as List)
            .cast<Map<String, dynamic>>()) {
      check(item.containsKey('coverage')).isFalse;
    }

    // 4. GitHub format (summary + comment-output)
    final summaryPath = p.join(d.sandbox, 'summary.md');
    final commentPath = p.join(d.sandbox, 'comment.md');
    final ghCode = await runCli(
      [
        '--format=github',
        '--coverage=$lcovPath',
        '--comment-output=$commentPath',
        '--comment-on-clean',
        libDir,
        testDir,
      ],
      out: StringBuffer(),
      err: StringBuffer(),
      environment: {'GITHUB_STEP_SUMMARY': summaryPath},
    );
    check(ghCode).equals(0);
    for (final path in [summaryPath, commentPath]) {
      check(File(path).readAsStringSync())
        ..contains('| Status | Declaration | Location | Score | Coverage |')
        ..contains('| 50% (3/6) |')
        ..contains('| 0% (unloaded) |')
        ..contains('| — |');
    }
  });
}

void _diagnosticAndScopeCliTests() {
  test('preserves Coverage column with em-dash when 100% of targets are '
      'out of scope and supports repeatable --coverage', () async {
    await d.dir('scope_proj', [
      d.dir('packages', [
        d.dir('a', [
          d.file('pubspec.yaml', 'name: a\n'),
          d.dir('lib', [d.file('a.dart', 'int fa(int x) => x > 0 ? 1 : 0;\n')]),
          d.dir('test', [
            d.file('a_test.dart', 'int ta(int x) => x > 0 ? 1 : 0;\n'),
          ]),
          d.dir('coverage', [
            d.file('lcov.info', 'SF:lib/a.dart\nDA:1,1\nend_of_record\n'),
          ]),
        ]),
        d.dir('b', [
          d.file('pubspec.yaml', 'name: b\n'),
          d.dir('lib', [d.file('b.dart', 'int fb(int x) => x > 0 ? 1 : 0;\n')]),
          d.dir('coverage', [
            d.file('lcov.info', 'SF:lib/b.dart\nDA:1,0\nend_of_record\n'),
          ]),
        ]),
      ]),
    ]).create();

    final root = p.join(d.sandbox, 'scope_proj');
    final lcovA = p.join(root, 'packages', 'a', 'coverage', 'lcov.info');
    final lcovB = p.join(root, 'packages', 'b', 'coverage', 'lcov.info');
    final testA = p.join(root, 'packages', 'a', 'test');

    // 100% out-of-scope target still shows Coverage column with em-dash
    final textOut = StringBuffer();
    check(
      await runCli(
        ['--coverage=$lcovA', testA],
        out: textOut,
        err: StringBuffer(),
        environment: const {},
      ),
    ).equals(0);
    check(textOut.toString())
      ..contains('Coverage')
      ..contains('—')
      ..not(.it()..contains('0% (unloaded)'));

    final summaryPath = p.join(d.sandbox, 'oos_summary.md');
    check(
      await runCli(
        ['--format=github', '--coverage=$lcovA', testA],
        out: StringBuffer(),
        err: StringBuffer(),
        environment: {'GITHUB_STEP_SUMMARY': summaryPath},
      ),
    ).equals(0);
    check(File(summaryPath).readAsStringSync())
      ..contains('| Status | Declaration | Location | Score | Coverage |')
      ..contains('| — |');

    // Repeatable --coverage annotates both packages and skips ranges at 0%
    final multiOut = StringBuffer();
    check(
      await runCli(
        [
          '--coverage=$lcovA',
          '--coverage=$lcovB',
          p.join(root, 'packages', 'a', 'lib'),
          p.join(root, 'packages', 'b', 'lib'),
        ],
        out: multiOut,
        err: StringBuffer(),
        environment: const {},
      ),
    ).equals(0);
    check(multiOut.toString())
      ..contains('100% (1/1)')
      ..contains('0% (0/1)')
      ..not(.it()..contains('[uncovered:'));
  });

  test('remains strictly diagnostic: 0% never fails or dirties isClean, and '
      '100% never suppresses --fail-threshold', () async {
    await d.dir('diag_proj', [
      d.file('pubspec.yaml', 'name: diag_proj\n'),
      d.dir('lib', [
        d.file('code.dart', '''
int simple(int x) => x > 0 ? 1 : 0;
int complex(int x) {
  if (x > 0) {
    if (x > 10) {
      return 2;
    }
  }
  return 0;
}
'''),
      ]),
      d.dir('coverage', [
        d.file('lcov.info', '''
SF:lib/code.dart
DA:1,0
DA:2,1
DA:3,1
DA:4,1
DA:5,1
DA:8,1
end_of_record
'''),
      ]),
    ]).create();

    final proj = p.join(d.sandbox, 'diag_proj');
    final lcov = p.join(proj, 'coverage', 'lcov.info');
    final file = p.join(proj, 'lib', 'code.dart');

    // 0% coverage on simple (score 1 <= 15) stays exit 0
    check(
      await runCli(
        ['--fail-threshold=15', '--coverage=$lcov', file],
        out: StringBuffer(),
        err: StringBuffer(),
        environment: const {},
      ),
    ).equals(0);

    // 100% coverage on complex (score 3 > 2) still exits 1
    check(
      await runCli(
        ['--fail-threshold=2', '--coverage=$lcov', file],
        out: StringBuffer(),
        err: StringBuffer(),
        environment: const {},
      ),
    ).equals(1);

    // 0% coverage on an improved delta does not break DeltaSummary.isClean()
    // or cause GitHubReporter to write a PR comment on a clean diff
    final cov = LcovCoverage.fromFile(lcov, baseDirectory: proj);
    const cleanSummary = DeltaSummary(
      baseRef: 'main',
      targetRef: 'HEAD',
      filesAnalyzed: 1,
      deltas: [
        ComplexityDelta(
          filePath: 'lib/code.dart',
          name: 'simple',
          startLine: 1,
          endLine: 1,
          oldScore: 3,
          newScore: 1,
          status: DeltaStatus.improved,
        ),
      ],
    );
    final annotated = cleanSummary.withCoverage(cov, baseDirectory: proj);
    check(annotated.deltas.single.coverage!.coveredLines).equals(0);
    check(annotated.isClean(failThreshold: 15)).isTrue;

    final commentFile = File(p.join(d.sandbox, 'clean_comment.md'));
    GitHubReporter(
      stdoutSink: StringBuffer(),
      commentFile: commentFile,
    ).printReport(
      deltaSummary: annotated,
      failThreshold: 15,
      showCoverage: true,
    );
    check(commentFile.existsSync()).isFalse;
  });
}

Future<void> _runGit(String repoDir, List<String> args) async {
  final res = await Process.run('git', args, workingDirectory: repoDir);
  if (res.exitCode != 0) {
    fail('git ${args.join(' ')} failed: ${res.stderr}');
  }
}

Future<void> _initGitRepo(String repoDir) async {
  await _runGit(repoDir, ['init', '-b', 'main']);
  await _runGit(repoDir, ['config', 'user.email', 'test@example.com']);
  await _runGit(repoDir, ['config', 'user.name', 'Test']);
  await _runGit(repoDir, ['config', 'commit.gpgsign', 'false']);
  await _runGit(repoDir, ['add', '.']);
  await _runGit(repoDir, ['commit', '-m', 'init']);
}

Future<({String repoDir, String lcovPath})> _createGitDiffFixture() async {
  await d.dir('git_proj', [
    d.file('pubspec.yaml', 'name: git_proj\n'),
    d.dir('lib', [
      d.file('work.dart', '''
int keep(int x) {
  if (x > 0) return 1;
  return 0;
}

int toRemove(int x) {
  if (x > 0) return 1;
  return 0;
}
'''),
    ]),
    d.dir('test', [
      d.file('work_test.dart', '''
int helper(int x) {
  if (x > 0) return 1;
  return 0;
}
'''),
    ]),
  ]).create();

  final repoDir = p.join(d.sandbox, 'git_proj');
  await _initGitRepo(repoDir);

  await File(p.join(repoDir, 'lib', 'work.dart')).writeAsString('''
int keep(int x) {
  if (x > 0) {
    if (x > 10) return 2;
    return 1;
  }
  return 0;
}
''');
  await File(p.join(repoDir, 'lib', 'fresh.dart')).writeAsString('''
int brandNew(int x) {
  if (x > 0) return 1;
  return 0;
}
''');
  await File(p.join(repoDir, 'test', 'work_test.dart')).writeAsString('''
int helper(int x) {
  if (x > 0) {
    if (x > 5) return 2;
    return 1;
  }
  return 0;
}
''');
  await _runGit(repoDir, ['add', 'lib/fresh.dart']);

  final lcovPath = p.join(repoDir, 'coverage', 'lcov.info');
  await File(lcovPath).parent.create(recursive: true);
  await File(lcovPath).writeAsString('''
SF:lib/work.dart
DA:2,1
DA:3,0
DA:4,1
DA:6,0
end_of_record
''');
  return (repoDir: repoDir, lcovPath: lcovPath);
}

Future<String> _createSubpackageGitFixture() async {
  await d.dir('mono_git', [
    d.file('pubspec.yaml', 'name: mono_git\n'),
    d.dir('packages', [
      d.dir('sub', [
        d.file('pubspec.yaml', 'name: sub\n'),
        d.dir('lib', [
          d.file('work.dart', '''
int scoreMe(int x) {
  if (x > 0) return 1;
  return 0;
}
'''),
        ]),
      ]),
    ]),
  ]).create();

  final repoDir = p.join(d.sandbox, 'mono_git');
  final subDir = p.join(repoDir, 'packages', 'sub');
  await _initGitRepo(repoDir);

  await File(p.join(subDir, 'lib', 'work.dart')).writeAsString('''
int scoreMe(int x) {
  if (x > 0) {
    if (x > 10) return 2;
    return 1;
  }
  return 0;
}
''');
  return subDir;
}

Future<ProcessResult> _runCliSubprocess(
  String workingDirectory,
  List<String> args, {
  Map<String, String> extraEnv = const {},
}) async {
  final binPath = await resolvePackageExecutable(
    'package:cognitive_complexity/cognitive_complexity.dart',
    'cognitive_complexity',
  );
  return Process.run(
    Platform.resolvedExecutable,
    [binPath, ...args],
    workingDirectory: workingDirectory,
    environment: {'GITHUB_WORKSPACE': workingDirectory, ...extraEnv},
  );
}

void _gitDiffCliTests() {
  test('annotates --git-diff text report with coverage', () async {
    final (:repoDir, :lcovPath) = await _createGitDiffFixture();
    final res = await _runCliSubprocess(repoDir, [
      '--git-diff=HEAD',
      '--coverage=$lcovPath',
      'lib',
      'test',
    ]);
    check(res.exitCode).equals(0);
    check(res.stdout as String)
      ..contains('Coverage')
      ..contains('50% (2/4)')
      ..contains('[uncovered: L3, L6]')
      ..contains('0% (unloaded)')
      ..contains('—');
  });

  test('annotates --git-diff json report with coverage', () async {
    final (:repoDir, :lcovPath) = await _createGitDiffFixture();
    final res = await _runCliSubprocess(repoDir, [
      '--git-diff=HEAD',
      '--format=json',
      '--coverage=$lcovPath',
      'lib',
      'test',
    ]);
    check(res.exitCode).equals(0);
    final decoded = jsonDecode(res.stdout as String) as Map<String, dynamic>;
    final deltas = {
      for (final item
          in (decoded['deltas'] as List).cast<Map<String, dynamic>>())
        item['name'] as String: item,
    };
    check(deltas['keep']!['coverage']).isA<Map<String, dynamic>>().deepEquals({
      'loaded': true,
      'covered_lines': 2,
      'executable_lines': 4,
      'percent': 50.0,
      'uncovered_lines': [3, 6],
    });
    check(
      deltas['brandNew']!['coverage'],
    ).isA<Map<String, dynamic>>().deepEquals({
      'loaded': false,
      'covered_lines': 0,
      'executable_lines': 0,
      'percent': 0.0,
      'uncovered_lines': <int>[],
    });
    check(deltas['toRemove']!.containsKey('coverage')).isFalse;
    check(deltas['helper']!.containsKey('coverage')).isFalse;
  });

  test('annotates --git-diff github report with coverage', () async {
    final (:repoDir, :lcovPath) = await _createGitDiffFixture();
    final summaryPath = p.join(d.sandbox, 'diff_summary.md');
    final res = await _runCliSubprocess(
      repoDir,
      [
        '--git-diff=HEAD',
        '--format=github',
        '--coverage=$lcovPath',
        'lib',
        'test',
      ],
      extraEnv: {'GITHUB_STEP_SUMMARY': summaryPath},
    );
    check(res.exitCode).equals(0);
    check(File(summaryPath).readAsStringSync())
      ..contains(
        '| Status | Declaration | Location | Delta | Score | Coverage |',
      )
      ..contains('| 50% (2/4) |')
      ..contains('| 0% (unloaded) |')
      ..contains('| — |');
  });

  test('resolves --git-diff --coverage from a monorepo subpackage for local '
      'coverage/lcov.info', () async {
    final subDir = await _createSubpackageGitFixture();
    final localLcov = p.join(subDir, 'coverage', 'lcov.info');
    await File(localLcov).parent.create(recursive: true);
    await File(localLcov).writeAsString('''
SF:lib/work.dart
DA:2,1
DA:3,0
DA:4,1
DA:6,0
end_of_record
''');

    final res = await _runCliSubprocess(subDir, [
      '--git-diff=HEAD',
      '--coverage=coverage/lcov.info',
      'lib',
    ]);
    check(res.exitCode).equals(0);
    check(res.stdout as String)
      ..contains('50% (2/4)')
      ..contains('[uncovered: L3, L6]')
      ..not(.it()..contains('0% (unloaded)'));
  });

  test('resolves --git-diff --coverage from a monorepo subpackage for external '
      'repo-root-relative LCOV files', () async {
    final subDir = await _createSubpackageGitFixture();
    final externalLcov = p.join(d.sandbox, 'external_merged.lcov');
    await File(externalLcov).writeAsString('''
SF:packages/sub/lib/work.dart
DA:2,1
DA:3,0
DA:4,1
DA:6,0
end_of_record
''');

    final res = await _runCliSubprocess(subDir, [
      '--git-diff=HEAD',
      '--coverage=$externalLcov',
      'lib',
    ]);
    check(res.exitCode).equals(0);
    check(res.stdout as String)
      ..contains('50% (2/4)')
      ..contains('[uncovered: L3, L6]')
      ..not(.it()..contains('0% (unloaded)'));
  });
}

void _validationCliTests() {
  test('validates empty, directory, missing, and non-LCOV --coverage flags '
      'without premature stdin warnings', () async {
    await d.dir('bad_cov').create();
    await d.file('empty.info', '').create();
    await d
        .file('bad.vm.json', '{"type":"CodeCoverage","coverage":[]}')
        .create();

    Future<({int code, String err})> runInvalid(List<String> args) async {
      final errBuf = StringBuffer();
      final code = await runCli(
        args,
        out: StringBuffer(),
        err: errBuf,
        input: Stream.value(utf8.encode('void f() {}')),
        environment: const {},
      );
      return (code: code, err: errBuf.toString());
    }

    final emptyRes = await runInvalid(['--coverage=', '-']);
    check(emptyRes.code).equals(64);
    check(emptyRes.err)
      ..contains('Coverage file path cannot be empty')
      ..not(.it()..contains('Warning: --coverage is ignored'));

    final dirRes = await runInvalid([
      '--coverage=${p.join(d.sandbox, 'bad_cov')}',
      '-',
    ]);
    check(dirRes.code).equals(64);
    check(dirRes.err)
      ..contains('--coverage-path=coverage/lcov.info')
      ..not(.it()..contains('Warning: --coverage is ignored'));

    final missingRes = await runInvalid([
      '--coverage=${p.join(d.sandbox, 'missing.info')}',
      '-',
    ]);
    check(missingRes.code).equals(64);
    check(missingRes.err)
      ..contains('Coverage file does not exist')
      ..not(.it()..contains('Warning: --coverage is ignored'));

    final vmJsonRes = await runInvalid([
      '--coverage=${p.join(d.sandbox, 'bad.vm.json')}',
      '-',
    ]);
    check(vmJsonRes.code).equals(64);
    check(vmJsonRes.err)
      ..contains('No LCOV coverage records')
      ..not(.it()..contains('Warning: --coverage is ignored'));

    final badDiffRes = await runInvalid([
      '--git-diff=',
      '--coverage=${p.join(d.sandbox, 'empty.info')}',
      '-',
    ]);
    check(badDiffRes.code).equals(64);
    check(badDiffRes.err)
      ..contains('Git diff base reference cannot be empty')
      ..not(.it()..contains('Warning: --coverage is ignored'));

    // Valid LCOV + stdin emits warning and omits coverage on <stdin>
    final stdinOut = StringBuffer();
    final stdinErr = StringBuffer();
    check(
      await runCli(
        ['--format=json', '--coverage=${p.join(d.sandbox, 'empty.info')}', '-'],
        out: stdinOut,
        err: stdinErr,
        input: Stream.value(utf8.encode('void f() {}')),
        environment: const {},
      ),
    ).equals(0);
    check(
      stdinErr.toString(),
    ).contains('Warning: --coverage is ignored for stdin ("-") targets.');
    final list = jsonDecode(stdinOut.toString()) as List<dynamic>;
    check(
      (list.single as Map<String, dynamic>).containsKey('coverage'),
    ).isFalse;
  });
}
