import 'package:analytica/analyzer.dart';
import 'package:analyzer/dart/element/element.dart';

import 'adapters/adapters.dart';

export 'package:analytica/analytica.dart' show PackageResolutionException;
export 'package:analytica/analyzer.dart' show PathFilter;

/// The classification category of a detected undead declaration.
enum UndeadClassification {
  /// An unexported declaration with zero incoming references from production or
  /// tests. Safe for immediate automated or manual deletion.
  pureUndead('pureUndead', 'Pure Undead'),

  /// A declaration referenced exclusively by isolated unit/integration tests
  /// with no other live dependencies. Safe to delete along with its orphan
  /// test blocks.
  testedUndead('testedUndead', 'Tested Undead'),

  /// A declaration referenced only in tests, but co-invoked within test blocks
  /// that also exercise live production code. Requires manual refactoring.
  coInvokedHazard('coInvokedHazard', 'Co-Invoked Test Hazard'),

  /// A declaration referenced only within its declaring library (and its parts)
  /// with zero cross-library references and zero test references. Candidate to
  /// be made library-private.
  privateCandidate('privateCandidate', 'Private Candidate');

  final String jsonValue;
  final String displayName;

  const UndeadClassification(this.jsonValue, this.displayName);

  static UndeadClassification fromJson(String value) => switch (value) {
    'pureUndead' => pureUndead,
    'testedUndead' => testedUndead,
    'coInvokedHazard' => coInvokedHazard,
    'privateCandidate' => privateCandidate,
    _ => throw ArgumentError.value(
      value,
      'value',
      'Unknown UndeadClassification',
    ),
  };
}

/// The kind of Dart top-level AST declaration.
enum DeclarationKind {
  classType('class'),
  function('function'),
  enumType('enum'),
  mixinType('mixin'),
  extension('extension'),
  extensionType('extensionType'),
  typedefType('typedef'),
  variable('variable'),
  getter('getter'),
  setter('setter');

  final String jsonValue;

  const DeclarationKind(this.jsonValue);

  static DeclarationKind fromJson(String value) => switch (value) {
    'class' => classType,
    'function' => function,
    'enum' => enumType,
    'mixin' => mixinType,
    'extension' => extension,
    'extensionType' => extensionType,
    'typedef' => typedefType,
    'variable' => variable,
    'getter' => getter,
    'setter' => setter,
    _ => throw ArgumentError.value(value, 'value', 'Unknown DeclarationKind'),
  };
}

/// Suggested remediation action for a detected undead declaration.
abstract final class SuggestedAction {
  static const String delete = 'delete';
  static const String deleteWithOrphanTests = 'deleteWithOrphanTests';
  static const String manualRefactorHazard = 'manualRefactorHazard';
  static const String makePrivate = 'makePrivate';
}

/// How code in `example/` is treated during reachability analysis.
enum ExampleMode {
  /// Code in `example/` serves as pub.dev demonstration and is a consumer root
  /// immune from deletion.
  demonstration('demonstration'),

  /// Code in `example/` is treated strictly as an internal analysis target.
  strict('strict'),

  /// Code in `example/` is excluded from analysis entirely.
  skip('skip');

  final String jsonValue;

  const ExampleMode(this.jsonValue);

  static ExampleMode fromString(String value) => switch (value) {
    'demonstration' => demonstration,
    'strict' => strict,
    'skip' => skip,
    _ => throw ArgumentError.value(value, 'value', 'Unknown ExampleMode'),
  };
}

/// Package analysis mode.
enum AnalysisMode {
  /// Open-World Invariant: All exported symbols in non-src `lib/**` are Public
  /// API roots.
  library('library'),

  /// Closed application universe: Unreferenced exports in `lib/**` can be
  /// flagged if not reached by executables or other roots.
  closedApp('closed-app');

  final String value;

  const AnalysisMode(this.value);

  static AnalysisMode fromString(String value) => switch (value) {
    'library' => library,
    'closed-app' => closedApp,
    _ => throw ArgumentError.value(value, 'value', 'Unknown AnalysisMode'),
  };
}

/// Output formatting mode for CLI and reports.
enum OutputFormat {
  markdown('markdown'),
  json('json');

  final String jsonValue;

  const OutputFormat(this.jsonValue);

  static OutputFormat fromString(String value) => switch (value) {
    'markdown' || 'github' => markdown,
    'json' => json,
    _ => throw ArgumentError.value(value, 'value', 'Unknown OutputFormat'),
  };
}

