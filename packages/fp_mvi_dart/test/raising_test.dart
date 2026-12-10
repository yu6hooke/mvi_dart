import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fp_mvi_dart/fp_mvi_dart.dart';
import 'package:fpdart/fpdart.dart' hide Task;
import 'package:mvi_dart/mvi_dart.dart';

import 'support/fixtures.dart';

/// Runs a block as a task that is never cancelled and collects what it emits.
Future<List<Act>> collect(Block block) => raising(block)(Lifetime()).toList();

TaskEither<Act, String> right(String value) => TaskEither.of(value);
TaskEither<Act, String> left(String label) => TaskEither.left(Out(label));

void main() {
  group('what the task emits: each send in order, then the returned or raised action; null emits nothing', () {
    for (final (name, Block block, expected) in <(String, Block, List<Act>)>[
      ('a returned action', (scope) async => const Out('done'), [const Out('done')]),
      ('a returned null', (scope) async => null, []),
      ('a raised action', (scope) async => scope.raise(const Out('failed')), [const Out('failed')]),
      ('a raised null', (scope) async => scope.raise(null), []),
      (
        'ensure(true) continues',
        (scope) async {
          scope.ensure(true, () => const Out('no'));
          return const Out('done');
        },
        [const Out('done')],
      ),
      (
        'ensure(false) raises',
        (scope) async {
          scope.ensure(false, () => const Out('no'));
          return const Out('done');
        },
        [const Out('no')],
      ),
      (
        'ensureNotNull(value) returns it',
        (scope) async => Out(scope.ensureNotNull('v', () => const Out('null'))),
        [const Out('v')],
      ),
      (
        'ensureNotNull(null) raises',
        (scope) async => Out(scope.ensureNotNull<String>(null, () => const Out('null'))),
        [const Out('null')],
      ),
      (
        'sends, then the returned action',
        (scope) async {
          scope.send(const Out('loading'));
          await scope.wait(() async {});
          scope.send(const Out('half'));
          return const Out('done');
        },
        [const Out('loading'), const Out('half'), const Out('done')],
      ),
      (
        'sends, then the raised action',
        (scope) async {
          scope.send(const Out('loading'));
          scope.raise(const Out('failed'));
        },
        [const Out('loading'), const Out('failed')],
      ),
    ]) {
      test(name, () async => expect(await collect(block), expected));
    }

    test('raise returns Never, so a null check before it promotes the value', () async {
      String? maybe() => 'x';
      final emitted = await collect((scope) async {
        final value = maybe();
        if (value == null) scope.raise(const Out('null'));
        return Out(value.toUpperCase()); // compiles only because value is promoted to String
      });
      expect(emitted, [const Out('X')]);
    });

    test('nothing after a raise runs', () async {
      final log = Log();
      await collect((scope) async {
        await left('ng').bind(scope);
        log('after');
        return null;
      });
      expect(log.entries, isEmpty);
    });
  });

  group('when the block runs', () {
    test('not when the task is created or listened to, but in a microtask after that', () async {
      var started = false;
      final stream = raising<Act>((scope) async {
        started = true;
        return null;
      })(Lifetime());
      expect(started, isFalse);
      final done = stream.toList();
      expect(started, isFalse);
      await done;
      expect(started, isTrue);
    });

    test('a task that is never listened to never runs its block', () async {
      var started = false;
      raising<Act>((scope) async {
        started = true;
        return null;
      })(Lifetime());
      await pumpEventQueue();
      expect(started, isFalse);
    });
  });

  group('catching inside the block', () {
    for (final (name, Block block, Matcher outcome) in <(String, Block, Matcher)>[
      (
        '`on Exception catch` lets a raise pass (the stop signal is not an Exception)',
        (scope) async {
          try {
            scope.raise(const Out('raised'));
          } on Exception {
            return const Out('caught');
          }
        },
        completion([const Out('raised')]),
      ),
      (
        '`on Error catch` lets a failed bind pass',
        (scope) async {
          try {
            await left('raised').bind(scope);
          } on Error {
            return const Out('caught');
          }
          return null;
        },
        completion([const Out('raised')]),
      ),
      (
        'a catch that rethrows ends the block normally',
        (scope) async {
          try {
            scope.raise(const Out('raised'));
          } catch (_) {
            rethrow;
          }
        },
        completion([const Out('raised')]),
      ),
      (
        '`catch (_)` around a raise, then a normal return, is RaiseSwallowedError',
        (scope) async {
          try {
            scope.raise(const Out('x'));
          } catch (_) {}
          return const Out('done');
        },
        throwsA(isA<RaiseSwallowedError>()),
      ),
      (
        '`on Object` around a failed bind, then a normal return, is RaiseSwallowedError',
        (scope) async {
          try {
            await left('x').bind(scope);
          } on Object {
            // swallowed
          }
          return const Out('done');
        },
        throwsA(isA<RaiseSwallowedError>()),
      ),
    ]) {
      test(name, () => expectLater(collect(block), outcome));
    }

    test(
      'after a swallowed raise the next bind starts nothing and rethrows: the first raise is what is emitted',
      () async {
        final log = Log();
        final emitted = await collect((scope) async {
          try {
            scope.raise(const Out('first'));
          } catch (_) {}
          await useCase<Act, String>(log, 'next', const Right('v')).bind(scope);
          scope.raise(const Out('second'));
        });
        expect(emitted, [const Out('first')]);
        expect(log.entries, isEmpty);
      },
    );

    test('finally runs after a raise; a send there is dropped and does not cut the finally short', () async {
      final log = Log();
      final emitted = await collect((scope) async {
        try {
          scope.raise(const Out('raised'));
        } finally {
          scope.send(const Out('dropped'));
          log('finally end');
        }
      });
      expect(emitted, [const Out('raised')]);
      expect(log.entries, ['finally end']);
    });
  });

  group('errors that are not raises', () {
    test('an exception thrown by the block is the task error, with its own stack trace', () async {
      StackTrace? thrownAt;
      final failure =
          await raising<Act>((scope) async {
                try {
                  throw const FormatException('bug');
                } on FormatException catch (_, trace) {
                  thrownAt = trace;
                  rethrow;
                }
              })(Lifetime())
              .toList()
              .then<Object>((_) => fail('expected an error'), onError: (Object e, StackTrace t) => (e, t));
      final (error, trace) = failure as (Object, StackTrace);
      expect(error, isFormatException);
      expect(trace.toString(), thrownAt.toString());
    });

    test('an error thrown by a bound TaskEither (a bug: it should return a Left) is the task error', () async {
      final emitted = collect((scope) async {
        await TaskEither<Act, String>(() => throw StateError('bug')).bind(scope);
        return null;
      });
      await expectLater(emitted, throwsStateError);
    });

    test('the sends before the error are still emitted', () async {
      final events = <Object>[];
      final done = Completer<void>();
      raising<Act>((scope) async {
            scope.send(const Out('loading'));
            throw StateError('bug');
          })(Lifetime())
          .listen(events.add, onError: (Object error) => events.add(error.runtimeType), onDone: done.complete);
      await done.future;
      expect(events, [const Out('loading'), StateError]);
    });
  });

  group('a scope used outside its block', () {
    late TaskRaise<Act> leaked;
    setUp(() async {
      await collect((scope) async {
        leaked = scope;
        return null;
      });
    });

    for (final (name, void Function() use) in <(String, void Function())>[
      ('raise', () => leaked.raise(const Out('late'))),
      ('ensureActive', () => leaked.ensureActive()),
      ('onCancel', () => leaked.onCancel(() {})),
    ]) {
      test('$name throws RaiseLeakedError', () => expect(use, throwsA(isA<RaiseLeakedError>())));
    }

    test(
      'send drops the action and does not throw',
      () => expect(() => leaked.send(const Out('late')), returnsNormally),
    );

    for (final (name, Future<Object?> Function(Log log) use) in <(String, Future<Object?> Function(Log))>[
      ('wait', (log) => leaked.wait(() async => log('started'))),
      ('bind', (log) => useCase<Act, int>(log, 'u', const Right(1)).bind(leaked)),
    ]) {
      test('$name throws RaiseLeakedError and starts nothing', () async {
        final log = Log();
        await expectLater(use(log), throwsA(isA<RaiseLeakedError>()));
        expect(log.entries, isEmpty);
      });
    }

    // The scope can't tell who calls it, so the raise also lands on the block that owns the scope.
    test("a raise through a scope from another running block fails this block's task with RaiseLeakedError, "
        'and ends the owner block with that action at its next wait', () async {
      final otherStarted = Completer<TaskRaise<Act>>();
      final release = Completer<void>();
      final log = Log();
      final other = raising<Act>((scope) async {
        otherStarted.complete(scope);
        await scope.wait(() => release.future);
        log('owner:after wait');
        return const Out('owner done');
      })(Lifetime()).toList();
      final foreign = await otherStarted.future;
      await expectLater(collect((scope) async => foreign.raise(const Out('x'))), throwsA(isA<RaiseLeakedError>()));
      release.complete();
      expect(await other, [const Out('x')]);
      expect(log.entries, isEmpty);
    });
  });
}
