import 'dart:math';

/// Line-coverage metrics for a single Dart declaration span.
final class DeclarationCoverage {
  /// Whether the declaration's source file appeared in the LCOV report.
  ///
  /// Both `dart test --coverage-path` and `flutter test --coverage` omit files
  /// never imported by any test, so `loaded == false` means 0% executed
  /// coverage for an in-scope `lib/` file rather than missing data.
  final bool loaded;

  /// Number of executable lines in the declaration with hit count `> 0`.
  final int coveredLines;

  /// Total executable lines in the declaration recorded in the LCOV report.
  final int executableLines;

  /// Sorted 1-based executable line numbers in the declaration with 0 hits.
  final List<int> uncoveredLines;

  final List<(int, int)>? _uncoveredRanges;

  const DeclarationCoverage({
    required this.loaded,
    required this.coveredLines,
    required this.executableLines,
    required this.uncoveredLines,
  }) : _uncoveredRanges = null;

  const DeclarationCoverage._(
    this._uncoveredRanges, {
    required this.loaded,
    required this.coveredLines,
    required this.executableLines,
    required this.uncoveredLines,
  });

  /// Line coverage percentage (`0.0`–`100.0`, rounded to 1 decimal place).
  ///
  /// Returns `0.0` when [loaded] is `false`, and `null` when the file was
  /// loaded but the declaration has no executable lines in the LCOV report.
  double? get percent {
    if (!loaded) return 0.0;
    if (executableLines == 0) return null;
    return (coveredLines * 1000 / executableLines).round() / 10;
  }

  /// Formats a compact coverage label such as `75% (9/12)`, `0% (unloaded)`,
  /// or `n/a`.
  ///
  /// Partial coverage is clamped to `1%`–`99%` so non-zero coverage never
  /// displays as `0%` and incomplete coverage never displays as `100%`.
  String formatShort() {
    if (!loaded) return '0% (unloaded)';
    if (executableLines == 0) return 'n/a';
    var rounded = (coveredLines * 100 / executableLines).round();
    if (coveredLines > 0 && rounded == 0) {
      rounded = 1;
    } else if (coveredLines < executableLines && rounded == 100) {
      rounded = 99;
    }
    return '$rounded% ($coveredLines/$executableLines)';
  }

  /// Compacts [uncoveredLines] into line ranges such as `L48-50, L52, L61-62`.
  ///
  /// Returns an empty string when [coveredLines] is `0` (0% coverage, where
  /// the full declaration span is already uncovered) or [uncoveredLines] is
  /// empty (100% coverage / no executable lines).
  ///
  /// When produced by `LcovCoverage`, neighbouring uncovered lines with no
  /// covered executable line between them are merged into a single range;
  /// directly constructed instances merge contiguous line numbers.
  ///
  /// When [maxRanges] is `> 0` and more than [maxRanges] disjoint ranges exist,
  /// emits the first [maxRanges] ranges followed by `, +N more`. Pass
  /// `maxRanges <= 0` to emit all ranges without capping.
  String formatUncoveredRanges({int maxRanges = 5}) {
    if (coveredLines == 0 || uncoveredLines.isEmpty) return '';
    final spans = <(int, int)>[...?_uncoveredRanges];
    if (spans.isEmpty) {
      var start = uncoveredLines.first;
      var prev = start;
      for (final line in uncoveredLines.skip(1)) {
        if (line != prev + 1) {
          spans.add((start, prev));
          start = line;
        }
        prev = line;
      }
      spans.add((start, prev));
    }

    final limit = maxRanges > 0 ? min(maxRanges, spans.length) : spans.length;
    final parts = [
      for (var i = 0; i < limit; i++)
        spans[i].$1 == spans[i].$2
            ? 'L${spans[i].$1}'
            : 'L${spans[i].$1}-${spans[i].$2}',
    ];
    if (limit < spans.length) {
      parts.add('+${spans.length - limit} more');
    }
    return parts.join(', ');
  }

  Map<String, dynamic> toJson() => {
    'loaded': loaded,
    'covered_lines': coveredLines,
    'executable_lines': executableLines,
    'percent': percent,
    'uncovered_lines': uncoveredLines,
  };

  @override
  String toString() => 'DeclarationCoverage(${formatShort()})';
}

/// Package-internal constructor that attaches precomputed merged uncovered
/// ranges from an LCOV hitmap without widening the public API.
DeclarationCoverage createDeclarationCoverage({
  required bool loaded,
  required int coveredLines,
  required int executableLines,
  required List<int> uncoveredLines,
  List<(int, int)>? uncoveredRanges,
}) => DeclarationCoverage._(
  uncoveredRanges,
  loaded: loaded,
  coveredLines: coveredLines,
  executableLines: executableLines,
  uncoveredLines: uncoveredLines,
);
