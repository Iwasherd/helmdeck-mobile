import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:test/test.dart';

void main() {
  test('accepts increasing sequence numbers', () {
    final window = RemoteReplayWindow();

    expect(window.accept(1), isTrue);
    expect(window.accept(2), isTrue);
    expect(window.accept(3), isTrue);
  });

  test('accepts out-of-order numbers inside the window once', () {
    final window = RemoteReplayWindow();

    expect(window.accept(5), isTrue);
    expect(window.accept(2), isTrue);
    expect(window.accept(4), isTrue);
    expect(window.accept(2), isFalse);
    expect(window.accept(5), isFalse);
  });

  test('rejects duplicates', () {
    final window = RemoteReplayWindow();

    expect(window.accept(7), isTrue);
    expect(window.accept(7), isFalse);
  });

  test('rejects numbers at or below max minus window size', () {
    final window = RemoteReplayWindow(size: 10);

    expect(window.accept(20), isTrue);
    expect(window.accept(10), isFalse);
    expect(window.accept(5), isFalse);
    expect(window.accept(11), isTrue);
  });

  test('default window size is 1024', () {
    final window = RemoteReplayWindow();

    expect(window.accept(2000), isTrue);
    expect(window.accept(976), isFalse);
    expect(window.accept(977), isTrue);
  });

  test('rejects zero, negative and non-integer values', () {
    final window = RemoteReplayWindow();

    expect(window.accept(0), isFalse);
    expect(window.accept(-1), isFalse);
    expect(window.accept(1.5), isFalse);
    expect(window.accept('1'), isFalse);
    expect(window.accept(null), isFalse);
    expect(window.accept(1), isTrue);
  });

  test('prunes old entries without accepting them again', () {
    final window = RemoteReplayWindow(size: 4);

    for (var seq = 1; seq <= 20; seq += 1) {
      expect(window.accept(seq), isTrue);
    }
    for (var seq = 1; seq <= 20; seq += 1) {
      expect(window.accept(seq), isFalse);
    }
  });
}
