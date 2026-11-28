import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'complexity_analyzer.dart';
import 'declaration_coverage.dart';

typedef _PathContext = ({
  String baseDir,
  String? packageDir,
  Map<String, String> canonicalCache,
  Map<String, String?> pubspecCache,
});

/// Parsed LCOV line-coverage hitmap indexed by canonicalized file path.
final class LcovCoverage {
  static final _daPattern = RegExp(r'^DA:(\d+),(\d+)(?:,.*)?$');
  static final _blankOrTestNamePattern = RegExp(r'^\s*(?:TN:.*)?$');

  final Map<String, Map<int, int>> _fileHits;
  final Set<String> _coveredLibRoots;
  final String _baseDirectory;
  final Map<String, String> _canonicalCache;

  LcovCoverage._(
    this._fileHits,
    this._coveredLibRoots,
    this._baseDirectory,
    this._canonicalCache,
  );

  /// Parses an LCOV report from [content].
  ///
  /// Relative `SF:` paths are resolved against [packageDirectory] first (when
  /// provided and present on disk — e.g. the package root inferred from
  /// `packages/foo/coverage/lcov.info`), and otherwise against [baseDirectory]
  /// (defaulting to [Directory.current]). Duplicate `SF:` records for the same
  /// file are merged by summing line hit counts.
  ///
  /// Throws [FormatException] when [content] contains non-empty lines other
  /// than `TN:` test-name headers and has zero `SF:` records (for example, if a
  /// `.vm.json` coverage file was passed).
  factory LcovCoverage.parse(
    String content, {
    String? baseDirectory,
    String? packageDirectory,
  }) {
    final baseDir = _canonicalizeDir(baseDirectory ?? Directory.current.path);
    final packageDir = packageDirectory == null
        ? null
        : _canonicalizeDir(packageDirectory);
    final canonicalCache = <String, String>{};
    final pubspecCache = <String, String?>{};
    final pathCtx = (
      baseDir: baseDir,
      packageDir: packageDir,
      canonicalCache: canonicalCache,
      pubspecCache: pubspecCache,
    );
    final fileHits = <String, Map<int, int>>{};
    Map<int, int>? currentFile;

    for (final rawLine in const LineSplitter().convert(content)) {
      final line = rawLine.trim();
      if (line == 'end_of_record') {
        currentFile = null;
      } else if (line.startsWith('SF:')) {
        final sourcePath = line.substring(3).trim();
        currentFile = sourcePath.isEmpty
            ? null
            : fileHits.putIfAbsent(
                _resolveSourcePath(sourcePath, pathCtx),
                () => <int, int>{},
              );
      } else if (currentFile != null && line.startsWith('DA:')) {
        _recordDaLine(currentFile, line);
      }
    }

    if (fileHits.isEmpty &&
        !const LineSplitter()
            .convert(content)
            .every(_blankOrTestNamePattern.hasMatch)) {
      throw const FormatException(
        'No LCOV coverage records ("SF:" lines) found. Ensure the file is in '
        'LCOV format (generate with '
        '"dart test --coverage-path=coverage/lcov.info" or '
        '"flutter test --coverage").',
      );
    }

    final coveredLibRoots = <String>{
      for (final file in fileHits.keys) ?_extractLibRoot(file, pathCtx),
    };

    return LcovCoverage._(fileHits, coveredLibRoots, baseDir, canonicalCache);
  }

  /// Loads and parses an LCOV file at [filePath].
  ///
  /// Relative `SF:` paths are checked against the package directory inferred
  /// from [filePath] (resolving symlinks and walking ancestors for the nearest
  /// `pubspec.yaml`, falling back to the parent of a `coverage/` directory or
  /// [filePath]'s directory) before falling back to [baseDirectory] /
  /// [Directory.current].
  ///
  /// Throws [FormatException] if [filePath] is empty, is a directory, or is
  /// non-empty without LCOV `SF:` records; throws [FileSystemException] if the
  /// file does not exist.
  factory LcovCoverage.fromFile(String filePath, {String? baseDirectory}) {
    if (filePath.trim().isEmpty) {
      throw const FormatException('Coverage file path cannot be empty.');
    }
    final type = FileSystemEntity.typeSync(filePath);
    if (type == FileSystemEntityType.directory) {
      throw FormatException(
        'Expected an LCOV file path for --coverage, got directory '
        '"$filePath". Generate LCOV with '
        '"dart test --coverage-path=coverage/lcov.info" or '
        '"flutter test --coverage".',
      );
    }
    if (type == FileSystemEntityType.notFound) {
      throw FileSystemException('Coverage file does not exist', filePath);
    }

    final resolvedPath = p.canonicalize(
      File(filePath).resolveSymbolicLinksSync(),
    );
    final lcovDir = p.dirname(resolvedPath);
    final packageDir =
        _findNearestPubspecDir(lcovDir, <String, String?>{}) ??
        (p.basename(lcovDir) == 'coverage' ? p.dirname(lcovDir) : lcovDir);
    return LcovCoverage.parse(
      File(resolvedPath).readAsStringSync(),
      baseDirectory: baseDirectory,
      packageDirectory: packageDir,
    );
  }

