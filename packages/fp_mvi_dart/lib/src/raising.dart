import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:fpdart/fpdart.dart' hide Task;
import 'package:mvi_dart/mvi_dart.dart';

/// The scope of a [raising] block that emits actions of type [A]. Write this name, not [TaskRaiseScope].
///
/// The second type argument of [TaskRaiseScope] is a marker. It makes a `TaskRaise<A>` usable wherever a scope for
/// a Left of type `A?` or narrower is expected, and nowhere else (see [TaskRaiseAccepting]).
typedef TaskRaise<A extends Object> = TaskRaiseScope<A, void Function(A?)>;

/// A scope that can take a Left of type [L]. This is what [TaskEitherBind.bind] asks for.
///
/// `void Function(A?)` is a subtype of `void Function(L)` exactly when `L` is a subtype of `A?`. So a
/// `TaskRaise<A>` is accepted for a Left that is `A`, `A?`, a subtype of `A`, `Null` or `Never`, and a wider Left
/// is a compile-time error. Without the marker, Dart's covariant generics would let a `TaskRaise<Action>` pass as a
/// `TaskRaise<Object>`, and a wider Left would only fail at run time.
typedef TaskRaiseAccepting<L> = TaskRaiseScope<Object, void Function(L)>;

/// The scope behind [TaskRaise]. Only [raising] creates one, and it is valid only while its block runs.
///
/// Every wait in the block goes through the scope: [TaskEitherBind.bind], [wait] or [delay]. These are the points
/// where the block stops when it raises elsewhere or when its task is cancelled. A plain `await` does not stop the
/// block, but nothing after it can start new work through the scope or emit an action.
final class TaskRaiseScope<A extends Object, W> {
  TaskRaiseScope._(this._life, this._emit);

  final Lifetime _life;
  final void Function(A action) _emit;

  bool _cancelled = false;
  bool _closed = false;

  /// The signal that is unwinding the block, once it raised or noticed the cancellation.
  _Stop? _stop;

  /// Ends the block. [action] is emitted as the task's last action; null emits nothing.
  ///
  /// The return type is [Never], so `if (x == null) scope.raise(...)` promotes `x` to non-null after it.
  Never raise(A? action) {
    _checkActive();
    throw _stop = _Raised(this, action);
  }

  /// Ends the block with [action] when [condition] is false.
  void ensure(bool condition, A? Function() action) {
    if (!condition) raise(action());
  }

  /// Returns [value], or ends the block with [action] when it is null.
  T ensureNotNull<T extends Object>(T? value, A? Function() action) => value ?? raise(action());

  /// Emits [action] now, before the block's last action (progress, partial results).
  ///
  /// Dropped once the block is stopping, after a cancellation (mvi_dart drops every action of a cancelled task), and
  /// after the block has ended. It never throws, so a `finally` that sends runs to its end, and a use case that
  /// outlives its block and still reports progress is not cut short.
  void send(A action) {
    if (_closed || _stop != null) return;
    _emit(action);
  }

  /// Starts [start] and waits for it. Throws the stop signal instead of starting it when the block is already
  /// stopping or cancelled, and instead of returning when that happens while waiting.
  ///
  /// The work itself is not stopped by a cancellation (a Dart Future cannot be stopped from outside). Its late result
  /// or error is dropped. Use [onCancel] to stop it when it has a way to be stopped.
  Future<T> wait<T>(Future<T> Function() start) => _suspend(start);

  /// Waits for [duration]. A cancellation ends the wait at once and cancels its timer.
  Future<void> delay(Duration duration) => _suspend(() => _life.delay(duration));

  /// Throws the stop signal when the task has been cancelled. For a long synchronous stretch between waits.
  void ensureActive() => _checkActive();

  /// Runs [callback] when the task is cancelled (at once if it already was). Callbacks run in reverse order.
  void onCancel(void Function() callback) {
    _checkOpen();
    _life.onCancel(callback);
  }

