import 'dart:async';

import 'package:dialogue_studio/src/lan_sync.dart';
import 'package:dialogue_studio/src/project_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_projects_test.dart' as projects;
import 'workspace_screen_test.dart' as helpers;

class _PausedSyncClient implements ProjectSyncClient {
  _PausedSyncClient(this.remote);

  ProjectData remote;
  final writeStarted = Completer<void>();
  final releaseWrite = Completer<void>();
  final writes = <ProjectData>[];

  @override
  final baseUri = Uri.parse('http://127.0.0.1:47821');

  @override
  final connectionCode = 'test-code';

  @override
  Future<SyncSnapshot> readProject() async =>
      SyncSnapshot(project: remote, revision: remote.serverRevision);

  @override
  Future<ProjectData> writeProject(ProjectData project,
      {required int baseRevision}) async {
    writes.add(project);
    if (!writeStarted.isCompleted) writeStarted.complete();
    await releaseWrite.future;
    remote = project.copyWith(
      serverRevision: 41,
      syncedRevision: project.revision,
    );
    return remote;
  }

  @override
  Future<ProjectData> replaceProject(ProjectData project,
          {required int baseRevision, required String baseProjectId}) =>
      writeProject(project, baseRevision: baseRevision);
}

void _usePhoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

ProjectData _withDialogue(ProjectData project, String text) =>
    project.copyWith(scenes: [
      project.scenes.single.copyWith(lines: [
        DialogueLine(
          id: '${project.id}-unique-line',
          type: DialogueLineType.dialogue,
          characterId: project.characters.first.id,
          text: text,
        ),
      ]),
    ]);

Future<void> _connect(WidgetTester tester, ProjectSyncClient client) async {
  await tester.tap(find.byTooltip('局域网同步'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('sync-address-input')),
      client.baseUri.toString());
  await tester.enterText(
      find.byKey(const ValueKey('sync-code-input')), client.connectionCode);
  await helpers.confirmConnection(tester);
  await tester.tap(find.text('完成'));
  await tester.pumpAndSettle();
}

void main() {
  for (final targetExists in [false, true]) {
    testWidgets(
        'Android remote overwrite preserves the local project and '
        '${targetExists ? 'backs up an existing target' : 'adds a new target'}',
        (tester) async {
      _usePhoneSize(tester);
      final original = _withDialogue(ProjectData.demo(), '原项目独有的对白');
      final storedTarget = _withDialogue(
          projects.secondProject().copyWith(name: '第二个项目覆盖前'), '目标项目覆盖前的对白');
      final remote = _withDialogue(
        projects.secondProject().copyWith(
              name: '电脑上的第二个项目',
              revision: 5,
              serverRevision: 3,
              syncedRevision: 5,
            ),
        '电脑覆盖后独有的对白',
      );
      final repository = projects.MemoryProjectLibrary([
        original,
        if (targetExists) storedTarget,
      ]);
      final history = helpers.MemoryProjectHistoryRepository();
      final client = helpers.MemoryProjectSyncClient(
        initialProject: () async => remote,
        saveProject: (_) async {},
        address: '127.0.0.1:47821',
        connectionCode: 'test-code',
      );
      await tester.pumpWidget(helpers.testApp(repository,
          historyRepository: history, syncClientFactory: (_, __) => client));
      await tester.pumpAndSettle();

      await _connect(tester, client);

      expect(repository.projects, hasLength(2));
      expect(repository.activeId, remote.id);
      expect((await repository.load()).toJson(), remote.toJson());
      expect(
          repository.projects
              .singleWhere((project) => project.id == original.id)
              .toJson(),
          original.toJson());
      expect(
          history.entries
              .singleWhere((entry) => entry.project.id == original.id)
              .project
              .toJson(),
          original.toJson());
      if (targetExists) {
        expect(
            history.entries
                .singleWhere((entry) => entry.project.id == storedTarget.id)
                .project
                .toJson(),
            storedTarget.toJson());
      }

      await tester.pumpWidget(const SizedBox());
      await tester
          .pumpWidget(helpers.testApp(repository, historyRepository: history));
      await tester.pumpAndSettle();
      expect(find.text('电脑覆盖后独有的对白'), findsOneWidget);
      expect(find.text('原项目独有的对白'), findsNothing);
      await projects.openProjects(tester);
      final targetTile = find.byKey(ValueKey('project:${remote.id}'));
      expect(find.descendant(of: targetTile, matching: find.text('当前项目')),
          findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets('switching projects waits for a pending ACK and disconnects it',
      (tester) async {
    _usePhoneSize(tester);
    final first = _withDialogue(ProjectData.demo(), 'A 项目的原有对白');
    final second = _withDialogue(projects.secondProject(), 'B 项目的原有对白');
    final repository = projects.MemoryProjectLibrary([first, second]);
    final client = _PausedSyncClient(first);
    addTearDown(() {
      if (!client.releaseWrite.isCompleted) client.releaseWrite.complete();
    });
    await tester.pumpWidget(
        helpers.testApp(repository, syncClientFactory: (_, __) => client));
    await tester.pumpAndSettle();
    await _connect(tester, client);

    final composer = find.byKey(const ValueKey('dialogue-composer-input'));
    await tester.enterText(composer, 'A 等待同步确认的新增对白');
    await tester.pump();
    await tester.tap(find.byTooltip('发送对白'));
    await helpers.waitForCondition(
        tester, () => client.writeStarted.isCompleted);
    final firstBeforeSwitch = (await repository.load()).toJson();
    expect(client.writes, hasLength(1));
    expect(client.writes.single.id, first.id);

    await projects.openProjects(tester);
    final secondTile = find.byKey(ValueKey('project:${second.id}'));
    await tester.ensureVisible(secondTile);
    await tester.tap(secondTile);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // The pending network request must finish before the active project changes.
    expect(repository.activeId, first.id);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.widget<ListTile>(secondTile).enabled, isFalse);
    expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('new-project-name')))
            .enabled,
        isFalse);

    client.releaseWrite.complete();
    await tester.pumpAndSettle();

    expect(repository.activeId, second.id);
    expect(find.text('B 项目的原有对白'), findsOneWidget);
    expect(find.text('A 等待同步确认的新增对白'), findsNothing);
    expect((await repository.load()).toJson(), second.toJson());
    expect(
        repository.projects
            .singleWhere((project) => project.id == first.id)
            .toJson(),
        firstBeforeSwitch);

    await tester.enterText(composer, 'B 切换后的新增对白');
    await tester.pump();
    await tester.tap(find.byTooltip('发送对白'));
    await tester.pumpAndSettle();

    expect(client.writes, hasLength(1));
    expect(
        (await repository.load()).scenes.single.lines.last.text, 'B 切换后的新增对白');
    expect((await repository.load()).serverRevision, second.serverRevision);
    expect(
        repository.projects
            .singleWhere((project) => project.id == first.id)
            .toJson(),
        firstBeforeSwitch);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
