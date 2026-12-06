import 'dart:convert';
import 'dart:io';

import 'package:dialogue_studio/src/lan_sync.dart';
import 'package:dialogue_studio/src/project_data.dart';
import 'package:dialogue_studio/src/project_history.dart';
import 'package:dialogue_studio/src/project_store.dart';
import 'package:flutter_test/flutter_test.dart';

const _project = ProjectData(
  id: 'story',
  name: '跨场景作品',
  characters: [
    CharacterProfile(
      id: 'astronaut',
      name: '陈远',
      avatarText: '👩🏽‍🚀',
      colorValue: 0xFF123456,
      avatarTextColorValue: 0xFFABCDEF,
    ),
  ],
  scenes: [
    SceneData(id: 'first', title: '初遇', lines: [
      DialogueLine(
        id: 'first-chapter',
        type: DialogueLineType.dialogue,
        characterId: 'astronaut',
        text: '前往下一情节',
        chapterTitle: '出发',
        nextTarget: StoryTarget(sceneId: 'second', lineId: 'second-chapter'),
      ),
    ]),
    SceneData(id: 'second', title: '再会', lines: [
      DialogueLine(
        id: 'second-chapter',
        type: DialogueLineType.narration,
        text: '目标章节',
        chapterTitle: '抵达',
        previousTarget: StoryTarget(sceneId: 'first'),
      ),
      DialogueLine(id: 'ordinary', type: DialogueLineType.action, text: '动作'),
    ]),
  ],
);

void _expectStory(ProjectData restored) {
  final character = restored.characters.single;
  expect(character.avatarText, '👩🏽‍🚀');
  expect(character.avatarLabel, '👩🏽‍🚀');
  expect(character.colorValue, 0xFF123456);
  expect(character.avatarTextColorValue, 0xFFABCDEF);
  final next = restored.scenes.first.lines.single.nextTarget!;
  expect(next, const StoryTarget(sceneId: 'second', lineId: 'second-chapter'));
  expect(restored.hasStoryTarget(next), isTrue);
  expect(restored.storyTargetLabel(next), '再会 · 抵达');
  expect(restored.scenes.last.lines.first.previousTarget,
      const StoryTarget(sceneId: 'first'));
  // A line identity only resolves inside its configured scene and must be a chapter.
  expect(
      restored.hasStoryTarget(
          const StoryTarget(sceneId: 'first', lineId: 'second-chapter')),
      isFalse);
  expect(
      restored.hasStoryTarget(
          const StoryTarget(sceneId: 'second', lineId: 'ordinary')),
      isFalse);
}

