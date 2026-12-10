@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The compile-time guarantees, checked by running the SDK's `dart analyze` on [probe] (no analyzer dependency).
///
/// Each line marked `// error: code` (or `code, code`) must report exactly those errors, and no other line may report
/// one. The lines without a mark are the positive controls: they prove the probe resolves and that the accepted cases
/// compile.
const probe = r'''
import 'package:fp_mvi_dart/fp_mvi_dart.dart';
import 'package:fpdart/fpdart.dart' hide Task;
import 'package:mvi_dart/mvi_dart.dart';

sealed class Act {
  const Act();
}

final class Out extends Act {
  const Out();
}

final class Other {
  const Other();
}

Future<void> accepted(TaskRaise<Act> scope) async {
  await TaskEither<Act, int>.of(1).bind(scope);
  await TaskEither<Out, int>.of(1).bind(scope);
  await TaskEither<Act?, int>.of(1).bind(scope);
  await TaskEither<Null, int>.of(1).bind(scope);
  await TaskEither<Never, int>.of(1).bind(scope);
  await TaskEither<Other, int>.of(1).mapLeft((_) => const Out()).bind(scope);
  scope.raise(const Out());
}

Future<void> rejected(TaskRaise<Act> scope, TaskRaise<Out> narrow) async {
  await TaskEither<Object, int>.of(1).bind(scope); // error: argument_type_not_assignable
  await TaskEither<Object?, int>.of(1).bind(scope); // error: argument_type_not_assignable
  await TaskEither<Other, int>.of(1).bind(scope); // error: argument_type_not_assignable
  await TaskEither<Act, int>.of(1).bind(narrow); // error: argument_type_not_assignable
  final TaskRaise<Object> widened = scope; // error: invalid_assignment
  scope.raise(const Other()); // error: argument_type_not_assignable
  scope.send(const Other()); // error: argument_type_not_assignable
}

abstract class OwnScope implements TaskRaiseScope<Act, void Function(Act?)> {} // error: invalid_use_of_type_outside_library
class OwnSubScope extends TaskRaiseScope<Act, void Function(Act?)> {} // error: invalid_use_of_type_outside_library, no_default_super_constructor
final TaskRaise<Act> made = TaskRaise<Act>._(); // error: new_with_undefined_constructor

final class Probe extends Feature<int, Act, Never> with RaisingRun<int, Act, Never> {
  Probe(super.featureContext);

  @override
  void onReceive(Act action) {
    runRaising((scope) async => const Out());
    runRaising((scope) async => const Other()); // error: return_of_invalid_type_from_closure
  }
}
''';

/// The package config of this package, with every root made absolute so that it works from a temporary directory.
String absolutePackageConfig() {
  final file = File('.dart_tool/package_config.json').absolute;
  final config = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  for (final package in (config['packages']! as List).cast<Map<String, Object?>>()) {
    package['rootUri'] = file.uri.resolve(package['rootUri']! as String).toString();
  }
  return jsonEncode(config);
}

/// The Dart code blocks of README.md, joined: the quick start has to compile as written.
String readmeExample() {
  final readme = File('README.md').readAsStringSync();
  final blocks = RegExp(r'```dart\n(.*?)```', dotAll: true).allMatches(readme).map((match) => match[1]!).toList();
  if (blocks.isEmpty) throw StateError('README.md has no dart code block');
  return blocks.join('\n');
}

/// Runs `dart analyze` once over [dir] and returns the errors as (file name, line, code).
Future<(Set<(String, int, String)>, String)> analyze(Directory dir) async {
  // `flutter test` runs in flutter_tester, not the Dart VM, so take `dart` from the Flutter SDK running the test.
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  final dart = flutterRoot == null ? 'dart' : '$flutterRoot/bin/dart';
  final result = await Process.run(dart, ['analyze', '--format=machine', dir.path], workingDirectory: dir.path);
  final output = '${result.stdout}${result.stderr}';
  // ERROR|COMPILE_TIME_ERROR|ARGUMENT_TYPE_NOT_ASSIGNABLE|/path/probe.dart|line|column|length|message
  final errors = <(String, int, String)>{
    for (final line in LineSplitter.split(output))
      if (line.split('|') case ['ERROR', _, final code, final path, final at, ...])
        (path.split(Platform.pathSeparator).last, int.parse(at), code.toLowerCase()),
  };
  return (errors, output);
}

void main() {
  late Directory dir;
  late Set<(String, int, String)> errors;
  late String output;
  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('fp_mvi_dart_static_typing_');
    Directory('${dir.path}/.dart_tool').createSync();
    File('${dir.path}/.dart_tool/package_config.json').writeAsStringSync(absolutePackageConfig());
    File('${dir.path}/probe.dart').writeAsStringSync(probe);
    File('${dir.path}/readme.dart').writeAsStringSync(readmeExample());
    (errors, output) = await analyze(dir);
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  test('the marked lines of the probe, and only those, are compile-time errors with the marked code', () {
    final expected = <(String, int, String)>{
      for (final (index, line) in probe.split('\n').indexed)
        if (RegExp(r'// error: ([\w, ]+)$').firstMatch(line) case final match?)
          for (final code in match[1]!.split(', ')) ('probe.dart', index + 1, code),
    };
    expect(expected, hasLength(12), reason: 'the probe marks 12 errors on 11 lines');
    expect(errors.where((error) => error.$1 == 'probe.dart').toSet(), expected, reason: output);
  });

  test('the README example compiles', () {
    expect(errors.where((error) => error.$1 == 'readme.dart'), isEmpty, reason: output);
  });
}
