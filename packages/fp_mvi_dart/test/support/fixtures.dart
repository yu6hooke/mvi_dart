import 'dart:async';

import 'package:fp_mvi_dart/fp_mvi_dart.dart';
import 'package:fpdart/fpdart.dart' hide Task;
import 'package:mvi_dart/mvi_dart.dart';

/// Actions are plain sealed classes: nothing here relies on freezed.
sealed class Act {
  const Act();
}

/// Starts the block registered under [key] as the task `#task` (a running one is cancelled first).
final class Start extends Act {
  const Start(this.key);
  final String key;

  @override
  bool operator ==(Object other) => other is Start && other.key == key;
  @override
  int get hashCode => key.hashCode;
  @override
  String toString() => 'Start($key)';
}

/// Cancels `#task`.
final class Stop extends Act {
  const Stop();
  @override
  String toString() => 'Stop()';
}

/// Runs the block and cancels it in the same reducer call.
final class StartAndStop extends Act {
  const StartAndStop(this.key);
  final String key;
}

/// What a block emits. A subtype of [Act], so a `TaskEither<Out, _>` binds into a `TaskRaise<Act>` as is.
final class Out extends Act {
  const Out(this.label);
  final String label;

  @override
  bool operator ==(Object other) => other is Out && other.label == label;
  @override
  int get hashCode => label.hashCode;
  @override
  String toString() => 'Out($label)';
}

typedef Block = Future<Act?> Function(TaskRaise<Act> scope);

/// A feature that runs the blocks a test hands it. The state is unused.
final class Harness extends Feature<int, Act, Never> with RaisingRun<int, Act, Never> {
  Harness(super.featureContext, this.blocks);
  final Map<String, Block> blocks;

  @override
  void onReceive(Act action) {
    switch (action) {
      case Start(:final key):
        runRaising(id: #task, blocks[key]!);
      case Stop():
        cancel(#task);
      case StartAndStop(:final key):
        runRaising(id: #task, blocks[key]!);
        cancel(#task);
      case Out():
        break;
    }
  }
}

/// Records what happened, in order, across the block, its use cases and its cleanup.
final class Log {
  final List<String> entries = [];
  void call(String entry) => entries.add(entry);
}

/// A use case that logs its start and end, and takes [took] in between. It must never be cut half-way.
TaskEither<L, R> useCase<L, R>(
  Log log,
  String name,
  Either<L, R> result, {
  Duration took = const Duration(seconds: 1),
}) => TaskEither(() async {
  log('$name:start');
  await Future<void>.delayed(took);
  log('$name:end');
  return result;
});

/// A use case whose end the test controls.
final class Gate<L, R> {
  final Completer<Either<L, R>> _done = Completer();
  int runs = 0;

  TaskEither<L, R> get useCase => TaskEither(() {
    runs++;
    return _done.future;
  });

  void complete(Either<L, R> result) => _done.complete(result);
}
