import 'dart:io';

import 'package:dialogue_studio/src/project_data.dart';
import 'package:dialogue_studio/src/project_history.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('stores and reloads dated project snapshots newest first', () async {
    final directory =
        await Directory.systemTemp.createTemp('dialogue-history-test');
    addTearDown(() => directory.delete(recursive: true));
    final store =
        JsonProjectHistoryStore(directoryProvider: () async => directory);
    final older = ProjectHistoryEntry(
      savedAt: DateTime.utc(2026, 1, 1),
      project: ProjectData.demo(),
    );
    final newer = ProjectHistoryEntry(
      savedAt: DateTime.utc(2026, 1, 2),
      project: ProjectData.demo().copyWith(name: '更新后的项目'),
    );

    await Future.wait([store.add(older), store.add(newer)]);

    final entries = await store.load();
    expect(entries.map((entry) => entry.project.name), ['更新后的项目', '示例项目']);
    expect(entries.last.savedAt, older.savedAt);
  });

  test('serializes concurrent writes from separate store instances', () async {
    final directory =
        await Directory.systemTemp.createTemp('dialogue-history-writers');
    addTearDown(() => directory.delete(recursive: true));
    final firstStore =
        JsonProjectHistoryStore(directoryProvider: () async => directory);
    final secondStore =
        JsonProjectHistoryStore(directoryProvider: () async => directory);

    await Future.wait([
      firstStore.add(ProjectHistoryEntry(
        savedAt: DateTime.utc(2026, 1, 1),
        project: ProjectData.demo().copyWith(name: '第一份快照'),
      )),
      secondStore.add(ProjectHistoryEntry(
        savedAt: DateTime.utc(2026, 1, 2),
        project: ProjectData.demo().copyWith(name: '第二份快照'),
      )),
    ]);

    expect((await firstStore.load()).map((entry) => entry.project.name),
        containsAll(['第一份快照', '第二份快照']));
  });

  test('reports invalid history data instead of treating it as empty',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('dialogue-history-invalid');
    addTearDown(() => directory.delete(recursive: true));
    final store =
        JsonProjectHistoryStore(directoryProvider: () async => directory);
    await File('${directory.path}${Platform.pathSeparator}'
            'dialogue_project_history.json')
        .writeAsString('{invalid');

    await expectLater(store.load(), throwsFormatException);
  });

  test('does not overwrite a history list containing invalid entries',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('dialogue-history-invalid-entry');
    addTearDown(() => directory.delete(recursive: true));
    final store =
        JsonProjectHistoryStore(directoryProvider: () async => directory);
    final file = File('${directory.path}${Platform.pathSeparator}'
        'dialogue_project_history.json');
    const original = '["invalid history entry"]';
    await file.writeAsString(original);

    await expectLater(
      store.add(ProjectHistoryEntry(
          savedAt: DateTime.utc(2026), project: ProjectData.demo())),
      throwsFormatException,
    );
    expect(await file.readAsString(), original);
  });
}