  Future<T> _suspend<T>(Future<T> Function() start) async {
    _checkActive();
    final T value;
    try {
      value = await _life.guard(start());
    } on Object {
      _checkActive();
      rethrow;
    }
    _checkActive();
    return value;
  }

  void _checkOpen() {
    if (_closed) throw RaiseLeakedError._();
  }

  /// Runs before anything starts and after every wait: throws the stop signal once the block is stopping or the
  /// task is cancelled. The same signal object is thrown again on every later check, so a swallowed one comes back.
  void _checkActive() {
    _checkOpen();
    if (_stop case final stop?) throw stop;
    if (_cancelled) throw _stop = _Cancelled(this);
  }
}

/// Thrown when a scope is used after its block completed, or inside another block. [TaskRaiseScope.send] is the
/// exception: after the block it drops the action instead.
///
/// In the second case it fails the block that used the foreign scope. The scope can't tell who calls it, so a raise
/// through it also ends the block that owns the scope, with that action.
final class RaiseLeakedError extends StateError {
  RaiseLeakedError._() : super('A TaskRaise was used outside its own raising block');
}

/// The block caught its own stop signal (a raise, a failed bind, or a cancellation) and then completed normally.
///
/// Dart cannot forbid a catch-all (`catch (_)`, `on Object`), so the scope checks at the end of the block instead.
/// Catch with `on Exception` (the stop signal is neither an [Exception] nor an [Error]) or rethrow.
final class RaiseSwallowedError extends StateError {
  RaiseSwallowedError._(String what)
    : super('$what was caught inside the raising block, which then completed normally');
}

/// The control-flow signal that unwinds a block. Not an [Exception] or [Error], so `on Exception catch` lets it pass.
sealed class _Stop {
  const _Stop(this.scope);
  final Object scope;
}

final class _Raised extends _Stop {
  const _Raised(super.scope, this.action);
  final Object? action;

  @override
  String toString() => 'raise($action)';
}

final class _Cancelled extends _Stop {
  const _Cancelled(super.scope);

  @override
  String toString() => 'The cancellation';
}

/// Builds a [Task] from a block that reads as the happy path. Use `run(raising(...), id: ...)`, or `runRaising` from
/// [RaisingRun].
///
/// The task emits each [TaskRaise.send] in order, then the action the block returned or raised (null emits
/// nothing). The block starts in a microtask after the task is listened to, never inside the reducer.
///
/// When the task is cancelled (a re-run with the same id, or the feature is disposed), the block stops at its next
/// scope operation: a pending wait ends at once, and nothing new starts through the scope. `finally` blocks run.
/// Work that was already started (a bound use case) runs to its end; only its result is dropped.
///
/// Errors that are not stop signals reach mvi_dart as task errors. After a cancellation nobody listens to the task
/// any more, so they go to the zone that ran the task, like the errors of an `async*` task's `finally`.
Task<A> raising<A extends Object>(Future<A?> Function(TaskRaise<A> scope) block) => (life) {
  final zone = Zone.current;
  final out = StreamController<A>();
  final scope = TaskRaise<A>._(life, out.add);
  life.onCancel(() => scope._cancelled = true);
  out.onListen = () => scheduleMicrotask(() async {
    if (!scope._cancelled) await _drive(scope, block, out, zone);
    // Not awaited: after a cancellation nobody listens, and the done event is never delivered.
    unawaited(out.close());
  });
  return out.stream;
};

Future<void> _drive<A extends Object>(
  TaskRaise<A> scope,
  Future<A?> Function(TaskRaise<A> scope) block,
  StreamController<A> out,
  Zone zone,
) async {
  A? last;
  (Object, StackTrace)? failure;
  try {
    last = await block(scope);
    if (scope._stop case final stop?) {
      last = null;
      failure = (RaiseSwallowedError._('$stop'), StackTrace.current);
    }
  } on Object catch (error, trace) {
    switch (error is _Stop ? error : _onlyStopIn(error, scope)) {
      case final _Stop stop when !identical(stop.scope, scope):
        failure = (RaiseLeakedError._(), trace);
      case final _Raised raised:
        last = raised.action as A?;
      case _Cancelled():
        break;
      case null:
        failure = (error, trace);
    }
  } finally {
    scope._closed = true;
  }
  // mvi_dart drops the actions of a cancelled task, but an error has to go somewhere.
  if (scope._cancelled) {
    if (failure case (final error, final trace)) zone.handleUncaughtError(error, trace);
    return;
  }
  if (failure case (final error, final trace)) {
    out.addError(error, trace);
  } else if (last != null) {
    out.add(last);
  }
}