  /// Loads, parses, and merges one or more LCOV files at [filePaths].
  ///
  /// Each file is parsed independently against its own inferred package
  /// directory before merging so relative `SF:` paths from different workspace
  /// packages do not collide. Overlapping file hit counts are summed and
  /// covered `lib/` roots are unioned.
  ///
  /// Throws [FormatException] if [filePaths] is empty or any file is invalid.
  factory LcovCoverage.fromFiles(
    Iterable<String> filePaths, {
    String? baseDirectory,
  }) {
    final paths = filePaths.toList();
    if (paths.isEmpty) {
      throw const FormatException(
        'At least one coverage file path is required.',
      );
    }
    if (paths.length == 1) {
      return LcovCoverage.fromFile(paths.single, baseDirectory: baseDirectory);
    }

    final mergedHits = <String, Map<int, int>>{};
    final mergedRoots = <String>{};
    final mergedCache = <String, String>{};
    final baseDir = _canonicalizeDir(baseDirectory ?? Directory.current.path);

    for (final path in paths) {
      final report = LcovCoverage.fromFile(path, baseDirectory: baseDir);
      mergedRoots.addAll(report._coveredLibRoots);
      mergedCache.addAll(report._canonicalCache);
      for (final fileEntry in report._fileHits.entries) {
        final target = mergedHits.putIfAbsent(
          fileEntry.key,
          () => <int, int>{},
        );
        for (final lineEntry in fileEntry.value.entries) {
          target[lineEntry.key] =
              (target[lineEntry.key] ?? 0) + lineEntry.value;
        }
      }
    }

    return LcovCoverage._(mergedHits, mergedRoots, baseDir, mergedCache);
  }

  /// Returns a list of [declarations] annotated with line coverage from this
  /// report, leaving `<stdin>` declarations unannotated.
  List<FunctionComplexity> annotateDeclarations(
    List<FunctionComplexity> declarations, {
    String? baseDirectory,
  }) => [
    for (final decl in declarations)
      decl.filePath == '<stdin>'
          ? decl
          : decl.withCoverage(
              coverageFor(
                filePath: decl.filePath,
                startLine: decl.startLine,
                endLine: decl.endLine,
                baseDirectory: baseDirectory,
              ),
            ),
  ];

  /// Computes [DeclarationCoverage] for the 1-based inclusive line span
  /// `[startLine, endLine]` in [filePath].
  ///
  /// When [filePath] is relative, resolves it against [baseDirectory] (or the
  /// base directory captured when this [LcovCoverage] was constructed).
  ///
  /// When [filePath] is absent from the LCOV report, returns a
  /// [DeclarationCoverage] with `loaded: false` (`percent == 0.0`) only if
  /// [filePath] falls under a `lib/` root present in this report; otherwise
  /// returns `null` (out of scope — e.g. `test/**`, `bin/**`, or sibling
  /// workspace packages not included in the report).
  DeclarationCoverage? coverageFor({
    required String filePath,
    required int startLine,
    required int endLine,
    String? baseDirectory,
  }) {
    final normalized = _normalizeSlashes(filePath);
    final baseDir = baseDirectory ?? _baseDirectory;
    final canonical = _canonicalizePath(
      p.isAbsolute(normalized) ? normalized : p.join(baseDir, normalized),
      _canonicalCache,
    );
    final hits = _fileHits[canonical];
    if (hits == null) {
      if (!_coveredLibRoots.any((root) => p.isWithin(root, canonical))) {
        return null;
      }
      return const DeclarationCoverage(
        loaded: false,
        coveredLines: 0,
        executableLines: 0,
        uncoveredLines: [],
      );
    }

    final spanEntries =
        hits.entries
            .where((e) => e.key >= startLine && e.key <= endLine)
            .toList()
          ..sort((a, b) => a.key.compareTo(b.key));

    var covered = 0;
    final uncovered = <int>[];
    final ranges = <(int, int)>[];
    int? rangeStart;
    int? rangeEnd;

    for (final entry in spanEntries) {
      if (entry.value > 0) {
        covered++;
        if (rangeStart != null) {
          ranges.add((rangeStart, rangeEnd!));
          rangeStart = rangeEnd = null;
        }
        continue;
      }
      uncovered.add(entry.key);
      rangeStart ??= entry.key;
      rangeEnd = entry.key;
    }
    if (rangeStart != null) {
      ranges.add((rangeStart, rangeEnd!));
    }

    return createDeclarationCoverage(
      loaded: true,
      coveredLines: covered,
      executableLines: spanEntries.length,
      uncoveredLines: List.unmodifiable(uncovered),
      uncoveredRanges: List.unmodifiable(ranges),
    );
  }

