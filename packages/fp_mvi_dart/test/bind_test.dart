import 'package:flutter_test/flutter_test.dart';
import 'package:fp_mvi_dart/fp_mvi_dart.dart';
import 'package:fpdart/fpdart.dart' hide Task;
import 'package:mvi_dart/mvi_dart.dart';

import 'support/fixtures.dart';

Future<List<Act>> collect(Block block) => raising(block)(Lifetime()).toList();

/// A failure that is not an action, as a use case would return it.
sealed class LoadError {
  const LoadError();
}

final class NotFound extends LoadError {
  const NotFound();
}

void main() {
  // Which Left types compile is checked in static_typing_test. At run time there are two outcomes.
  for (final (name, Future<Object?> Function(TaskRaise<Act> scope) bindIt, List<Act> expected) in [
    (
      'a Left ends the block and is sent',
      (scope) => TaskEither<LoadError, int>.left(const NotFound()).mapLeft((_) => const Out('mapped')).bind(scope),
      [const Out('mapped')],
    ),
    (
      'a null Left ends the block and sends nothing',
      (scope) => TaskEither<LoadError, int>.left(const NotFound()).mapLeft((_) => null).bind(scope),
      [],
    ),
  ]) {
    test(name, () async {
      expect(await collect((scope) async => Out('${await bindIt(scope)}')), expected);
    });
  }

  test('a Right is returned and the block goes on', () async {
    final log = Log();
    final emitted = await collect((scope) async {
      final first = await TaskEither<Act, int>.of(1).bind(scope);
      final second = await TaskEither<Act, int>.of(first + 1).bind(scope);
      log('after');
      return Out('$first,$second');
    });
    expect(emitted, [const Out('1,2')]);
    expect(log.entries, ['after']);
  });

  test('the TaskEither runs only when bound, and once', () async {
    final gate = Gate<Act, int>();
    final useCase = gate.useCase;
    final emitted = collect((scope) async {
      expect(gate.runs, 0);
      final value = await useCase.bind(scope);
      return Out('$value');
    });
    await pumpEventQueue();
    expect(gate.runs, 1);
    gate.complete(const Right(7));
    expect(await emitted, [const Out('7')]);
    expect(gate.runs, 1);
  });

  group('two binds at once (Future.wait)', () {
    test('the first Left ends the block; the other use case still runs to its end and its result is dropped', () async {
      final first = Gate<Act, int>();
      final second = Gate<Act, int>();
      final log = Log();
      final emitted = collect((scope) async {
        await Future.wait([first.useCase.bind(scope), second.useCase.bind(scope)]);
        log('after');
        return const Out('done');
      });
      await pumpEventQueue();
      first.complete(const Left(Out('first failed')));
      await pumpEventQueue();
      second.complete(const Left(Out('second failed')));
      expect(await emitted, [const Out('first failed')]);
      expect(log.entries, isEmpty);
      expect((first.runs, second.runs), (1, 1));
    });

    test('both Right: the block goes on with both values', () async {
      final emitted = await collect((scope) async {
        final [first, second] = await Future.wait([
          TaskEither<Act, int>.of(1).bind(scope),
          TaskEither<Act, int>.of(2).bind(scope),
        ]);
        return Out('${first + second}');
      });
      expect(emitted, [const Out('3')]);
    });
  });

  // `.wait` wraps every failure in a ParallelWaitError. A raise in one bind stops the other binds of the scope with
  // the same signal, so the wrapper holds only that signal, and the block ends with the raised action.
  group('two binds at once (record / Iterable .wait)', () {
    for (final (name, Block block, Act raised) in <(String, Block, Act)>[
      (
        'record .wait',
        (scope) async {
          await (
            TaskEither<Act, int>.left(const Out('first failed')).bind(scope),
            TaskEither<Act, int>.of(2).bind(scope),
          ).wait;
          return const Out('done');
        },
        const Out('first failed'),
      ),
      (
        'Iterable .wait',
        (scope) async {
          await [
            TaskEither<Act, int>.of(1).bind(scope),
            TaskEither<Act, int>.left(const Out('second failed')).bind(scope),
          ].wait;
          return const Out('done');
        },
        const Out('second failed'),
      ),
      (
        'a .wait nested in another .wait',
        (scope) async {
          await (
            (
              TaskEither<Act, int>.left(const Out('inner failed')).bind(scope),
              TaskEither<Act, int>.of(1).bind(scope),
            ).wait,
            TaskEither<Act, int>.of(2).bind(scope),
          ).wait;
          return const Out('done');
        },
        const Out('inner failed'),
      ),
    ]) {
      test('$name: a Left ends the block with it, not with a ParallelWaitError', () async {
        expect(await collect(block), [raised]);
      });
    }

    // An error that arrives after the raise is dropped like any late result (scope.wait); one that arrived first is not.
    test('an error that arrived before the raise is not lost: the ParallelWaitError is the task error', () async {
      final gate = Gate<Act, int>();
      final emitted = collect((scope) async {
        await (gate.useCase.bind(scope), scope.wait<int>(() async => throw StateError('bug'))).wait;
        return const Out('done');
      });
      await pumpEventQueue();
      gate.complete(const Left(Out('failed')));
      await expectLater(emitted, throwsA(isA<ParallelWaitError<Object?, Object?>>()));
    });

    test(
      'an error of a plain Future that ends after the raise is not dropped: the ParallelWaitError is the task error',
      () async {
        final emitted = collect((scope) async {
          await [
            TaskEither<Act, int>.left(const Out('failed')).bind(scope),
            Future<int>.delayed(const Duration(milliseconds: 10), () => throw StateError('late')),
          ].wait;
          return const Out('done');
        });
        await expectLater(emitted, throwsA(isA<ParallelWaitError<Object?, Object?>>()));
      },
    );

    test(
      '`on Error catch` around .wait catches the raise (ParallelWaitError is an Error): RaiseSwallowedError',
      () async {
        final log = Log();
        final emitted = collect((scope) async {
          try {
            await (
              TaskEither<Act, int>.left(const Out('failed')).bind(scope),
              TaskEither<Act, int>.of(1).bind(scope),
            ).wait;
          } on Error {
            log('caught');
          }
          return const Out('done');
        });
        await expectLater(emitted, throwsA(isA<RaiseSwallowedError>()));
        expect(log.entries, ['caught']);
      },
    );
  });

  group('toTask', () {
    for (final (name, Either<Act?, Act> result, List<Act> expected) in [
      ('a Right emits it', const Right(Out('ok')), [const Out('ok')]),
      ('a Left emits it', const Left(Out('ng')), [const Out('ng')]),
      ('a null Left emits nothing', const Left(null), []),
    ]) {
      test(name, () async {
        expect(await TaskEither.fromEither(result).toTask()(Lifetime()).toList(), expected);
      });
    }

    test('nothing runs until the task is listened to', () async {
      final gate = Gate<Act?, Act>();
      final stream = gate.useCase.toTask()(Lifetime());
      await pumpEventQueue();
      expect(gate.runs, 0);
      final emitted = stream.toList();
      await pumpEventQueue();
      expect(gate.runs, 1);
      gate.complete(const Right(Out('ok')));
      expect(await emitted, [const Out('ok')]);
    });
  });
}