/// Configuration options for reachability analysis.
final class UndeadOptions {
  final String packagePath;
  final OutputFormat format;
  final ExampleMode exampleMode;
  final AnalysisMode mode;
  final PathFilter pathFilter;
  final bool failOnUndead;
  final bool autoPubGet;
  final String? sdkPath;
  final String? jsonOutputPath;
  final FrameworkAdapter frameworkAdapter;
  final List<String> testSupportPatterns;
  final List<String> ignoreNamePatterns;
  final List<String> extraRoots;
  final List<String> entrypoints;
  final bool ignoreExternalBindings;
  final bool workspaceDiscovery;
  final bool suggestPrivate;

  bool get includeGenerated => !pathFilter.ignoreGenerated;
  bool get ignoreGenerated => pathFilter.ignoreGenerated;
  List<String> get excludePatterns => pathFilter.excludePatterns;

  UndeadOptions({
    required this.packagePath,
    this.format = OutputFormat.markdown,
    this.exampleMode = ExampleMode.demonstration,
    this.mode = AnalysisMode.library,
    PathFilter? pathFilter,
    bool? includeGenerated,
    bool ignoreGenerated = true,
    Iterable<String> excludePatterns = const [],
    this.failOnUndead = false,
    this.autoPubGet = false,
    this.sdkPath,
    this.jsonOutputPath,
    this.frameworkAdapter = const CompositeFrameworkAdapter.defaults(),
    this.testSupportPatterns = const ['Fake*', 'Mock*'],
    this.ignoreNamePatterns = const [],
    this.extraRoots = const [],
    this.entrypoints = const [],
    this.ignoreExternalBindings = false,
    this.workspaceDiscovery = true,
    this.suggestPrivate = false,
  }) : pathFilter =
           pathFilter ??
           PathFilter(
             excludePatterns: excludePatterns,
             ignoreGenerated: includeGenerated != null
                 ? !includeGenerated
                 : ignoreGenerated,
           );
}

/// Details about a test call site referencing a dead declaration.
class OrphanTestSite {
  final String file;
  final int line;
  final int column;
  final String? description;
  final bool coInvokedHazard;

  const OrphanTestSite({
    required this.file,
    required this.line,
    required this.column,
    this.description,
    this.coInvokedHazard = false,
  });

  factory OrphanTestSite.fromJson(Map<String, dynamic> json) => OrphanTestSite(
    file: json['file'] as String,
    line: json['line'] as int,
    column: json['column'] as int,
    description: json['description'] as String?,
    coInvokedHazard: json['coInvokedHazard'] as bool? ?? false,
  );

  Map<String, dynamic> toJson() => {
    'file': file,
    'line': line,
    'column': column,
    if (description != null) 'description': description,
    'coInvokedHazard': coInvokedHazard,
  };

  @override
  String toString() =>
      '$file:$line:$column${description != null ? ' ("$description")' : ''}';
}

/// A detected dead/undead declaration.
class UndeadFinding {
  final String id;
  final String name;
  final DeclarationKind kind;
  final String file;
  final int line;
  final int column;
  final int length;
  final UndeadClassification classification;
  final String suggestedAction;
  final List<OrphanTestSite>? orphanTests;
  final bool isExternalBinding;

  const UndeadFinding({
    required this.id,
    required this.name,
    required this.kind,
    required this.file,
    required this.line,
    required this.column,
    required this.length,
    required this.classification,
    required this.suggestedAction,
    this.orphanTests,
    this.isExternalBinding = false,
  });

  factory UndeadFinding.fromJson(Map<String, dynamic> json) => UndeadFinding(
    id: json['id'] as String,
    name: json['name'] as String,
    kind: DeclarationKind.fromJson(json['kind'] as String),
    file: json['file'] as String,
    line: json['line'] as int,
    column: json['column'] as int,
    length: json['length'] as int,
    classification: UndeadClassification.fromJson(
      json['classification'] as String,
    ),
    suggestedAction: json['suggestedAction'] as String,
    orphanTests: (json['orphanTests'] as List<dynamic>?)
        ?.map((t) => OrphanTestSite.fromJson(t as Map<String, dynamic>))
        .toList(),
    isExternalBinding:
        json['isExternalBinding'] as bool? ??
        json['isExternalJsInterop'] as bool? ??
        false,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.jsonValue,
    'file': file,
    'line': line,
    'column': column,
    'length': length,
    'classification': classification.jsonValue,
    'suggestedAction': suggestedAction,
    if (isExternalBinding) 'isExternalBinding': true,
    if (orphanTests != null && orphanTests!.isNotEmpty)
      'orphanTests': orphanTests!.map((t) => t.toJson()).toList(),
  };
}

/// Complete diagnostic report generated by `pkg:undead`.
class UndeadReport {
  final String version;
  final String package;
  final int totalDeclarations;
  final int pureUndeadFound;
  final int testedUndeadFound;
  final int coInvokedHazardsFound;
  final int privateCandidatesFound;
  final List<UndeadFinding> undead;

