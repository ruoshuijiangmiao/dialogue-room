import 'package:dialogue_studio/src/project_data.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_screen_test.dart' as helpers;

const _initial = ProjectData(
  id: 'navigation-project',
  name: '操作菜单测试项目',
  revision: 4,
  characters: [
    CharacterProfile(id: 'current-character', name: '当前人物'),
    CharacterProfile(id: 'target-character', name: '目标人物', role: '需要编辑的身份'),
  ],
  scenes: [
    SceneData(
      id: 'current-scene',
      title: '当前场景',
      characterIds: ['current-character', 'target-character'],
      lines: [
        DialogueLine(
          id: 'current-line',
          type: DialogueLineType.dialogue,
          characterId: 'current-character',
          text: '当前场景中的对白',
        ),
        DialogueLine(
          id: 'target-line-in-current',
          type: DialogueLineType.dialogue,
          characterId: 'target-character',
          text: '删除人物后也要保留这句对白',
        ),
      ],
    ),
    SceneData(
      id: 'target-scene',
      title: '目标场景',
      characterIds: ['target-character'],
      lines: [
        DialogueLine(
          id: 'target-line',
          type: DialogueLineType.dialogue,
          characterId: 'target-character',
          text: '目标场景中的对白',
        ),
      ],
    ),
  ],
);

Future<void> _mount(
  WidgetTester tester,
  helpers.MemoryProjectRepository repository,
  TargetPlatform platform,
) async {
  tester.view.physicalSize = platform == TargetPlatform.android
      ? const Size(390, 844)
      : const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(helpers.testApp(repository));
  await tester.pumpAndSettle();
}

