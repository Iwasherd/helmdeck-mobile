import 'dart:io';

import 'package:deck_mobile/src/event_cursor_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('persists only the highest applied sequence for each project', () async {
    final root = await Directory.systemTemp.createTemp('deck-event-cursors-');
    addTearDown(() => root.delete(recursive: true));
    final store = EventCursorStore(directoryProvider: () async => root);
    await store.load();

    await store.set('desktop-1', 'project-1', 4);
    await store.set('desktop-1', 'project-1', 2);
    await Future.wait([
      store.set('desktop-1', 'project-2', 5),
      store.set('desktop-1', 'project-2', 6),
      store.set('desktop-1', 'project-2', 7),
    ]);

    final restored = EventCursorStore(directoryProvider: () async => root);
    await restored.load();
    expect(restored.get('desktop-1', 'project-1'), 4);
    expect(restored.get('desktop-1', 'project-2'), 7);

    await restored.removeComputer('desktop-1');
    final removed = EventCursorStore(directoryProvider: () async => root);
    await removed.load();
    expect(removed.get('desktop-1', 'project-1'), 0);
    expect(removed.get('desktop-1', 'project-2'), 0);
  });
}
