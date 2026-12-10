import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fp_mvi_dart/fp_mvi_dart.dart';
import 'package:fpdart/fpdart.dart' hide Task;
import 'package:mvi_dart_test/mvi_dart_test.dart';

import 'support/fixtures.dart';

/// Cancellation through mvi_dart (a re-run with the same id, `cancel`, `dispose`), on fake time.
/// The FeatureTester also fails a test that leaves a timer or a task running, or an action unasserted.
FeatureTester<int, Act, Never, Harness> harness(FakeAsync fa, Block block) =>
    FeatureTester(fa, 0, (featureContext) => Harness(featureContext, {'k': block}));

const half = Duration(milliseconds: 500);
const long = Duration(seconds: 5);

/// Runs [body] and returns what reached the zone as uncaught errors (types only).
List<Type> uncaught(void Function() body) {
  final errors = <Type>[];
  runZonedGuarded(body, (error, _) => errors.add(error.runtimeType));
  return errors;
}

void main() {
  group('a cancel while the block waits', () {
    for (final (name, Future<void> Function(TaskRaise<Act> scope, Log log) wait, List<String> afterwards) in [
      (
        'on a bind: the wait ends at once and the use case still runs to its end',
        (scope, log) => useCase<Act, int>(log, 'a', const Right(1)).bind(scope),
        ['a:end'],
      ),
      (
        'on scope.wait: the wait ends at once and the work still runs to its end',
        (scope, log) => scope.wait(() => Future<void>.delayed(const Duration(seconds: 1), () => log('work:end'))),
        ['work:end'],
      ),
      ('on scope.delay: the wait ends at once and its timer is cancelled', (scope, log) => scope.delay(long), []),
    ]) {
      test(
        name,
        () => fakeAsync((fa) {
          final log = Log();
          final tester = harness(fa, (scope) async {
            scope.onCancel(() => log('onCancel 1'));
            scope.onCancel(() => log('onCancel 2'));
            try {
              await wait(scope, log);
              log('after the wait');
              await useCase<Act, int>(log, 'next', const Right(1)).bind(scope);
            } finally {
              log('finally');
            }
            return const Out('done');
          });
          tester.send(const Start('k'));
          tester.advance(half);
          final started = [...log.entries];
          tester.send(const Stop());
          // onCancel runs inside cancel, in reverse order; the block then stops at the wait and runs its finally.
          expect(log.entries.skip(started.length), ['onCancel 2', 'onCancel 1', 'finally']);
          tester.advance(long);
          // Nothing after the wait ran, the next use case never started, and no action was received.
          expect(log.entries.skip(started.length + 3), afterwards);
        }),
      );
    }
  });

  test(
    'a re-run with the same id stops the old block; only the new one emits',
    () => fakeAsync((fa) {
      final log = Log();
      var runs = 0;
      final tester = harness(fa, (scope) async {
        final run = ++runs;
        await useCase<Act, int>(log, 'u$run', const Right(1)).bind(scope);
        log('after u$run');
        return Out('done $run');
      });
      tester.send(const Start('k'));
      tester.advance(half);
      tester.send(const Start('k'));
      tester.advance(long);
      tester.receive(const Out('done 2'));
      expect(log.entries, ['u1:start', 'u2:start', 'u1:end', 'u2:end', 'after u2']);
    }),
  );

  test(
    'a use case that outlives its block can still report progress: it is dropped and the use case runs to its end',
    () => fakeAsync((fa) {
      final log = Log();
      final tester = harness(fa, (scope) async {
        await TaskEither<Act, int>(() async {
          for (var i = 1; i <= 3; i++) {
            await Future<void>.delayed(const Duration(seconds: 1));
            scope.send(Out('progress $i'));
            log('progress $i');
          }
          log('use case end');
          return const Right(1);
        }).bind(scope);
        return const Out('done');
      });
      tester.send(const Start('k'));
      tester.advance(const Duration(milliseconds: 1500));
      tester.receive(const Out('progress 1'));
      tester.send(const Stop());
      tester.advance(long);
      expect(log.entries, ['progress 1', 'progress 2', 'progress 3', 'use case end']);
    }),
  );

  test(
    'disposing the feature stops the block like a cancel',
    () => fakeAsync((fa) {
      final log = Log();
      final tester = harness(fa, (scope) async {
        try {
          await scope.delay(long);
          log('after');
        } finally {
          log('finally');
        }
        return const Out('done');
      });
      tester.send(const Start('k'));
      tester.advance(half);
      tester.feature.dispose();
      fa.flushMicrotasks();
      expect(log.entries, ['finally']);
    }),
  );

  test(
    'a task cancelled in the reducer call that ran it never starts its block',
    () => fakeAsync((fa) {
      final log = Log();
      final tester = harness(fa, (scope) async {
        log('started');
        return const Out('done');
      });
      tester.send(const StartAndStop('k'));
      tester.advance(long);
      expect(log.entries, isEmpty);
    }),
  );

  test(
    'a plain await is not a stop point: the code up to the next scope operation runs, but the bind there starts '
    'nothing and nothing is emitted',
    () => fakeAsync((fa) {
      final log = Log();
      final tester = harness(fa, (scope) async {
        await Future<void>.delayed(const Duration(seconds: 1));
        log('between');
        scope.send(const Out('progress'));
        await useCase<Act, int>(log, 'next', const Right(1)).bind(scope);
        log('after');
        return const Out('done');
      });
      tester.send(const Start('k'));
      tester.advance(half);
      tester.send(const Stop());
      tester.advance(long);
      expect(log.entries, ['between']);
    }),
  );

  // Start, cancel at 500ms, run on to 5.5s. Nothing may be received (the FeatureTester checks that); only the errors
  // that reach the zone differ. After a cancel nobody listens to the task, so its errors go to the zone that ran it.
  for (final (name, Block block, List<Type> errors) in <(String, Block, List<Type>)>[
    (
      'after a plain await, ensureActive stops the block',
      (scope) async {
        await Future<void>.delayed(const Duration(seconds: 1));
        scope.ensureActive();
        return const Out('done');
      },
      [],
    ),
    (
      'after a plain await, a raise sends nothing',
      (scope) async {
        await Future<void>.delayed(const Duration(seconds: 1));
        scope.raise(const Out('failed'));
      },
      [],
    ),
    (
      'after a plain await, a return sends nothing and is not an error',
      (scope) async {
        await Future<void>.delayed(const Duration(seconds: 1));
        return const Out('done');
      },
      [],
    ),
    (
      'catching the cancellation and completing normally is RaiseSwallowedError',
      (scope) async {
        try {
          await scope.delay(long);
        } catch (_) {}
        return const Out('done');
      },
      [RaiseSwallowedError],
    ),
    (
      'an error thrown by a finally is reported',
      (scope) async {
        try {
          await scope.delay(long);
        } finally {
          throw StateError('cleanup failed');
        }
      },
      [StateError],
    ),
    (
      'the late error of the abandoned work is dropped, like the late result',
      (scope) async {
        await scope.wait(() => Future<void>.delayed(const Duration(seconds: 1), () => throw StateError('late')));
        return const Out('done');
      },
      [],
    ),
  ]) {
    test('cancelled: $name', () {
      final reported = uncaught(
        () => fakeAsync((fa) {
          final tester = harness(fa, block);
          tester.send(const Start('k'));
          tester.advance(half);
          tester.send(const Stop());
          tester.advance(long);
        }),
      );
      expect(reported, errors);
    });
  }
}
