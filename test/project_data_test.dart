import 'package:dialogue_studio/src/project_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ProjectData', () {
    test('old characters use the first visible name character by default', () {
      final character =
          CharacterProfile.fromJson({'id': 'old', 'name': '👩🏽‍🚀 周'});

      expect(character.avatarText, isEmpty);
      expect(character.avatarLabel, '👩🏽‍🚀');
      expect(character.avatarTextColorValue, 0xFFFFFFFF);
      expect(const CharacterProfile(id: 'empty', name: '  ').avatarLabel, '?');
    });

    test('custom avatars use one complete visible character and keep colors',
        () {
      final character = CharacterProfile.fromJson({
        'id': 'custom',
        'name': '陈远',
        'avatarText': '  👨‍👩‍👧‍👦两个字  ',
        'colorValue': 0xFF112233,
        'avatarTextColorValue': 0xFFABCDEF,
      });
      final restored = CharacterProfile.fromJson(character.toJson());

      expect(restored.avatarText, '👨‍👩‍👧‍👦');
      expect(restored.avatarLabel, '👨‍👩‍👧‍👦');
      expect(restored.colorValue, 0xFF112233);
      expect(restored.avatarTextColorValue, 0xFFABCDEF);
    });

    test(
        'round-trips chapters and cross-scene story links without losing them on edit',
        () {
      const previous = StoryTarget(sceneId: 'before');
      const next = StoryTarget(sceneId: 'after', lineId: 'chapter-2');
      const line = DialogueLine(
        id: 'line',
        type: DialogueLineType.narration,
        text: '剧情开始',
        chapterTitle: '第一小节',
        previousTarget: previous,
        nextTarget: next,
      );
      final restored =
          DialogueLine.fromJson(line.toJson()).copyWith(text: '改写对白');

      expect(restored.chapterTitle, '第一小节');
      expect(restored.previousTarget?.toJson(), previous.toJson());
      expect(restored.nextTarget?.toJson(), next.toJson());
      expect(
          restored.copyWith(clearPreviousTarget: true).previousTarget, isNull);
      expect(restored.copyWith(clearNextTarget: true).nextTarget, isNull);
      expect(restored.copyWith(clearPreviousTarget: true).nextTarget?.sceneId,
          'after');
      final legacy = DialogueLine.fromJson({'id': 'old', 'type': 'dialogue'});
      expect(legacy.chapterTitle, isEmpty);
      expect(legacy.previousTarget, isNull);
      expect(legacy.nextTarget, isNull);
    });

    test('only existing scenes and chapter anchors resolve as story targets',
        () {
      final project = _storyProject();

      expect(
          project.hasStoryTarget(const StoryTarget(sceneId: 'after')), isTrue);
      expect(
          project.hasStoryTarget(
              const StoryTarget(sceneId: 'after', lineId: 'chapter-2')),
          isTrue);
      expect(project.hasStoryTarget(const StoryTarget(sceneId: 'missing')),
          isFalse);
      expect(
          project.hasStoryTarget(
              const StoryTarget(sceneId: 'after', lineId: 'missing')),
          isFalse);
      expect(
          project.hasStoryTarget(
              const StoryTarget(sceneId: 'before', lineId: 'ordinary-line')),
          isFalse);
    });

    test('exports chapter headings and readable cross-scene navigation', () {
      final project = _storyProject();
      final markdown = exportSceneAsMarkdown(project, project.scenes.first);
      final plain = exportSceneAsPlainText(project, project.scenes.first);

      expect(markdown, contains('## 初遇'));
      expect(markdown, contains('下一情节：第二场景 · 后续小节'));
      expect(plain, contains('【小章节】初遇'));
      expect(plain, contains('下一情节：第二场景 · 后续小节'));
      final deletedTarget = project.copyWith(scenes: [project.scenes.first]);
      expect(exportSceneAsPlainText(deletedTarget, deletedTarget.scenes.first),
          contains('下一情节：目标已删除'));
    });

    test('round-trips characters, scenes, and ordered dialogue lines', () {
      final project = ProjectData.demo();

      final restored = ProjectData.fromJson(project.toJson());

      expect(restored.name, project.name);
      expect(restored.characters.map((character) => character.name),
          project.characters.map((character) => character.name));
      expect(restored.scenes.single.lines.map((line) => line.text),
          project.scenes.single.lines.map((line) => line.text));
      expect(
          restored.scenes.single.lines.first.type, DialogueLineType.narration);
      expect(restored.serverRevision, 0);
    });

    test('exports a scene with speaker, dialogue, and narration labels', () {
      final project = ProjectData.demo();

      final output = exportSceneAsMarkdown(project, project.scenes.single);

      expect(output, contains('# ${project.scenes.single.title}'));
      expect(output, contains('**${project.characters.first.name}**'));
      expect(output, contains('> 旁白：'));
    });

    test('exports a scene as readable plain text', () {
      final project = ProjectData.demo();

      final output = exportSceneAsPlainText(project, project.scenes.single);

      expect(output, startsWith(project.scenes.single.title));
      expect(output, contains('周宁（压低声音）：你看，这里还少一把椅子。'));
      expect(output, contains('旁白：阳光透过阅览室的窗户'));
      expect(output, contains('【动作】陈远推开储物间的门。'));
    });

    test('preserves the server revision when updating project content', () {
      final project = ProjectData.demo().copyWith(serverRevision: 7);

      final updated =
          project.copyWith(name: '更新后的标题', revision: project.revision + 1);

      expect(updated.name, '更新后的标题');
      expect(updated.serverRevision, 7);
    });

    test('round-trips the local revision last synchronized to the host', () {
      final project =
          ProjectData.demo().copyWith(revision: 4, syncedRevision: 3);

      final restored = ProjectData.fromJson(project.toJson());

      expect(restored.revision, 4);
      expect(restored.syncedRevision, 3);
    });
  });
}

ProjectData _storyProject() => const ProjectData(
      id: 'story',
      name: '故事',
      characters: [],
      scenes: [
        SceneData(id: 'before', title: '第一场景', lines: [
          DialogueLine(
            id: 'start',
            type: DialogueLineType.narration,
            text: '初遇对白',
            chapterTitle: '初遇',
            nextTarget: StoryTarget(sceneId: 'after', lineId: 'chapter-2'),
          ),
          DialogueLine(id: 'ordinary-line', type: DialogueLineType.action),
        ]),
        SceneData(id: 'after', title: '第二场景', lines: [
          DialogueLine(
              id: 'chapter-2',
              type: DialogueLineType.narration,
              chapterTitle: '后续小节'),
        ]),
      ],
    );