  /// Optional recommended analysis mode when package signals suggest a
  /// stricter mode (for example, [AnalysisMode.closedApp] for an unpublished
  /// package with an application entrypoint and no workspace consumers).
  final AnalysisMode? suggestedMode;

  const UndeadReport({
    required this.version,
    required this.package,
    required this.totalDeclarations,
    required this.pureUndeadFound,
    required this.testedUndeadFound,
    required this.coInvokedHazardsFound,
    this.privateCandidatesFound = 0,
    required this.undead,
    this.suggestedMode,
  });

  factory UndeadReport.fromJson(Map<String, dynamic> json) {
    final summary = json['summary'] as Map<String, dynamic>;
    final findingsList = (json['undead'] as List<dynamic>?) ?? const [];
    final suggestedModeRaw = json['suggestedMode'] as String?;
    return UndeadReport(
      version: json['version'] as String,
      package: json['package'] as String,
      totalDeclarations: summary['totalDeclarations'] as int,
      pureUndeadFound:
          (summary['pureUndead'] as int?) ??
          (summary['pureUndeads'] as int?) ??
          0,
      testedUndeadFound:
          (summary['testedUndead'] as int?) ??
          (summary['testedUndeads'] as int?) ??
          0,
      coInvokedHazardsFound: summary['coInvokedHazards'] as int,
      privateCandidatesFound:
          (summary['privateCandidates'] as int?) ??
          (summary['privateCandidate'] as int?) ??
          0,
      undead: findingsList
          .map((e) => UndeadFinding.fromJson(e as Map<String, dynamic>))
          .toList(),
      suggestedMode: suggestedModeRaw != null
          ? AnalysisMode.fromString(suggestedModeRaw)
          : null,
    );
  }

  /// Sorted, deduplicated relative file paths of unrooted top-level `main()`
  /// functions reported in [undead] (excluding
  /// [UndeadClassification.privateCandidate]).
  ///
  /// Surfaces candidate alternate entrypoints (such as `flutter run -t`
  /// targets) so humans and agents can decide whether to re-run with
  /// `--entrypoint`.
  List<String> get possibleEntrypoints {
    final files = <String>{
      for (final finding in undead)
        if (finding.kind == DeclarationKind.function &&
            finding.name == 'main' &&
            finding.classification != UndeadClassification.privateCandidate)
          finding.file,
    };
    return files.toList()..sort();
  }

  Map<String, dynamic> toJson() {
    final possible = possibleEntrypoints;
    return {
      'version': version,
      'package': package,
      'summary': {
        'totalDeclarations': totalDeclarations,
        'pureUndead': pureUndeadFound,
        'testedUndead': testedUndeadFound,
        'coInvokedHazards': coInvokedHazardsFound,
        'privateCandidates': privateCandidatesFound,
      },
      if (possible.isNotEmpty) 'possibleEntrypoints': possible,
      if (suggestedMode != null) 'suggestedMode': suggestedMode!.value,
      'undead': undead.map((z) => z.toJson()).toList(),
    };
  }
}

/// Internal representation of a top-level declaration node in the
/// package graph.
class DeclarationNode {
  final String id;
  final String name;
  final DeclarationKind kind;
  final String relativeFilePath;
  final int offset;
  final int length;
  final int line;
  final int column;
  final Element? element;
  final bool isIgnored;
  final bool isExported;
  final bool isTestSupport;
  final bool isSealed;
  final bool isNativeRoot;
  final bool isExternalBinding;
  final String? sealedSuperclassName;
  final Element? sealedSuperclassElement;
  final Set<String> outgoingTargetIds;

  DeclarationNode({
    required this.id,
    required this.name,
    required this.kind,
    required this.relativeFilePath,
    required this.offset,
    required this.length,
    required this.line,
    required this.column,
    this.element,
    this.isIgnored = false,
    this.isExported = false,
    this.isTestSupport = false,
    this.isSealed = false,
    this.isNativeRoot = false,
    this.isExternalBinding = false,
    this.sealedSuperclassName,
    this.sealedSuperclassElement,
    Set<String>? outgoingTargetIds,
  }) : outgoingTargetIds = outgoingTargetIds ?? {};

  @override
  String toString() => '$kind $name ($relativeFilePath:$line:$column)';
}

/// Representation of a test site (block or function) in a test file.
class TestBlockSite {
  final String relativeFilePath;
  final int line;
  final int column;
  final String? description;
  final Set<String> referencedDeclarationIds;

  TestBlockSite({
    required this.relativeFilePath,
    required this.line,
    required this.column,
    this.description,
    Set<String>? referencedDeclarationIds,
  }) : referencedDeclarationIds = referencedDeclarationIds ?? {};
}