Future<void> _openItemMenu(
  WidgetTester tester,
  TargetPlatform platform, {
  required String kind,
  required String id,
}) async {
  if (platform == TargetPlatform.android) {
    await tester.tap(find.byTooltip('打开导航'));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.text(kind == 'scene' ? '场景' : '人物').first);
  await tester.pumpAndSettle();
  final item = find.byKey(ValueKey('$kind-item:$id'));
  await tester.ensureVisible(item);
  if (platform == TargetPlatform.android) {
    await tester.longPress(item);
  } else {
    final gesture = await tester.startGesture(
      tester.getCenter(item),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.up();
  }
  await tester.pumpAndSettle();
  expect(find.text('编辑'), findsOneWidget);
  expect(find.text('删除'), findsOneWidget);
}

Future<void> _chooseAction(WidgetTester tester, String action) async {
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
}

Finder _dialogFirstInput() => find
    .descendant(of: find.byType(AlertDialog), matching: find.byType(TextField))
    .first;

void main() {
  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    final gestureName =
        platform == TargetPlatform.android ? 'long press' : 'right click';

    testWidgets(
        '$gestureName menu can be dismissed without selecting or editing',
        (tester) async {
      final repository = helpers.MemoryProjectRepository(_initial);
      await _mount(tester, repository, platform);
      await _openItemMenu(tester, platform, kind: 'scene', id: 'target-scene');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('编辑'), findsNothing);
      expect(find.text('删除'), findsNothing);
      expect(repository.project.toJson(), _initial.toJson());
      expect(find.text('当前场景中的对白'), findsOneWidget);
      expect(find.text('目标场景中的对白'), findsNothing);
    }, variant: TargetPlatformVariant.only(platform));

    testWidgets(
        '$gestureName edits the targeted scene without changing another scene',
        (tester) async {
      final repository = helpers.MemoryProjectRepository(_initial);
      await _mount(tester, repository, platform);
      await _openItemMenu(tester, platform, kind: 'scene', id: 'target-scene');
      await _chooseAction(tester, '编辑');
      expect(find.text('场景信息'), findsOneWidget);
      expect(tester.widget<TextField>(_dialogFirstInput()).controller!.text,
          '目标场景');
      await tester.enterText(_dialogFirstInput(), '修改后的目标场景');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final saved = repository.project;
      expect(saved.scenes.first.toJson(), _initial.scenes.first.toJson());
      expect(saved.scenes.last.title, '修改后的目标场景');
      expect(saved.scenes.last.lines.single.toJson(),
          _initial.scenes.last.lines.single.toJson());
      expect(saved.revision, greaterThan(_initial.revision));
    }, variant: TargetPlatformVariant.only(platform));

    testWidgets(
        '$gestureName deletes only the targeted scene after confirmation',
        (tester) async {
      final repository = helpers.MemoryProjectRepository(_initial);
      await _mount(tester, repository, platform);
      await _openItemMenu(tester, platform, kind: 'scene', id: 'target-scene');
      await _chooseAction(tester, '删除');
      expect(find.text('删除场景？'), findsOneWidget);
      expect(repository.project.toJson(), _initial.toJson());
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(repository.project.toJson(), _initial.toJson());

      await _openItemMenu(tester, platform, kind: 'scene', id: 'target-scene');
      await _chooseAction(tester, '删除');
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();

      expect(repository.project.scenes.single.toJson(),
          _initial.scenes.first.toJson());
      expect(
          repository.project.characters
              .map((character) => character.toJson())
              .toList(),
          _initial.characters.map((character) => character.toJson()).toList());
      expect(repository.project.revision, greaterThan(_initial.revision));
      expect(find.text('当前场景中的对白'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(platform));

    testWidgets(
        '$gestureName edits the targeted character without replacing the selected character',
        (tester) async {
      final repository = helpers.MemoryProjectRepository(_initial);
      await _mount(tester, repository, platform);
      await _openItemMenu(tester, platform,
          kind: 'character', id: 'target-character');
      await _chooseAction(tester, '编辑');
      expect(find.text('编辑人物'), findsOneWidget);
      expect(tester.widget<TextField>(_dialogFirstInput()).controller!.text,
          '目标人物');
      await tester.enterText(_dialogFirstInput(), '改名后的目标人物');
      await tester.tap(find.text('保存人物'));
      await tester.pumpAndSettle();

      expect(repository.project.characters.first.toJson(),
          _initial.characters.first.toJson());
      expect(repository.project.characters.last.name, '改名后的目标人物');
      expect(repository.project.characters.last.role, '需要编辑的身份');
      expect(repository.project.scenes.map((scene) => scene.toJson()).toList(),
          _initial.scenes.map((scene) => scene.toJson()).toList());
      expect(repository.project.revision, greaterThan(_initial.revision));
    }, variant: TargetPlatformVariant.only(platform));

    testWidgets(
        '$gestureName deletes the targeted character while preserving dialogue',
        (tester) async {
      final repository = helpers.MemoryProjectRepository(_initial);
      await _mount(tester, repository, platform);
      await _openItemMenu(tester, platform,
          kind: 'character', id: 'target-character');
      await _chooseAction(tester, '删除');
      expect(find.text('删除人物？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(repository.project.toJson(), _initial.toJson());

      await _openItemMenu(tester, platform,
          kind: 'character', id: 'target-character');
      await _chooseAction(tester, '删除');
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();

      final saved = repository.project;
      expect(
          saved.characters.single.toJson(), _initial.characters.first.toJson());
      expect(saved.scenes.first.lines.first.characterId, 'current-character');
      expect(saved.scenes.first.lines.last.characterId, isNull);
      expect(saved.scenes.last.lines.single.characterId, isNull);
      expect(
          saved.scenes
              .expand((scene) => scene.lines)
              .map((line) => line.text)
              .toList(),
          _initial.scenes
              .expand((scene) => scene.lines)
              .map((line) => line.text)
              .toList());
      expect(
          saved.scenes.every(
              (scene) => !scene.characterIds.contains('target-character')),
          isTrue);
      expect(saved.revision, greaterThan(_initial.revision));
    }, variant: TargetPlatformVariant.only(platform));

    testWidgets(
        '$gestureName deleting the current and final scene leaves a usable empty project',
        (tester) async {
      final repository = helpers.MemoryProjectRepository(_initial);
      await _mount(tester, repository, platform);
      await _openItemMenu(tester, platform, kind: 'scene', id: 'current-scene');
      await _chooseAction(tester, '删除');
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(repository.project.scenes.single.id, 'target-scene');
      expect(find.text('目标场景中的对白'), findsOneWidget);
      expect(find.text('当前场景中的对白'), findsNothing);

      await _openItemMenu(tester, platform, kind: 'scene', id: 'target-scene');
      await _chooseAction(tester, '删除');
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(repository.project.scenes, isEmpty);
      expect(repository.project.characters, hasLength(2));
      expect(find.text('先建一个场景，再开始写对白'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(platform));

    testWidgets(
        '$gestureName deleting another character keeps the current speaker',
        (tester) async {
      final project = _initial.copyWith(
        characters: [
          const CharacterProfile(id: 'first-character', name: '第一人物'),
          ..._initial.characters,
        ],
        scenes: [
          _initial.scenes.first.copyWith(characterIds: [
            'first-character',
            ..._initial.scenes.first.characterIds,
          ]),
          _initial.scenes.last,
        ],
      );
      final repository = helpers.MemoryProjectRepository(project);
      await _mount(tester, repository, platform);
      if (platform == TargetPlatform.android) {
        await tester.tap(find.byTooltip('打开导航'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('人物').first);
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('character-item:current-character')));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<DropdownButton<String>>(
                  find.byType(DropdownButton<String>).first)
              .value,
          'current-character');
      await _openItemMenu(tester, platform,
          kind: 'character', id: 'target-character');
      await _chooseAction(tester, '删除');
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<DropdownButton<String>>(
                  find.byType(DropdownButton<String>).first)
              .value,
          'current-character');
    }, variant: TargetPlatformVariant.only(platform));
  }
}
