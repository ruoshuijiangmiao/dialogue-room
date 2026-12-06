import 'dart:convert';
import 'dart:io';

import 'package:dialogue_studio/src/project_data.dart';
import 'package:dialogue_studio/src/project_store.dart';
import 'package:flutter_test/flutter_test.dart';

ProjectData _project(String id, {String? text}) => ProjectData(
      id: id,
      name: '$id 项目',
      characters: [CharacterProfile(id: '$id-character', name: '$id 角色')],
      scenes: [
        SceneData(
          id: '$id-scene',
          title: '$id 场景',
          characterIds: ['$id-character'],
          lines: [
            DialogueLine(
              id: '$id-line',
              type: DialogueLineType.dialogue,
              characterId: '$id-character',
              text: text ?? '$id 的对白',
            ),
          ],
        ),
      ],
    );

Map<String, Object?> _library({
  Object? schemaVersion = 1,
  Object? activeProjectId = 'saved',
  Object? projects,
}) =>
    {
      'schemaVersion': schemaVersion,
      'activeProjectId': activeProjectId,
      'projects': projects ?? [_project('saved').toJson()],
    };

void main() {
  late Directory directory;
  late JsonProjectStore store;
  late File libraryFile;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('dialogue-project-store');
    store = JsonProjectStore(directoryProvider: () async => directory);
    libraryFile = File('${directory.path}${Platform.pathSeparator}'
        'dialogue_studio_projects.json');
  });

  tearDown(() => directory.delete(recursive: true));

  test('migrates the existing project without altering the original file',
      () async {
    final project = _project('existing');
    final legacy = File('${directory.path}${Platform.pathSeparator}'
        'dialogue_studio.json');
    final original =
        const JsonEncoder.withIndent('  ').convert(project.toJson());
    await legacy.writeAsString(original);

    expect((await store.load()).toJson(), project.toJson());
    expect((await store.listProjects()).map((entry) => entry.id), ['existing']);
    expect(await libraryFile.exists(), isTrue);
    expect(await legacy.readAsString(), original);

    // Once migrated, the collection is the source of truth.
    await legacy.writeAsString(jsonEncode(_project('outdated').toJson()));
    expect((await store.load()).id, 'existing');
  });

  test('starts with the demo when there is no previous project', () async {
    expect((await store.load()).toJson(), ProjectData.demo().toJson());
    expect(await store.listProjects(), hasLength(1));
  });

  test('creates an empty project and trims its name', () async {
    final original = await store.load();
    final created = await store.createProject('  第二个作品  ');

    expect(created.name, '第二个作品');
    expect(created.id, isNot(original.id));
    expect(created.characters, isEmpty);
    expect(created.scenes, isEmpty);
    expect(created.revision, 0);
    expect(created.serverRevision, 0);
    expect(created.syncedRevision, 0);
    expect((await store.load()).id, created.id);
    expect((await store.listProjects()).map((entry) => entry.id),
        [original.id, created.id]);
  });

  test('rejects invalid project names without changing the library', () async {
    await store.load();
    final original = await libraryFile.readAsString();

    for (final name in ['', ' \n\t ', List.filled(81, '字').join()]) {
      await expectLater(store.createProject(name), throwsArgumentError);
      expect(await libraryFile.readAsString(), original);
    }
    final unicodeName = List.filled(80, '🌸').join();
    expect((await store.createProject(unicodeName)).name, unicodeName);
  });

  test('reopens the last selected project in a new store instance', () async {
    final first = await store.load();
    final second = await store.createProject('第二个项目');
    await store.selectProject(first.id);

    final restarted =
        JsonProjectStore(directoryProvider: () async => directory);
    expect((await restarted.load()).id, first.id);
    await restarted.selectProject(second.id);
    expect((await store.load()).id, second.id);
  });

  test('keeps characters scenes and dialogue independent between projects',
      () async {
    final first = _project('first');
    final second = _project('second');
    await store.saveAndSelect(first);
    await store.saveAndSelect(second);
    final updatedFirst = _project('first', text: '只属于第一个项目的新对白');

    await store.save(updatedFirst);

    expect((await store.load()).toJson(), second.toJson());
    expect(
        (await store.selectProject(first.id)).toJson(), updatedFirst.toJson());
    expect((await store.selectProject(second.id)).toJson(), second.toJson());
  });

  test('saving a new or inactive project preserves the active selection',
      () async {
    final active = await store.load();
    final imported = _project('imported');
    await store.save(imported);
    expect((await store.load()).id, active.id);

    await store.save(imported.copyWith(name: '导入后的修改'));
    expect((await store.load()).id, active.id);
    expect(
        (await store.listProjects())
            .singleWhere((entry) => entry.id == imported.id)
            .name,
        '导入后的修改');
  });

  test('saving and selecting imports or restores only the matching project',
      () async {
    final original = await store.load();
    final imported = _project('imported');
    await store.saveAndSelect(imported);
    expect((await store.load()).toJson(), imported.toJson());
    final restored = imported.copyWith(name: '恢复后的项目');
    await store.saveAndSelect(restored);

    final projects = await store.listProjects();
    expect(projects, hasLength(2));
    expect(projects.first.toJson(), original.toJson());
    expect(projects.last.toJson(), restored.toJson());
    expect((await store.load()).name, restored.name);
  });

  test('persists custom avatar chapter and cross-scene targets after restart',
      () async {
    const project = ProjectData(id: 'story', name: '章节作品', characters: [
      CharacterProfile(
          id: 'person',
          name: '陈远',
          avatarText: '远',
          colorValue: 0xFF123456,
          avatarTextColorValue: 0xFFABCDEF),
    ], scenes: [
      SceneData(id: 'one', title: '第一场', lines: [
        DialogueLine(
            id: 'line-one',
            type: DialogueLineType.dialogue,
            characterId: 'person',
            text: '你好',
            chapterTitle: '初遇',
            nextTarget: StoryTarget(sceneId: 'two', lineId: 'line-two')),
      ]),
      SceneData(id: 'two', title: '第二场', lines: [
        DialogueLine(
            id: 'line-two',
            type: DialogueLineType.narration,
            chapterTitle: '再会',
            previousTarget: StoryTarget(sceneId: 'one')),
      ]),
    ]);
    await store.saveAndSelect(project);
    final restarted =
        JsonProjectStore(directoryProvider: () async => directory);

    expect((await restarted.load()).toJson(), project.toJson());
  });

  test('loads legacy data without optional avatar or chapter fields', () async {
    final project = _project('saved').toJson();
    for (final character in project['characters'] as List) {
      (character as Map).remove('avatarText');
      character.remove('avatarTextColorValue');
    }
    for (final scene in project['scenes'] as List) {
      for (final line in (scene as Map)['lines'] as List) {
        (line as Map).remove('chapterTitle');
        line.remove('previousTarget');
        line.remove('nextTarget');
      }
    }
    await libraryFile.writeAsString(jsonEncode(_library(projects: [project])));

    final loaded = await store.load();
    expect(loaded.characters.single.avatarText, isEmpty);
    expect(loaded.scenes.single.lines.single.nextTarget, isNull);
  });

  final invalidNewFields = <String, void Function(Map<String, dynamic>)>{
    'avatar text': (project) =>
        (project['characters'] as List).first['avatarText'] = 7,
    'avatar font color': (project) => (project['characters'] as List)
        .first['avatarTextColorValue'] = '#FFFFFF',
    'chapter title': (project) =>
        (project['scenes'] as List).first['lines'].first['chapterTitle'] = [],
    'story target object': (project) =>
        (project['scenes'] as List).first['lines'].first['nextTarget'] = 'two',
    'story target scene': (project) => (project['scenes'] as List)
        .first['lines']
        .first['nextTarget'] = {'sceneId': 7},
    'empty story target scene': (project) => (project['scenes'] as List)
        .first['lines']
        .first['nextTarget'] = {'sceneId': ''},
    'story target chapter': (project) => (project['scenes'] as List)
        .first['lines']
        .first['previousTarget'] = {'sceneId': 'scene', 'lineId': 7},
    'empty story target chapter': (project) => (project['scenes'] as List)
        .first['lines']
        .first['nextTarget'] = {'sceneId': 'scene', 'lineId': ''},
  };
  for (final field in invalidNewFields.entries) {
    test('rejects invalid ${field.key} without rewriting the library',
        () async {
      final project = _project('saved').toJson();
      field.value(project);
      final original = jsonEncode(_library(projects: [project]));
      await libraryFile.writeAsString(original);

      await expectLater(store.load(), throwsFormatException);
      await expectLater(
          store.save(_project('replacement')), throwsFormatException);
      expect(await libraryFile.readAsString(), original);
    });
  }

  test('serializes concurrent mutations from separate store instances',
      () async {
    final original = await store.load();
    final secondStore =
        JsonProjectStore(directoryProvider: () async => directory);
    final created = await Future.wait([
      for (var index = 0; index < 12; index++)
        (index.isEven ? store : secondStore).createProject('项目 $index'),
    ]);
    expect(created.map((entry) => entry.id).toSet(), hasLength(12));

    final imported = _project('concurrent-import');
    await Future.wait([
      store.save(imported),
      secondStore.save(original.copyWith(name: '原项目已更新')),
    ]);

    final projects = await store.listProjects();
    expect(projects, hasLength(14));
    expect(
        projects.map((entry) => entry.id),
        containsAll(
            [original.id, imported.id, ...created.map((entry) => entry.id)]));
    expect(projects.singleWhere((entry) => entry.id == original.id).name,
        '原项目已更新');
    expect(created.map((entry) => entry.id), contains((await store.load()).id));
  });

  test('a failed selection leaves the active project and data unchanged',
      () async {
    final active = await store.load();
    final original = await libraryFile.readAsString();

    await expectLater(store.selectProject('does-not-exist'), throwsStateError);

    expect(await libraryFile.readAsString(), original);
    expect((await store.load()).id, active.id);
    // A failed operation must not poison subsequent queued operations.
    expect((await store.createProject('后续项目')).name, '后续项目');
  });

  final invalidLibraries = <String, Object?>{
    'non-object root': [],
    'unsupported schema': _library(schemaVersion: 2),
    'missing active project': _library(activeProjectId: 'missing'),
    'non-string active identity': _library(activeProjectId: 4),
    'empty project list': _library(projects: []),
    'non-list project collection': _library(projects: {}),
    'non-object project': _library(projects: ['invalid project']),
    'duplicate project identity': _library(projects: [
      _project('saved').toJson(),
      _project('saved').toJson(),
    ]),
    'missing project fields': _library(projects: [
      {'id': 'saved', 'name': '项目'},
    ]),
    'invalid nested character': _library(projects: [
      _project('saved').toJson()..['characters'] = [null],
    ]),
    'missing nested character identity': _library(projects: [
      _project('saved').toJson()..['characters'] = [<String, Object?>{}],
    ]),
    'invalid scene character identities': _library(projects: [
      _project('saved').toJson()
        ..['scenes'] = [
          {
            'id': 'scene',
            'title': '场景',
            'characterIds': [7],
            'lines': []
          },
        ],
    ]),
    'invalid nested dialogue': _library(projects: [
      _project('saved').toJson()
        ..['scenes'] = [
          {
            'id': 'scene',
            'title': '场景',
            'lines': ['invalid line']
          },
        ],
    ]),
    'unknown dialogue type': _library(projects: [
      _project('saved').toJson()
        ..['scenes'] = [
          {
            'id': 'scene',
            'title': '场景',
            'lines': [
              {'id': 'line', 'type': 'unknown', 'text': '不能静默变为对白'},
            ]
          },
        ],
    ]),
  };

  for (final entry in invalidLibraries.entries) {
    test('does not overwrite a library with ${entry.key}', () async {
      final original = jsonEncode(entry.value);
      await libraryFile.writeAsString(original);

      await expectLater(store.load(), throwsFormatException);
      await expectLater(store.listProjects(), throwsFormatException);
      await expectLater(store.save(_project('new')), throwsFormatException);
      await expectLater(
          store.saveAndSelect(_project('new')), throwsFormatException);
      await expectLater(store.createProject('新项目'), throwsFormatException);
      await expectLater(store.selectProject('saved'), throwsFormatException);

      expect(await libraryFile.readAsString(), original);
    });
  }

  test('reports malformed JSON without replacing the saved data', () async {
    const original = '{invalid';
    await libraryFile.writeAsString(original);
    await expectLater(store.load(), throwsFormatException);
    await expectLater(store.save(_project('new')), throwsFormatException);
    expect(await libraryFile.readAsString(), original);
  });

  test('does not migrate or overwrite invalid legacy data', () async {
    final legacy = File('${directory.path}${Platform.pathSeparator}'
        'dialogue_studio.json');
    const original = '{"name":"缺少身份与内容的项目"}';
    await legacy.writeAsString(original);

    await expectLater(store.load(), throwsFormatException);
    await expectLater(store.createProject('新项目'), throwsFormatException);

    expect(await legacy.readAsString(), original);
    expect(await libraryFile.exists(), isFalse);
  });
}
