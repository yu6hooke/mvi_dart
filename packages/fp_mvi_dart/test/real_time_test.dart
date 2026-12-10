import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fp_mvi_dart/fp_mvi_dart.dart';
import 'package:fpdart/fpdart.dart' hide Task;
import 'package:mvi_dart/mvi_dart.dart';

import 'support/fixtures.dart';

/// The cancellation guarantees that depend on the event loop and the zone, again on real time (no fakeAsync, no
/// FeatureTester): a cancel during a bind, and where a swallowed cancellation is reported. The use cases are [Gate]s,
/// so the test decides when each one ends.
final class Live {
  Live(Map<String, Block> blocks) {
    feature = Harness(FeatureContext<int, Act>.detached(RootCell(0), onTaskAction: received.add), blocks);
  }

  final List<Act> received = [];
  late final Harness feature;

  Future<void> send(Act action) async {
    feature.send(action);
    await pumpEventQueue();
  }
}

void main() {
  test(
    'a cancel during a bind: the block stops, finally runs, the use case runs to its end, the next never starts',
    () async {
      final first = Gate<Act, int>();
      final next = Gate<Act, int>();
      final log = Log();
      final live = Live({
        'k': (scope) async {
          try {
            await first.useCase.bind(scope);
            log('after first');
            await next.useCase.bind(scope);
          } finally {
            log('finally');
          }
          return const Out('done');
        },
      });
      await live.send(const Start('k'));
      expect(first.runs, 1);
      await live.send(const Stop());
      expect(log.entries, ['finally']);
      first.complete(const Right(1));
      await pumpEventQueue();
      expect(log.entries, ['finally']);
      expect(next.runs, 0);
      expect(live.received, isEmpty);
      expect(live.feature.hasRunningTasks, isFalse);
    },
  );

  test('a swallowed cancellation reaches the zone as RaiseSwallowedError', () async {
    final errors = <Object>[];
    final done = Completer<void>();
    runZonedGuarded(() async {
      final gate = Gate<Act, int>();
      final live = Live({
        'k': (scope) async {
          try {
            await gate.useCase.bind(scope);
          } on Object {
            // swallowed
          }
          return const Out('done');
        },
      });
      await live.send(const Start('k'));
      await live.send(const Stop());
      done.complete();
    }, (error, _) => errors.add(error));
    await done.future;
    await pumpEventQueue();
    expect(errors, [isA<RaiseSwallowedError>()]);
  });
}
