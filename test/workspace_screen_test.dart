import 'package:dialogue_studio/src/lan_sync.dart';
import 'package:dialogue_studio/src/project_data.dart';
import 'package:dialogue_studio/src/project_history.dart';
import 'package:dialogue_studio/src/project_store.dart';
import 'package:dialogue_studio/src/sync_settings.dart';
import 'package:dialogue_studio/src/workspace_screen.dart';
import 'package:dialogue_studio/src/file_export.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryProjectRepository implements ProjectRepository {
  MemoryProjectRepository(this.project, {this.failSaves = false});

  ProjectData project;
  bool failSaves;

  @override
  Future<ProjectData> load() async => project;

  @override
  Future<void> save(ProjectData project) async {
    if (failSaves) throw StateError('simulated storage failure');
    this.project = project;
  }
}

class MemorySyncSettingsRepository implements SyncSettingsRepository {
  SyncSettings settings = const SyncSettings();

  @override
  Future<SyncSettings> load() async => settings;

  @override
  Future<void> save(SyncSettings settings) async {
    this.settings = settings;
  }
}

class MemoryProjectHistoryRepository implements ProjectHistoryRepository {
  final entries = <ProjectHistoryEntry>[];
  bool failLoads = false;
  bool failWrites = false;

  @override
  Future<List<ProjectHistoryEntry>> load() async {
    if (failLoads) throw const FormatException('invalid history');
    return [...entries];
  }

  @override
  Future<void> add(ProjectHistoryEntry entry) async {
    if (failWrites) throw StateError('simulated history failure');
    entries.add(entry);
  }
}

class MemoryTextFileExporter implements TextFileExporter {
  String? fileName;
  String? mimeType;
  String? contents;

  @override
  Future<bool> saveText({
    required String fileName,
    required String mimeType,
    required String contents,
  }) async {
    this.fileName = fileName;
    this.mimeType = mimeType;
    this.contents = contents;
    return true;
  }
}

class MemoryProjectSyncClient implements ProjectSyncClient {
  MemoryProjectSyncClient({
    required this.initialProject,
    required this.saveProject,
    required String address,
    required this.connectionCode,
  }) : baseUri = Uri.parse('http://$address');

  final Future<ProjectData> Function() initialProject;
  final Future<void> Function(ProjectData project) saveProject;

  @override
  final Uri baseUri;

  @override
  final String connectionCode;

  @override
  Future<SyncSnapshot> readProject() async {
    final project = await initialProject();
    return SyncSnapshot(project: project, revision: project.serverRevision);
  }

  @override
  Future<ProjectData> writeProject(ProjectData project,
      {required int baseRevision}) async {
    final current = await initialProject();
    if (baseRevision != current.serverRevision) {
      throw SyncConflict(current);
    }
    final saved = project.copyWith(
      revision: current.revision + 1,
      serverRevision: current.serverRevision + 1,
      syncedRevision: current.revision + 1,
    );
    await saveProject(saved);
    return saved;
  }

  @override
  Future<ProjectData> replaceProject(ProjectData project,
      {required int baseRevision, required String baseProjectId}) async {
    final current = await initialProject();
    if (current.id != baseProjectId || current.serverRevision != baseRevision) {
      throw SyncConflict(current);
    }
    return writeProject(project, baseRevision: baseRevision);
  }
}

Future<void> confirmConnection(WidgetTester tester) async {
  await tester.tap(find.text('连接并确认覆盖'));
  await waitForCondition(
      tester, () => find.text('确认覆盖项目').evaluate().isNotEmpty);
  await tester.tap(find.text('确认覆盖'));
  await tester.pumpAndSettle();
}

Future<void> waitForCondition(WidgetTester tester, bool Function() condition,
    {String? reason, String Function()? diagnostics}) async {
  var reached = condition();
  for (var attempt = 0; attempt < 600 && !reached; attempt++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    reached = condition();
  }
  await tester.pumpAndSettle();
  expect(reached || condition(), isTrue,
      reason: reason ??
          diagnostics?.call() ??
          'condition did not become true before the timeout');
}