/// The stop signal of [scope] when [error] is a [ParallelWaitError] (from `(a, b).wait` or `[a, b].wait`) whose
/// errors are all that signal. A bind that raises stops every other bind of the same scope with the same signal,
/// so this is what a raise inside a parallel wait looks like. A `.wait` nested in another `.wait` is unwrapped the
/// same way. Null when any other error is among them: then the ParallelWaitError is the task error as it is, so that
/// error is not lost.
_Stop? _onlyStopIn(Object error, Object scope) {
  if (error is! ParallelWaitError) return null;
  _Stop? stop;
  for (final item in _parallelErrors(error.errors)) {
    if (item == null) continue;
    final inner = item is AsyncError ? item.error : item;
    final found = inner is _Stop ? inner : _onlyStopIn(inner, scope);
    if (found == null || !identical(found.scope, scope)) return null;
    stop = found;
  }
  return stop;
}

/// The errors of a ParallelWaitError: a List for `Iterable.wait`, a record of 2 to 9 fields for a record's `wait`.
Iterable<Object?> _parallelErrors(Object? errors) sync* {
  if (errors is Iterable<Object?>) {
    yield* errors;
  } else if (errors is Record) {
    final dynamic record = errors;
    final fields = <Object? Function()>[
      () => record.$1,
      () => record.$2,
      () => record.$3,
      () => record.$4,
      () => record.$5,
      () => record.$6,
      () => record.$7,
      () => record.$8,
      () => record.$9,
    ];
    for (final field in fields) {
      try {
        yield field();
      } on NoSuchMethodError {
        return;
      }
    }
  } else {
    yield errors; // unknown shape: treated as a real error by the caller
  }
}

/// Adds [runRaising] to a feature: the fixed form for a task of several steps. It takes nothing but a block over the
/// scope, so a feature does not write such a task by hand. `run` stays callable; this is a convention, not a fence.
///
/// It extends mvi_dart without changing it. `Feature.run` is `@protected`, so an extension cannot reach it and this
/// has to be a mixin. Because `Feature` is a `base` class, a feature that mixes this in is `base`, `final` or `sealed`.
base mixin RaisingRun<S, A extends Object, E> on Feature<S, A, E> {
  /// `run(raising(block), id: id)`, with the block as the first argument so that `dart format` keeps
  /// `runRaising(id: #x, (scope) async {` on one line.
  @protected
  @nonVirtual
  void runRaising(Future<A?> Function(TaskRaise<A> scope) block, {Object? id}) => run(raising(block), id: id);
}

/// Binding a [TaskEither] inside a [raising] block (arrow-kt's `bind`).
extension TaskEitherBind<L, R> on TaskEither<L, R> {
  /// Runs this TaskEither and returns its Right. A Left ends the block and is emitted as the task's last action
  /// (a null Left emits nothing). Map the Left to an action first: `await useCase.mapLeft(toAction).bind(scope)`.
  ///
  /// A Left wider than the scope's action does not compile (see [TaskRaiseAccepting]).
  /// When the block is already stopping or cancelled, this TaskEither is not run at all. Once run, it runs to its end
  /// even if the task is cancelled: treat each TaskEither (a use case) as one unit that is never cut half-way.
  Future<R> bind(TaskRaiseAccepting<L> scope) async => switch (await scope._suspend(run)) {
    Right(:final value) => value,
    Left(:final value) => scope.raise(value),
  };
}
