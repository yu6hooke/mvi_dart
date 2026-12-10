import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mvi_dart/mvi_dart.dart';
import 'package:mvi_dart_test/mvi_dart_test.dart';

/// Runs [body] as the task `#t` of a [TaskRunner], and returns the runner, what the task sent, and its [Lifetime].
(TaskRunner<String>, List<String>, Lifetime Function()) start(Stream<String> Function(Lifetime life) body) {
  final sent = <String>[];
  final runner = TaskRunner<String>(sent.add);
  late Lifetime life;
  runner.run((l) => body(life = l), id: #t);
  return (runner, sent, () => life);
}

/// The guarantees of [Lifetime] and [TaskRunner] that tasks rely on, fixed here rather than through features.
void main() {
  group('onCancel', () {
    test('callbacks run once, in reverse order, when the task is cancelled', () {
      final log = <String>[];
      final (runner, _, life) = start((life) => const Stream.empty());
      life().onCancel(() => log.add('first'));
      life().onCancel(() => log.add('second'));
      runner.cancel(#t);
      runner.cancel(#t);
      expect(log, ['second', 'first']);
    });

    test('a callback added after the cancel runs at once', () {
      final log = <String>[];
      final (runner, _, life) = start((life) => const Stream.empty());
      runner.cancel(#t);
      life().onCancel(() => log.add('late'));
      expect(log, ['late']);
    });
  });

  group('guard', () {
    test('a cancel releases the waiter at once with Cancelled; the guarded work goes on and its result is dropped', () {
      fakeAsync((fa) {
        final work = Completer<String>();
        Object? caught;
        final (runner, sent, life) = start((life) async* {
          try {
            yield await life.guard(work.future);
          } on Cancelled catch (e) {
            caught = e;
          }
        });
        fa.flushMicrotasks();
        runner.cancel(#t);
        fa.flushMicrotasks();
        expect(caught, isA<Cancelled>());
        work.complete('late');
        fa.flushMicrotasks();
        expect(sent, isEmpty);
      });
    });

    test('after a cancel it fails at once without waiting', () async {
      final (runner, _, life) = start((life) => const Stream.empty());
      runner.cancel(#t);
      await expectLater(life().guard(Completer<void>().future), throwsA(isA<Cancelled>()));
    });

    test('a late error of the guarded work is dropped', () {
      final errors = <Object>[];
      runZonedGuarded(() {
        fakeAsync((fa) {
          final work = Completer<String>();
          final (runner, _, life) = start((life) async* {
            yield await life.guard(work.future);
          });
          fa.flushMicrotasks();
          runner.cancel(#t);
          work.completeError(StateError('late'));
          fa.flushMicrotasks();
        });
      }, (error, _) => errors.add(error));
      expect(errors, isEmpty);
    });
  });

  test('delay: a cancel ends the wait and cancels its timer', () {
    fakeAsync((fa) {
      final (runner, _, life) = start((life) async* {
        await life.delay(const Duration(seconds: 1));
        yield 'done';
      });
      fa.flushMicrotasks();
      expect(fa.pendingTimers, hasLength(1));
      runner.cancel(#t);
      fa.flushMicrotasks();
      expect(fa.pendingTimers, isEmpty);
    });
  });

  test('TaskRunner drops what a task sends after it is cancelled', () {
    fakeAsync((fa) {
      final out = StreamController<String>();
      final (runner, sent, _) = start((life) => out.stream);
      out.add('before');
      fa.flushMicrotasks();
      runner.cancel(#t);
      out.add('after');
      fa.flushMicrotasks();
      expect(sent, ['before']);
      unawaited(out.close());
    });
  });
}
