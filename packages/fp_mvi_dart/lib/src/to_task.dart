import 'package:fpdart/fpdart.dart' hide Task;
import 'package:mvi_dart/mvi_dart.dart';

/// A one-step [Task] from a [TaskEither] whose both sides are already actions.
extension TaskEitherToTask<A extends Object> on TaskEither<A?, A> {
  /// Emits the Right, or the Left (a null Left emits nothing). Map both sides to actions first:
  ///
  /// ```dart
  /// run(useCase.execute(arg).map(XAction.done).mapLeft(XAction.failed).toTask());
  /// ```
  ///
  /// Nothing runs until mvi_dart runs the task. A cancellation drops the result; the TaskEither itself runs to its end.
  Task<A> toTask() => (life) async* {
    final action = switch (await life.guard(run())) {
      Left(:final value) => value,
      Right(:final value) => value,
    };
    if (action != null) yield action;
  };
}