Widget testApp(ProjectRepository repository,
        {ProjectSyncClient Function(String address, String code)?
            syncClientFactory,
        SyncSettingsRepository? syncSettingsRepository,
        ProjectHistoryRepository? historyRepository,
        TextFileExporter? fileExporter}) =>
    MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: WorkspaceScreen(
        repository: repository,
        syncClientFactory: syncClientFactory,
        syncSettingsRepository:
            syncSettingsRepository ?? MemorySyncSettingsRepository(),
        historyRepository:
            historyRepository ?? MemoryProjectHistoryRepository(),
        fileExporter: fileExporter,
      ),
    );

void main() {
  testWidgets('shows the chat-style sample scene and appends a dialogue line',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = MemoryProjectRepository(ProjectData.demo());

    await tester.pumpWidget(testApp(repository));
    await tester.pumpAndSettle();

    expect(find.text('读书会开场前'), findsWidgets);
    expect(find.text('周宁'), findsWidgets);
    expect(find.text('旁白'), findsOneWidget);

    final composer = find.byKey(const ValueKey('dialogue-composer-input'));
    expect(composer, findsOneWidget);
    await tester.enterText(composer, '那边有人影！');
    await tester.pump();
    await tester.tap(find.byTooltip('发送对白'));
    await tester.pumpAndSettle();

    expect(find.text('那边有人影！'), findsOneWidget);
    expect(repository.project.scenes.single.lines.last.text, '那边有人影！');
  });

  testWidgets(
      'Android character navigation immediately changes composer speaker',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = MemoryProjectRepository(ProjectData.demo());

    await tester.pumpWidget(testApp(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('打开导航'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('人物').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('陈远').last);
    await tester.pumpAndSettle();

    final speaker = find.byType(DropdownButton<String>).first;
    expect(tester.widget<DropdownButton<String>>(speaker).value, 'librarian');
    final input = find.byKey(const ValueKey('dialogue-composer-input'));
    await tester.enterText(input, '人物已立即切换');
    await tester.pump();
    await tester.tap(find.byTooltip('发送对白'));
    await tester.pumpAndSettle();
    expect(
        repository.project.scenes.single.lines.last.characterId, 'librarian');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Android scene navigation immediately shows the selected scene',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final demo = ProjectData.demo();
    final repository = MemoryProjectRepository(demo.copyWith(scenes: [
      ...demo.scenes,
      const SceneData(
        id: 'scene-second',
        title: '第二个场景',
        lines: [
          DialogueLine(
            id: 'second-line',
            type: DialogueLineType.dialogue,
            characterId: 'librarian',
            text: '切换后立即显示这句',
          ),
        ],
      ),
    ]));

    await tester.pumpWidget(testApp(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('打开导航'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第二个场景'));
    await tester.pumpAndSettle();

    expect(find.text('第二个场景'), findsWidgets);
    expect(find.text('切换后立即显示这句'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('confirms export format and saves plain text to chosen location',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final exporter = MemoryTextFileExporter();

    await tester.pumpWidget(testApp(MemoryProjectRepository(ProjectData.demo()),
        fileExporter: exporter));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('导出场景'));
    await tester.pumpAndSettle();
    expect(find.text('确认导出场景'), findsOneWidget);
    await tester.tap(find.text('纯文本'));
    await tester.tap(find.text('选择保存位置'));
    await tester.pumpAndSettle();

    expect(exporter.fileName, '读书会开场前.txt');
    expect(exporter.mimeType, 'text/plain');
    expect(exporter.contents, contains('周宁（压低声音）：你看，这里还少一把椅子。'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('restores a history snapshot as a new local revision',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final current = ProjectData.demo().copyWith(revision: 4, serverRevision: 3);
    final repository = MemoryProjectRepository(current);
    final older = current.copyWith(name: '历史版本', revision: 2);
    final history = MemoryProjectHistoryRepository()
      ..entries.add(
          ProjectHistoryEntry(savedAt: DateTime.utc(2026), project: older));

    await tester.pumpWidget(testApp(repository, historyRepository: history));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('对白历史记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('历史版本'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复').last);
    await tester.pumpAndSettle();

    expect(repository.project.name, '历史版本');
    expect(repository.project.revision, 5);
    expect(repository.project.serverRevision, 3);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('keeps the current project when restoring history cannot save',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final current = ProjectData.demo().copyWith(name: '当前版本', revision: 4);
    final repository = MemoryProjectRepository(current, failSaves: true);
    final history = MemoryProjectHistoryRepository()
      ..entries.add(ProjectHistoryEntry(
        savedAt: DateTime.utc(2026),
        project: current.copyWith(name: '历史版本', revision: 2),
      ));

    await tester.pumpWidget(testApp(repository, historyRepository: history));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('对白历史记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('历史版本'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复').last);
    await tester.pumpAndSettle();

    expect(repository.project.name, '当前版本');
    expect(find.text('对白历史记录'), findsOneWidget);
    expect(find.text('历史记录恢复失败，当前项目未改变。'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('preserves local history before loading a different PC version',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final demo = ProjectData.demo();
    final localProject = demo.copyWith(
      name: '手机当前内容',
      revision: 2,
      serverRevision: 2,
      syncedRevision: 2,
    );
    final hostedProject = demo.copyWith(
      name: '电脑的新内容',
      revision: 3,
      serverRevision: 3,
      syncedRevision: 3,
    );
    final history = MemoryProjectHistoryRepository()
      ..entries.add(ProjectHistoryEntry(
        savedAt: DateTime.utc(2025),
        project: localProject.copyWith(name: '同版本号的旧内容'),
      ));
    final client = MemoryProjectSyncClient(
      initialProject: () async => hostedProject,
      saveProject: (_) async {},
      address: '127.0.0.1:47821',
      connectionCode: 'test-code',
    );
    final repository = MemoryProjectRepository(localProject);

    await tester.pumpWidget(testApp(repository,
        syncClientFactory: (_, __) => client, historyRepository: history));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('局域网同步'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('sync-address-input')), '127.0.0.1:47821');
    await tester.enterText(
        find.byKey(const ValueKey('sync-code-input')), client.connectionCode);
    await confirmConnection(tester);
    await waitForCondition(
        tester,
        () =>
            repository.project.name == '电脑的新内容' && history.entries.isNotEmpty);

    expect(history.entries.map((entry) => entry.project.name),
        containsAll(['同版本号的旧内容', '手机当前内容']));
    expect(repository.project.name, '电脑的新内容');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('does not replace the local project if history cannot be saved',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final localProject = ProjectData.demo().copyWith(name: '手机当前内容');
    final hostedProject = ProjectData.demo().copyWith(name: '电脑的新内容');
    final history = MemoryProjectHistoryRepository()..failWrites = true;
    final client = MemoryProjectSyncClient(
      initialProject: () async => hostedProject,
      saveProject: (_) async {},
      address: '127.0.0.1:47821',
      connectionCode: 'test-code',
    );
    final repository = MemoryProjectRepository(localProject);

    await tester.pumpWidget(testApp(repository,
        syncClientFactory: (_, __) => client, historyRepository: history));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('局域网同步'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('sync-address-input')), '127.0.0.1:47821');
    await tester.enterText(
        find.byKey(const ValueKey('sync-code-input')), client.connectionCode);
    await confirmConnection(tester);
    await tester.pumpAndSettle();

    expect(repository.project.name, '手机当前内容');
    expect(find.text('覆盖未完成，请检查两端项目和历史记录。'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('opens the project when the history file cannot be read',
      (tester) async {
    final history = MemoryProjectHistoryRepository()..failLoads = true;
    final repository = MemoryProjectRepository(ProjectData.demo());

    await tester.pumpWidget(testApp(repository, historyRepository: history));
    await tester.pumpAndSettle();

    expect(find.text('读书会开场前'), findsWidgets);
    expect(find.text('项目数据暂时无法读取。'), findsNothing);
  });

  testWidgets('connects to a LAN host and pushes edited dialogue',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var hostedProject = ProjectData.demo().copyWith(name: '主机项目');
    var hostWrites = 0;
    final syncSettings = MemorySyncSettingsRepository();
    final client = MemoryProjectSyncClient(
      initialProject: () async => hostedProject,
      saveProject: (project) async {
        hostWrites++;
        hostedProject = project;
      },
      address: '127.0.0.1:47821',
      connectionCode: 'test-code',
    );
    final repository = MemoryProjectRepository(ProjectData.demo());

    await tester.pumpWidget(testApp(repository,
        syncClientFactory: (_, __) => client,
        syncSettingsRepository: syncSettings));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('局域网同步'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('sync-address-input')), '127.0.0.1:47821');
    await tester.enterText(
        find.byKey(const ValueKey('sync-code-input')), client.connectionCode);
    await confirmConnection(tester);
    await waitForCondition(tester, () => repository.project.name == '主机项目');

    expect(repository.project.name, '主机项目');
    expect(syncSettings.settings.savedHosts.single.address,
        'http://127.0.0.1:47821');
    expect(syncSettings.settings.savedHosts.single.name, '127.0.0.1');
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    final dialogueField = find.byKey(const ValueKey('dialogue-composer-input'));
    await tester.enterText(dialogueField, '手机补写的一句台词');
    await tester.pump();
    expect(
        tester.widget<TextField>(dialogueField).controller!.text, '手机补写的一句台词');
    expect(
        tester
            .widget<IconButton>(
                find.widgetWithIcon(IconButton, Icons.send_rounded))
            .onPressed,
        isNotNull);
    await tester.tap(find.byTooltip('发送对白'));
    await waitForCondition(tester,
        () => repository.project.scenes.single.lines.last.text == '手机补写的一句台词',
        diagnostics: () =>
            'lines: ${repository.project.scenes.single.lines.map((line) => line.text).join(' | ')}; field: ${tester.widget<TextField>(dialogueField).controller!.text}');
    await tester.tap(find.byTooltip('局域网同步'));
    await tester.pumpAndSettle();
    String syncText() => tester
        .widgetList<Text>(find.byType(Text))
        .map((widget) => widget.data)
        .whereType<String>()
        .join(' | ');
    await waitForCondition(
        tester,
        () =>
            find.text('当前状态：已同步').evaluate().isNotEmpty ||
            find.text('当前状态：离线草稿').evaluate().isNotEmpty ||
            find.text('当前状态：有冲突').evaluate().isNotEmpty,
        diagnostics: () =>
            'host writes: $hostWrites; sync state: ${syncText()}');

    expect(find.text('当前状态：已同步'), findsOneWidget);
    expect(hostWrites, 1);
    expect(hostedProject.scenes.single.lines.last.text, '手机补写的一句台词');
    expect(hostedProject.serverRevision, 1);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('局域网同步'));
    await tester.pumpAndSettle();
    expect(find.text('已保存的设备'), findsOneWidget);
    expect(find.text('127.0.0.1:47821'), findsOneWidget);
    expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('sync-code-input')))
            .controller!
            .text,
        isEmpty);
    await tester
        .tap(find.byKey(const ValueKey('saved-host:http://127.0.0.1:47821')));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('sync-address-input')))
            .controller!
            .text,
        'http://127.0.0.1:47821');
    expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('sync-code-input')))
            .controller!
            .text,
        isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('uploads a saved local draft after selecting Android to PC',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final demo = ProjectData.demo();
    final localDraft = demo.copyWith(
      revision: 1,
      scenes: [
        demo.scenes.single.copyWith(
          revision: 1,
          lines: [
            ...demo.scenes.single.lines,
            const DialogueLine(
              id: 'offline-line',
              type: DialogueLineType.dialogue,
              characterId: 'reader',
              text: '断网时写下的草稿',
            )
          ],
        )
      ],
    );
    var hostedProject = demo;
    final client = MemoryProjectSyncClient(
      initialProject: () async => hostedProject,
      saveProject: (project) async => hostedProject = project,
      address: '127.0.0.1:47821',
      connectionCode: 'test-code',
    );
    final repository = MemoryProjectRepository(localDraft);

    await tester
        .pumpWidget(testApp(repository, syncClientFactory: (_, __) => client));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('局域网同步'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('sync-address-input')), '127.0.0.1:47821');
    await tester.enterText(
        find.byKey(const ValueKey('sync-code-input')), client.connectionCode);
    await tester.tap(find.byKey(const ValueKey('sync-direction')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('安卓覆盖 PC').last);
    await tester.pumpAndSettle();
    await confirmConnection(tester);
    await waitForCondition(tester,
        () => hostedProject.scenes.single.lines.last.text == '断网时写下的草稿');

    expect(repository.project.scenes.single.lines.last.text, '断网时写下的草稿');
    expect(hostedProject.scenes.single.lines.last.text, '断网时写下的草稿');
    expect(hostedProject.serverRevision, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'preserves the draft on a live conflict and confirms reloading PC',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final demo = ProjectData.demo();
    final localDraft = demo.copyWith(
      revision: 1,
      scenes: [
        demo.scenes.single.copyWith(
          revision: 1,
          lines: [
            ...demo.scenes.single.lines,
            const DialogueLine(
              id: 'offline-line',
              type: DialogueLineType.dialogue,
              characterId: 'reader',
              text: '需要手动合并的本地草稿',
            )
          ],
        )
      ],
    );
    var hostedProject = localDraft;
    final client = MemoryProjectSyncClient(
      initialProject: () async => hostedProject,
      saveProject: (_) async {},
      address: '127.0.0.1:47821',
      connectionCode: 'test-code',
    );
    final repository = MemoryProjectRepository(localDraft);

    await tester
        .pumpWidget(testApp(repository, syncClientFactory: (_, __) => client));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('局域网同步'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('sync-address-input')), '127.0.0.1:47821');
    await tester.enterText(
        find.byKey(const ValueKey('sync-code-input')), client.connectionCode);
    await confirmConnection(tester);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    hostedProject = demo.copyWith(name: '主机的新版本', serverRevision: 1);
    await tester.enterText(
        find.byKey(const ValueKey('dialogue-composer-input')), '保留冲突后的本地改动');
    await tester.pump();
    await tester.tap(find.byTooltip('发送对白'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('局域网同步'));
    await tester.pumpAndSettle();
    await waitForCondition(tester,
        () => find.text('主机上的项目已更新。你的本地草稿仍保留在本机。').evaluate().isNotEmpty);

    expect(repository.project.scenes.single.lines.last.text, '保留冲突后的本地改动');
    expect(find.text('主机上的项目已更新。你的本地草稿仍保留在本机。'), findsOneWidget);
    expect(find.text('载入主机版本'), findsOneWidget);

    await tester.tap(find.text('载入主机版本'));
    await tester.pumpAndSettle();
    expect(find.text('确认覆盖项目'), findsOneWidget);
    await tester.tap(find.text('确认覆盖'));
    await tester.pumpAndSettle();
    expect(repository.project.name, '主机的新版本');
    expect(repository.project.scenes.single.lines.last.text, '要不要顺便拿两支笔？');
    expect(find.text('主机上的项目已更新。你的本地草稿仍保留在本机。'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
