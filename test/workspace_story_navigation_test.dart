import 'package:dialogue_studio/src/project_data.dart';
import 'package:dialogue_studio/src/story_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_screen_test.dart' as helpers;

ProjectData _storyProject({
  int fillerCount = 0,
  bool configured = true,
  bool duplicateChapterNames = false,
}) =>
    ProjectData(
      id: 'story-project',
      name: '章节测试项目',
      characters: const [CharacterProfile(id: 'speaker', name: '周宁')],
      scenes: [
        SceneData(
          id: 'opening',
          title: '开场场景',
          characterIds: const ['speaker'],
          lines: [
            DialogueLine(
              id: 'opening-line',
              type: DialogueLineType.dialogue,
              characterId: 'speaker',
              text: '开场对白',
              chapterTitle: configured ? '开始调查' : '',
              nextTarget: configured
                  ? const StoryTarget(sceneId: 'later', lineId: 'destination')
                  : null,
            ),
          ],
        ),
        SceneData(
          id: 'later',
          title: '后续场景',
          characterIds: const ['speaker'],
          lines: [
            if (duplicateChapterNames)
              const DialogueLine(
                id: 'same-title-first',
                type: DialogueLineType.narration,
                text: '同名章节的第一处内容',
                chapterTitle: '雨夜之后',
              ),
            for (var index = 0; index < fillerCount; index++)
              DialogueLine(
                id: 'filler-$index',
                type: DialogueLineType.narration,
                text: '途中的记录 $index：调查仍在继续。',
              ),
            const DialogueLine(
              id: 'destination',
              type: DialogueLineType.dialogue,
              characterId: 'speaker',
              text: '这是指定章节中的目标对白',
              chapterTitle: '雨夜之后',
              previousTarget:
                  StoryTarget(sceneId: 'opening', lineId: 'opening-line'),
            ),
          ],
        ),
      ],
    );

Future<void> _mount(WidgetTester tester,
    helpers.MemoryProjectRepository repository, TargetPlatform platform) async {
  tester.view.physicalSize = platform == TargetPlatform.android
      ? const Size(390, 844)
      : const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(helpers.testApp(repository));
  await tester.pumpAndSettle();
}

Finder _targetField(String label) => find.byWidgetPredicate(
      (widget) => widget is StoryTargetField && widget.label == label,
    );

