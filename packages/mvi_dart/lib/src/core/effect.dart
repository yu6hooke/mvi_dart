import 'package:flutter/foundation.dart';

/// The receiving side of a feature's effects: the view, through `listenEffects`, or a test.
///
/// Effects are events, not State, so equal consecutive effects are not deduplicated. Effects emitted before a consumer
/// listens are kept until it drains them.
abstract interface class Effects<E> {
  bool get hasPending;

  /// Takes the pending effects. Each effect is handed out once.
  List<E> drain();

  /// Calls [onPending] after each new effect, and returns a function that stops listening.
  ///
  /// One consumer at a time: [drain] hands each effect to whoever takes it first, so a second consumer would silently
  /// miss effects. Listening while another consumer listens fails an assert.
  VoidCallback listen(VoidCallback onPending);
}

final class EffectChannel<E> implements Effects<E> {
  final List<E> _pending = [];
  VoidCallback? _consumer;
  bool _closed = false;

  @override
  bool get hasPending => _pending.isNotEmpty;

  void emit(E effect) {
    if (_closed) return;
    _pending.add(effect);
    _consumer?.call();
  }

  @override
  List<E> drain() {
    final out = List<E>.of(_pending);
    _pending.clear();
    return out;
  }

  @override
  VoidCallback listen(VoidCallback onPending) {
    assert(_consumer == null, 'This feature already has an effect consumer. Listen to its effects in one place.');
    _consumer = onPending;
    return () {
      if (identical(_consumer, onPending)) _consumer = null;
    };
  }

  void dispose() {
    _closed = true;
    _pending.clear();
    _consumer = null;
  }
}
