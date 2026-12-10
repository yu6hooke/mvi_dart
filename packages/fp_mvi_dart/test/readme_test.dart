import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Dart blocks of [markdown], optionally only those under the heading [section].
List<String> dartBlocks(String markdown, {String? section}) {
  var text = markdown;
  if (section != null) {
    final start = text.indexOf('\n$section\n');
    if (start < 0) throw StateError('no "$section" heading');
    final end = text.indexOf('\n## ', start + section.length + 2);
    text = text.substring(start, end < 0 ? text.length : end);
  }
  return RegExp(r'```dart\n(.*?)```', dotAll: true).allMatches(text).map((match) => match[1]!).toList();
}

/// The non-blank lines of [code], without indentation, so an excerpt matches at any depth.
List<String> lines(String code) => [
  for (final line in code.split('\n'))
    if (line.trim().isNotEmpty) line.trim(),
];

bool containsRun(List<String> haystack, List<String> needle) {
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var j = 0;
    while (j < needle.length && haystack[i + j] == needle[j]) {
      j++;
    }
    if (j == needle.length) return true;
  }
  return false;
}

/// The README shows excerpts of the example, which is compiled and tested on its own. Each block has to appear
/// there line for line, so the README cannot drift from code that works.
void main() {
  final sources = {
    for (final file in Directory('example').listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.dart') && !file.path.endsWith('.freezed.dart') && !file.path.contains('.dart_tool'))
        file.path: lines(file.readAsStringSync()),
  };

  test('the example sources are found', () => expect(sources.keys, contains('example/lib/main.dart')));

  for (final (readme, section) in [('README.md', null), ('../../README.md', '## fp_mvi_dart')]) {
    final blocks = dartBlocks(File(readme).readAsStringSync(), section: section);
    test('$readme has Dart blocks to check', () => expect(blocks, isNotEmpty));
    for (final (index, block) in blocks.indexed) {
      test('$readme, Dart block ${index + 1}, is an excerpt of the example', () {
        final excerpt = lines(block);
        expect(sources.values.any((source) => containsRun(source, excerpt)), isTrue, reason: block);
      });
    }
  }
}