Future<void> _chooseTarget(
    WidgetTester tester, String label, String targetLabel) async {
  final field = _targetField(label);
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.tap(
      find.descendant(of: field, matching: find.byType(DropdownButton<int>)));
  await tester.pumpAndSettle();
  await tester.tap(find.text(targetLabel).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('story navigation keeps unsent drafts with their own scene',
      (tester) async {
    final repository = helpers.MemoryProjectRepository(_storyProject());
    await _mount(tester, repository, TargetPlatform.windows);
    final input = find.byKey(const ValueKey('dialogue-composer-input'));
    await tester.enterText(input, '开场场景尚未发送的草稿');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('next:opening-line')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller?.text, isEmpty);
    await tester.enterText(input, '后续场景自己的草稿');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('previous:destination')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller?.text, '开场场景尚未发送的草稿');
    await tester.tap(find.byKey(const ValueKey('next:opening-line')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller?.text, '后续场景自己的草稿');
    expect(repository.project.scenes.first.lines, hasLength(1));
    expect(repository.project.scenes.last.lines, hasLength(1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('same-scene chapter links can return and repeat a destination',
      (tester) async {
    final project = _storyProject();
    final repository =
        helpers.MemoryProjectRepository(project.copyWith(scenes: [
      project.scenes.first.copyWith(lines: [
        project.scenes.first.lines.single.copyWith(
            nextTarget: const StoryTarget(
                sceneId: 'opening', lineId: 'same-scene-last')),
        for (var index = 0; index < 20; index++)
          DialogueLine(
              id: 'same-scene-filler-$index',
              type: DialogueLineType.narration,
              text: '同场景的中途记录 $index'),
        const DialogueLine(
            id: 'same-scene-last',
            type: DialogueLineType.narration,
            text: '同场景最后一章的内容',
            chapterTitle: '最后一章',
            previousTarget:
                StoryTarget(sceneId: 'opening', lineId: 'opening-line'),
            nextTarget:
                StoryTarget(sceneId: 'opening', lineId: 'same-scene-last')),
      ]),
    ]));
    await _mount(tester, repository, TargetPlatform.windows);
    await tester.tap(find.byKey(const ValueKey('next:opening-line')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chapter:same-scene-last')).hitTestable(),
        findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('next:same-scene-last')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chapter:same-scene-last')).hitTestable(),
        findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('previous:same-scene-last')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chapter:opening-line')).hitTestable(),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('chapter and cross-scene destinations save and reopen',
      (tester) async {
    final repository =
        helpers.MemoryProjectRepository(_storyProject(configured: false));
    await _mount(tester, repository, TargetPlatform.windows);
    await tester.tap(find.text('开场对白'));
    await tester.pumpAndSettle();

    final chapter = find.byKey(const ValueKey('chapter-title-input'));
    await tester.ensureVisible(chapter);
    await tester.enterText(chapter, '开始调查');
    await tester.pump();
    await _chooseTarget(tester, '上一情节', '后续场景');
    await _chooseTarget(tester, '下一情节', '后续场景 · 雨夜之后');
    await tester.ensureVisible(find.text('保存修改'));
    await tester.tap(find.text('保存修改'));
    await tester.pumpAndSettle();

    final saved = repository.project.scenes.first.lines.single;
    expect(saved.chapterTitle, '开始调查');
    expect(saved.previousTarget, const StoryTarget(sceneId: 'later'));
    expect(saved.nextTarget,
        const StoryTarget(sceneId: 'later', lineId: 'destination'));
    expect(find.byKey(const ValueKey('chapter:opening-line')), findsOneWidget);
    expect(find.byKey(const ValueKey('previous:opening-line')), findsOneWidget);
    expect(find.byKey(const ValueKey('next:opening-line')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(helpers.testApp(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开场对白'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(chapter).controller?.text, '开始调查');
    expect(tester.widget<StoryTargetField>(_targetField('上一情节')).value,
        const StoryTarget(sceneId: 'later'));
    expect(tester.widget<StoryTargetField>(_targetField('下一情节')).value,
        const StoryTarget(sceneId: 'later', lineId: 'destination'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    testWidgets('${platform.name} jumps to a distant chapter and back',
        (tester) async {
      final repository =
          helpers.MemoryProjectRepository(_storyProject(fillerCount: 40));
      await _mount(tester, repository, platform);
      if (platform == TargetPlatform.windows) {
        await tester.tap(find.byTooltip('阅读预览'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('dialogue-composer-input')),
            findsNothing);
      }

      await tester.tap(find.byKey(const ValueKey('next:opening-line')));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<StoryDialogueList>(find.byType(StoryDialogueList))
              .scene
              .id,
          'later');
      expect(find.byKey(const ValueKey('chapter:destination')).hitTestable(),
          findsOneWidget);
      expect(find.text('这是指定章节中的目标对白').hitTestable(), findsOneWidget);
      if (platform == TargetPlatform.windows) {
        expect(
            tester
                .widget<StoryDialogueList>(find.byType(StoryDialogueList))
                .previewMode,
            isTrue);
        expect(find.byKey(const ValueKey('dialogue-composer-input')),
            findsNothing);
      }

      final previous = find.byKey(const ValueKey('previous:destination'));
      await tester.ensureVisible(previous);
      await tester.tap(previous);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chapter:opening-line')).hitTestable(),
          findsOneWidget);
      expect(find.text('开场对白').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('same-name chapters retain their destination identity',
      (tester) async {
    final repository = helpers.MemoryProjectRepository(
        _storyProject(fillerCount: 40, duplicateChapterNames: true));
    await _mount(tester, repository, TargetPlatform.windows);
    await tester.tap(find.byKey(const ValueKey('next:opening-line')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('chapter:destination')).hitTestable(),
        findsOneWidget);
    expect(find.byKey(const ValueKey('chapter:same-title-first')).hitTestable(),
        findsNothing);
    expect(find.text('这是指定章节中的目标对白').hitTestable(), findsOneWidget);
    expect(repository.project.scenes.first.lines.single.nextTarget?.lineId,
        'destination');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('removed scene and chapter destinations are disabled safely',
      (tester) async {
    final project = _storyProject();
    final repository =
        helpers.MemoryProjectRepository(project.copyWith(scenes: [
      project.scenes.first.copyWith(lines: [
        project.scenes.first.lines.single.copyWith(
          previousTarget: const StoryTarget(sceneId: 'removed-scene'),
          nextTarget:
              const StoryTarget(sceneId: 'later', lineId: 'removed-chapter'),
        ),
      ]),
      project.scenes.last,
    ]));
    await _mount(tester, repository, TargetPlatform.android);
    final previous = find.byKey(const ValueKey('previous:opening-line'));
    final next = find.byKey(const ValueKey('next:opening-line'));
    expect(tester.widget<TextButton>(previous).onPressed, isNull);
    expect(tester.widget<TextButton>(next).onPressed, isNull);
    expect(find.text('上一情节：目标已删除'), findsOneWidget);
    expect(find.text('下一情节：目标已删除'), findsOneWidget);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<StoryDialogueList>(find.byType(StoryDialogueList))
            .scene
            .id,
        'opening');
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('duplicating a line preserves its chapter and story links',
      (tester) async {
    final project = _storyProject();
    final original = project.scenes.first.lines.single
        .copyWith(previousTarget: const StoryTarget(sceneId: 'later'));
    final repository =
        helpers.MemoryProjectRepository(project.copyWith(scenes: [
      project.scenes.first.copyWith(lines: [original]),
      project.scenes.last,
    ]));
    await _mount(tester, repository, TargetPlatform.windows);
    await tester.tap(find.byTooltip('对白操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制一行'));
    await tester.pumpAndSettle();

    final lines = repository.project.scenes.first.lines;
    expect(lines, hasLength(2));
    expect(lines.last.id, isNot(lines.first.id));
    expect(lines.last.chapterTitle, original.chapterTitle);
    expect(lines.last.previousTarget, original.previousTarget);
    expect(lines.last.nextTarget, original.nextTarget);
    expect(find.byKey(ValueKey('chapter:${lines.last.id}')), findsOneWidget);
    expect(find.byKey(ValueKey('next:${lines.last.id}')), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
