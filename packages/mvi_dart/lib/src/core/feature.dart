import 'dart:async';

import 'package:flutter/foundation.dart';

import 'effect.dart';
import 'shared.dart';
import 'store.dart';
import 'task.dart';

final class FeatureContext<S, A> {
  FeatureContext({required this.cell, required this.upstream, required this.shared, this.onTaskAction});

  factory FeatureContext.detached(
    StateCell<S> cell, {
    void Function(A action)? upstream,
    SharedStore? shared,
    void Function(A action)? onTaskAction,
  }) => FeatureContext(
    cell: cell,
    upstream: upstream ?? (_) {},
    shared: shared ?? SharedStore(),
    onTaskAction: onTaskAction,
  );

  final StateCell<S> cell;
  final void Function(A action) upstream;
  final SharedStore shared;

  final void Function(A action)? onTaskAction;
}

/// Builds a feature from the wiring a scope provides. Holding one of these lets the app assemble a feature's
/// dependencies once, outside the view, and hand the scope only the finished factory.
typedef FeatureFactory<S, A, F extends Feature<S, A, Object?>> = F Function(FeatureContext<S, A> featureContext);

/// The parent's cell, which a child scope projects through its lens. Not exported: outside the feature, state is
/// read through [Feature.state] and changed only by actions.
StateCell<S> cellOf<S>(Feature<S, Object?, Object?> feature) => feature._cell;

/// The store a child scope shares with its parent. Not exported, for the same reason as [cellOf].
SharedStore sharedOf(Feature<Object?, Object?, Object?> feature) => feature._shared;

abstract base class Feature<S, A, E> {
  Feature(FeatureContext<S, A> featureContext)
    : _cell = featureContext.cell,
      _upstream = featureContext.upstream,
      _onTaskAction = featureContext.onTaskAction,
      _shared = featureContext.shared;

  final StateCell<S> _cell;
  final void Function(A) _upstream;
  final void Function(A)? _onTaskAction;
  final SharedStore _shared;
  final EffectChannel<E> _effects = EffectChannel<E>();
  late final TaskRunner<A> _tasks = TaskRunner<A>(_fromTask);
  final List<void Function()> _disposers = [];
  bool _mounted = true;

  ValueListenable<S> get state => _cell;

  /// The receiving side of the effects, for the one consumer that shows them. Only the feature emits.
  Effects<E> get effects => _effects;

  /// Shared values, for the feature to read and write. Views read them with `context.shared`.
  @protected
  @nonVirtual
  SharedStore get shared => _shared;

  bool get hasRunningTasks => !_tasks.isIdle;

  @protected
  @nonVirtual
  S get uiState => _cell.value;

  @protected
  @nonVirtual
  set uiState(S next) {
    if (_mounted) _cell.set(next);
  }

  /// No custom queue: microtasks already run FIFO and one at a time, which makes ordering,
  /// re-entrant sends from a reducer, and sends during build safe without extra machinery.
  @nonVirtual
  void send(A action) => scheduleMicrotask(() => _process(action));

  void _process(A action) {
    if (!_mounted) return;
    final before = _cell.value;
    try {
      onReceive(action);
    } catch (_) {
      // Do not keep a half-written State, and do not forward the failed action to the parent.
      if (_mounted) _cell.set(before);
      rethrow;
    }
    if (_mounted) _upstream(action);
  }

  void _fromTask(A action) {
    _onTaskAction?.call(action);
    send(action);
  }

  /// Must be synchronous. An await here breaks the ordering guarantee; put waiting work in [run].
  @visibleForOverriding
  void onReceive(A action);

  @protected
  @nonVirtual
  void emit(E effect) {
    if (_mounted) _effects.emit(effect);
  }

  /// A running task with the same [id] is cancelled first (latest wins).
  /// "Drop while running" is not built in: the reducer can check State and skip [run].
  @protected
  @nonVirtual
  void run(Task<A> task, {Object? id}) {
    if (_mounted) _tasks.run(task, id: id);
  }

  @protected
  @nonVirtual
  void cancel(Object id) => _tasks.cancel(id);

  @protected
  @nonVirtual
  void combineWith<T>(ValueListenable<T> source, S Function(S state, T value) merge) {
    void listener() => uiState = merge(uiState, source.value);
    source.addListener(listener);
    _disposers.add(() => source.removeListener(listener));
    listener();
  }

  @protected
  void onDispose(void Function() cb) => _disposers.add(cb);

  @mustCallSuper
  void dispose() {
    if (!_mounted) return;
    _mounted = false;
    _tasks.dispose();
    for (final d in _disposers.reversed) {
      d();
    }
    _effects.dispose();
  }
}
