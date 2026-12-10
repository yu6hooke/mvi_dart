import 'package:flutter_test/flutter_test.dart';
import 'package:mvi_dart/src/core/effect.dart';

void main() {
  test('effects emitted before a consumer listens are held, then each is handed out once, equal ones included', () {
    final channel = EffectChannel<String>()
      ..emit('same')
      ..emit('same');
    expect(channel.hasPending, isTrue);
    expect(channel.drain(), ['same', 'same']);
    expect(channel.drain(), isEmpty);
  });

  test('a second consumer fails an assert; another can listen once the first stops', () {
    final channel = EffectChannel<String>();
    var notified = 0;
    final stop = channel.listen(() => notified++);
    expect(() => channel.listen(() {}), throwsAssertionError);
    channel.emit('a');
    expect(notified, 1);
    stop();
    expect(() => channel.listen(() {}), returnsNormally);
  });

  test('after dispose, emit is ignored', () {
    final channel = EffectChannel<String>()..dispose();
    channel.emit('late');
    expect(channel.hasPending, isFalse);
  });
}