  static void _recordDaLine(Map<int, int> currentFile, String line) {
    final match = _daPattern.firstMatch(line);
    if (match == null) return;
    final lineNum = int.tryParse(match[1]!);
    final hits = int.tryParse(match[2]!);
    if (lineNum == null || lineNum <= 0 || hits == null || hits < 0) return;
    currentFile[lineNum] = (currentFile[lineNum] ?? 0) + hits;
  }

  static String _normalizeSlashes(String rawPath) =>
      Platform.isWindows ? rawPath : rawPath.replaceAll(r'\', '/');

  static String _resolveSourcePath(String rawPath, _PathContext ctx) {
    final normalized = _normalizeSlashes(rawPath);
    if (p.isAbsolute(normalized)) {
      return _canonicalizePath(normalized, ctx.canonicalCache);
    }
    if (ctx.packageDir != null) {
      final fromLcov = p.normalize(p.join(ctx.packageDir!, normalized));
      if (File(fromLcov).existsSync()) {
        return _canonicalizePath(fromLcov, ctx.canonicalCache);
      }
    }
    return _canonicalizePath(
      p.join(ctx.baseDir, normalized),
      ctx.canonicalCache,
    );
  }

  static String? _extractLibRoot(String canonicalPath, _PathContext ctx) {
    final fileDir = p.dirname(canonicalPath);
    final pkgRoot = _findNearestPubspecDir(fileDir, ctx.pubspecCache);
    if (pkgRoot != null) {
      final pkgLib = p.canonicalize(p.join(pkgRoot, 'lib'));
      return p.isWithin(pkgLib, canonicalPath) ? pkgLib : null;
    }

    for (final root in [?ctx.packageDir, ctx.baseDir]) {
      final candidateLib = p.canonicalize(p.join(root, 'lib'));
      if (p.isWithin(candidateLib, canonicalPath)) {
        return candidateLib;
      }
    }

    final dirParts = p.split(fileDir);
    for (var i = dirParts.length - 1; i > 0; i--) {
      if (dirParts[i] == 'lib') {
        return p.canonicalize(p.joinAll(dirParts.sublist(0, i + 1)));
      }
    }
    return null;
  }

  static String? _findNearestPubspecDir(
    String startDir,
    Map<String, String?> cache,
  ) {
    var current = p.canonicalize(startDir);
    final visited = <String>[];
    String? found;

    while (true) {
      if (cache.containsKey(current)) {
        found = cache[current];
        break;
      }
      visited.add(current);
      if (File(p.join(current, 'pubspec.yaml')).existsSync()) {
        found = current;
        break;
      }
      final parent = p.dirname(current);
      if (parent == current) break;
      current = parent;
    }

    for (final dir in visited) {
      cache[dir] = found;
    }
    return found;
  }

  static String _canonicalizeDir(String path) {
    final normalized = p.canonicalize(path);
    final dir = Directory(normalized);
    return dir.existsSync()
        ? p.canonicalize(dir.resolveSymbolicLinksSync())
        : normalized;
  }

  static String _canonicalizePath(
    String path,
    Map<String, String> canonicalCache,
  ) {
    final normalized = p.canonicalize(path);
    return canonicalCache.putIfAbsent(normalized, () {
      final file = File(normalized);
      return file.existsSync()
          ? p.canonicalize(file.resolveSymbolicLinksSync())
          : normalized;
    });
  }
}