void main() {
  late Directory directory;

  setUp(() async {
    directory =
        await Directory.systemTemp.createTemp('dialogue-story-persistence');
  });
  tearDown(() => directory.delete(recursive: true));

  test(
      'history restart and restoring to the project library preserve story data',
      () async {
    final history =
        JsonProjectHistoryStore(directoryProvider: () async => directory);
    await history.add(ProjectHistoryEntry(
        savedAt: DateTime.utc(2026, 11, 14), project: _project));
    final restarted =
        JsonProjectHistoryStore(directoryProvider: () async => directory);
    final snapshot = (await restarted.load()).single.project;
    expect(snapshot.toJson(), _project.toJson());
    _expectStory(snapshot);

    final library = JsonProjectStore(directoryProvider: () async => directory);
    await library.saveAndSelect(snapshot);
    final restored =
        await JsonProjectStore(directoryProvider: () async => directory).load();
    expect(restored.toJson(), _project.toJson());
    _expectStory(restored);
  });

  final malformedFields = <String, void Function(Map<String, dynamic>)>{
    'avatar font color': (project) =>
        (project['characters'] as List).first['avatarTextColorValue'] = 'white',
    'avatar font null': (project) =>
        (project['characters'] as List).first['avatarTextColorValue'] = null,
    'chapter type': (project) =>
        (project['scenes'] as List).first['lines'].first['chapterTitle'] = [],
    'chapter null': (project) =>
        (project['scenes'] as List).first['lines'].first['chapterTitle'] = null,
    'avatar null': (project) =>
        (project['characters'] as List).first['avatarText'] = null,
    'target line type': (project) => (project['scenes'] as List)
        .first['lines']
        .first['nextTarget'] = {'sceneId': 'second', 'lineId': 7},
    'empty target scene': (project) => (project['scenes'] as List)
        .first['lines']
        .first['nextTarget'] = {'sceneId': ''},
    'empty target chapter': (project) => (project['scenes'] as List)
        .first['lines']
        .first['nextTarget'] = {'sceneId': 'second', 'lineId': ''},
  };
  for (final field in malformedFields.entries) {
    test('history rejects malformed ${field.key} and retains the original file',
        () async {
      final project = _project.toJson();
      field.value(project);
      final original = jsonEncode([
        {'savedAt': DateTime.utc(2026).toIso8601String(), 'project': project}
      ]);
      final file = File(
          '${directory.path}${Platform.pathSeparator}dialogue_project_history.json');
      await file.writeAsString(original);
      final history =
          JsonProjectHistoryStore(directoryProvider: () async => directory);

      await expectLater(history.load(), throwsFormatException);
      await expectLater(
          history.add(ProjectHistoryEntry(
              savedAt: DateTime.utc(2026, 11), project: _project)),
          throwsFormatException);
      expect(await file.readAsString(), original);
    });
  }

  test('local HTTP read and write retain emoji colors and chapter identities',
      () async {
    var stored = _project;
    final host = LocalSyncHost(
        port: 0,
        readProject: () async => stored,
        writeProject: (project) async => stored = project);
    await host.start();
    addTearDown(host.close);
    final client =
        LocalSyncClient('127.0.0.1:${host.boundPort}', host.connectionCode);
    final read = await client.readProject();
    _expectStory(read.project);
    final saved = await client.writeProject(read.project.copyWith(name: '继续创作'),
        baseRevision: read.revision);
    _expectStory(saved);
    expect(saved.name, '继续创作');
    expect(saved.serverRevision, 1);
    expect(stored.toJson(), saved.toJson());
    _expectStory((await client.readProject()).project);
  });

  test('local HTTP replacement keeps a recoverable history snapshot', () async {
    var stored = _project;
    final history =
        JsonProjectHistoryStore(directoryProvider: () async => directory);
    final host = LocalSyncHost(
      port: 0,
      readProject: () async => stored,
      writeProject: (project) async => stored = project,
      replaceProject: (project, expected) async {
        await history.add(ProjectHistoryEntry(
            savedAt: DateTime.utc(2026, 11, 14), project: expected));
        stored = project;
      },
    );
    await host.start();
    addTearDown(host.close);
    final client =
        LocalSyncClient('127.0.0.1:${host.boundPort}', host.connectionCode);
    final replacement = ProjectData(
        id: 'other-project',
        name: '另一作品',
        characters: _project.characters,
        scenes: _project.scenes);

    final saved = await client.replaceProject(replacement,
        baseRevision: 0, baseProjectId: _project.id);
    expect(saved.id, replacement.id);
    _expectStory(saved);
    final recovered =
        (await JsonProjectHistoryStore(directoryProvider: () async => directory)
                .load())
            .single
            .project;
    expect(recovered.toJson(), _project.toJson());
    _expectStory(recovered);
  });

  for (final field in malformedFields.entries) {
    test('local HTTP rejects malformed ${field.key} without writing data',
        () async {
      var writes = 0;
      final host = LocalSyncHost(
          port: 0,
          readProject: () async => _project,
          writeProject: (_) async => writes++);
      await host.start();
      addTearDown(host.close);
      final http = HttpClient();
      addTearDown(() => http.close(force: true));
      final project = _project.toJson();
      field.value(project);
      final request = await http
          .putUrl(Uri.parse('http://127.0.0.1:${host.boundPort}/api/state'));
      request.headers.set(
          HttpHeaders.authorizationHeader, 'Bearer ${host.connectionCode}');
      request.headers.contentType = ContentType.json;
      request.add(
          utf8.encode(jsonEncode({'baseRevision': 0, 'project': project})));
      final response = await request.close();

      expect(response.statusCode, HttpStatus.badRequest);
      await response.drain<void>();
      expect(writes, 0);
    });
  }
}
