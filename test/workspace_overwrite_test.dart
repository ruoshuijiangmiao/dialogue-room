import 'dart:async';
import 'dart:io';

import 'package:dialogue_studio/src/lan_sync.dart';
import 'package:dialogue_studio/src/project_data.dart';
import 'package:dialogue_studio/src/project_history.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_screen_test.dart'
    show
        MemoryProjectRepository,
        MemoryProjectHistoryRepository,
        testApp,
        waitForCondition;

class _RealHttpOverrides extends HttpOverrides {}

class _BlockingHistory extends MemoryProjectHistoryRepository {
  final started = Completer<void>();
  final release = Completer<void>();
  @override
  Future<void> add(ProjectHistoryEntry entry) async {
    if (!started.isCompleted) {
      started.complete();
      await release.future;
    }
    await super.add(entry);
  }
}

class _Client implements ProjectSyncClient {
  _Client(this.remote);
  ProjectData remote;
  int writes = 0;
  @override
  final baseUri = Uri.parse('http://127.0.0.1:47821');
  @override
  final connectionCode = 'test-code';
  @override
  Future<SyncSnapshot> readProject() async =>
      SyncSnapshot(project: remote, revision: remote.serverRevision);
  @override
  Future<ProjectData> replaceProject(ProjectData project,
      {required int baseRevision, required String baseProjectId}) async {
    if (remote.id != baseProjectId || remote.serverRevision != baseRevision) {
      throw SyncConflict(remote);
    }
    return _save(project);
  }

  @override
  Future<ProjectData> writeProject(ProjectData project,
      {required int baseRevision}) async {
    if (remote.id != project.id || remote.serverRevision != baseRevision) {
      throw SyncConflict(remote);
    }
    return _save(project);
  }

  ProjectData _save(ProjectData project) {
    writes++;
    remote = project.copyWith(
        revision: remote.revision + 1,
        serverRevision: remote.serverRevision + 1,
        syncedRevision: remote.revision + 1);
    return remote;
  }
}

ProjectData _project(String id, String name, {int revision = 2}) {
  final demo = ProjectData.demo();
  return ProjectData(
      id: id,
      name: name,
      characters: demo.characters,
      scenes: demo.scenes,
      revision: revision,
      serverRevision: 2,
      syncedRevision: 2);
}

Future<void> _openSync(WidgetTester tester, MemoryProjectRepository repository,
    MemoryProjectHistoryRepository history, _Client client) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(testApp(repository,
      historyRepository: history, syncClientFactory: (_, __) => client));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('局域网同步'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('sync-address-input')),
      client.baseUri.toString());
  await tester.enterText(
      find.byKey(const ValueKey('sync-code-input')), client.connectionCode);
}

Future<void> _upload(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const ValueKey('sync-direction')));
  await tester.tap(find.byKey(const ValueKey('sync-direction')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('安卓覆盖 PC').last);
  await tester.pumpAndSettle();
}

Future<void> _preview(WidgetTester tester) async {
  await tester.ensureVisible(find.text('连接并确认覆盖'));
  await tester.tap(find.text('连接并确认覆盖'));
  await tester.pumpAndSettle();
  expect(find.text('确认覆盖项目'), findsOneWidget);
}

void main() {
  testWidgets('cancelling an overwrite preview leaves both projects intact',
      (tester) async {
    final local = _project('phone', '手机独立草稿', revision: 9);
    final repository = MemoryProjectRepository(local);
    final history = MemoryProjectHistoryRepository();
    final client = _Client(_project('desktop', '电脑项目'));
    await _openSync(tester, repository, history, client);
    await _preview(tester);
    expect(find.textContaining('手机独立草稿'), findsWidgets);
    expect(find.textContaining('电脑项目'), findsWidgets);
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(repository.project.toJson(), local.toJson());
    expect(client.remote.name, '电脑项目');
    expect(client.writes, 0);
    expect(history.entries, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('PC overwrite preserves and replaces the Android offline draft',
      (tester) async {
    final repository =
        MemoryProjectRepository(_project('phone', '手机未同步草稿', revision: 9));
    final history = MemoryProjectHistoryRepository();
    final client = _Client(_project('desktop', '电脑确认版本', revision: 5));
    await _openSync(tester, repository, history, client);
    await _preview(tester);
    await tester.tap(find.text('确认覆盖'));
    await tester.pumpAndSettle();
    expect(repository.project.id, 'desktop');
    expect(repository.project.name, '电脑确认版本');
    expect(repository.project.syncedRevision, repository.project.revision);
    expect(history.entries.map((entry) => entry.project.name),
        contains('手机未同步草稿'));
    expect(client.writes, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'Android overwrite replaces a different PC project after approval',
      (tester) async {
    final repository = MemoryProjectRepository(_project('phone', '手机完整项目'));
    final history = MemoryProjectHistoryRepository();
    final client = _Client(_project('desktop', '电脑旧项目'));
    await _openSync(tester, repository, history, client);
    await _upload(tester);
    await _preview(tester);
    expect(client.writes, 0);
    await tester.tap(find.text('确认覆盖'));
    await tester.pumpAndSettle();
    expect(client.remote.id, 'phone');
    expect(client.remote.name, '手机完整项目');
    expect(repository.project.serverRevision, client.remote.serverRevision);
    expect(repository.project.syncedRevision, repository.project.revision);
    expect(
        history.entries.map((entry) => entry.project.name), contains('手机完整项目'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('cached history cannot bypass a failed durable overwrite backup',
      (tester) async {
    final local = _project('phone', '手机完整项目');
    final repository = MemoryProjectRepository(local);
    final history = MemoryProjectHistoryRepository()
      ..entries
          .add(ProjectHistoryEntry(savedAt: DateTime.utc(2026), project: local))
      ..failWrites = true;
    final client = _Client(_project('desktop', '电脑保留项目'));
    await _openSync(tester, repository, history, client);
    await _upload(tester);
    await _preview(tester);
    await tester.tap(find.text('确认覆盖'));
    await tester.pumpAndSettle();
    expect(repository.project.toJson(), local.toJson());
    expect(client.remote.name, '电脑保留项目');
    expect(client.writes, 0);
    expect(history.entries, hasLength(1));
    expect(find.text('覆盖未完成，请检查两端项目和历史记录。'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a PC change after preview requires another confirmation',
      (tester) async {
    final repository = MemoryProjectRepository(_project('phone', '手机完整项目'));
    final history = MemoryProjectHistoryRepository();
    final client = _Client(_project('desktop', '电脑预览版本'));
    await _openSync(tester, repository, history, client);
    await _upload(tester);
    await _preview(tester);
    client.remote = client.remote.copyWith(name: '确认前的新修改', serverRevision: 3);
    await tester.tap(find.text('确认覆盖'));
    await tester.pumpAndSettle();
    expect(client.remote.name, '确认前的新修改');
    expect(repository.project.name, '手机完整项目');
    expect(client.writes, 0);
    expect(find.text('项目已变化，请重新确认覆盖。'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('history restores an overwritten project with a different ID',
      (tester) async {
    final repository = MemoryProjectRepository(_project('desktop', '当前电脑项目'));
    final history = MemoryProjectHistoryRepository()
      ..entries.add(ProjectHistoryEntry(
          savedAt: DateTime.utc(2026),
          project: _project('phone-old', '覆盖前的手机项目')));
    await tester.pumpWidget(testApp(repository, historyRepository: history));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('对白历史记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部项目历史'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('覆盖前的手机项目'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复').last);
    await tester.pumpAndSettle();
    expect(repository.project.id, 'phone-old');
    expect(
        history.entries.map((entry) => entry.project.name), contains('当前电脑项目'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('PC history restoration advances the host version',
      (tester) async {
    final repository = MemoryProjectRepository(
        _project('desktop', '当前电脑项目').copyWith(serverRevision: 7));
    final history = MemoryProjectHistoryRepository()
      ..entries.add(ProjectHistoryEntry(
          savedAt: DateTime.utc(2026), project: _project('desktop', '电脑历史版本')));
    await tester.pumpWidget(testApp(repository, historyRepository: history));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('对白历史记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('电脑历史版本'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复').last);
    await tester.pumpAndSettle();
    expect(repository.project.name, '电脑历史版本');
    expect(repository.project.serverRevision, 8);
    expect(repository.project.syncedRevision, repository.project.revision);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('PC edits made during overwrite backup reject the stale upload',
      (tester) async {
    final original = _project('desktop', '电脑原项目');
    final repository = MemoryProjectRepository(original);
    final history = _BlockingHistory();
    addTearDown(() {
      if (!history.release.isCompleted) history.release.complete();
    });
    await tester.pumpWidget(testApp(repository, historyRepository: history));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('局域网同步'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => tester.tap(find.text('开启局域网共享')));
    await waitForCondition(
        tester, () => find.text('关闭局域网共享').evaluate().isNotEmpty);
    final code = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((text) => text.data)
        .whereType<String>()
        .singleWhere((text) => RegExp(r'^[A-Za-z0-9_-]{24}$').hasMatch(text));
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    final client = LocalSyncClient('127.0.0.1:47821', code);
    var finished = false;
    Object? error;
    await tester.runAsync(() async {
      unawaited(HttpOverrides.runWithHttpOverrides(() async {
        try {
          await client.replaceProject(_project('phone', '手机新项目'),
              baseRevision: original.serverRevision,
              baseProjectId: original.id);
        } catch (caught) {
          error = caught;
        } finally {
          finished = true;
        }
      }, _RealHttpOverrides()));
    });
    await waitForCondition(tester, () => history.started.isCompleted);
    await tester.enterText(
        find.byKey(const ValueKey('dialogue-composer-input')), '覆盖备份期间电脑新写的对白');
    await tester.pump();
    await tester.tap(find.byTooltip('发送对白'));
    await tester.pump();
    history.release.complete();
    await waitForCondition(
        tester,
        () =>
            finished &&
            repository.project.scenes.single.lines.last.text ==
                '覆盖备份期间电脑新写的对白');
    expect(error, isA<SyncConflict>());
    expect(repository.project.id, original.id);
    expect(repository.project.serverRevision, 3);
    expect(history.entries.single.project.toJson(), original.toJson());
    await tester.tap(find.byTooltip('局域网同步'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭局域网共享'));
    await waitForCondition(
        tester, () => find.text('开启局域网共享').evaluate().isNotEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final failBackup in [false, true]) {
    testWidgets(
        'PC host ${failBackup ? 'refuses' : 'backs up'} an Android overwrite',
        (tester) async {
      final original = _project('desktop', '电脑原项目');
      final repository = MemoryProjectRepository(original);
      final history = MemoryProjectHistoryRepository()
        ..entries.add(
            ProjectHistoryEntry(savedAt: DateTime.utc(2026), project: original))
        ..failWrites = failBackup;
      await tester.pumpWidget(testApp(repository, historyRepository: history));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('局域网同步'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => tester.tap(find.text('开启局域网共享')));
      await waitForCondition(
          tester, () => find.text('关闭局域网共享').evaluate().isNotEmpty);
      final code = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .map((text) => text.data)
          .whereType<String>()
          .singleWhere((text) => RegExp(r'^[A-Za-z0-9_-]{24}$').hasMatch(text));
      final client = LocalSyncClient('127.0.0.1:47821', code);
      Object? error;
      var finished = false;
      await tester.runAsync(() async {
        HttpOverrides.runWithHttpOverrides(() async {
          try {
            await client.replaceProject(_project('phone', '手机新项目'),
                baseRevision: original.serverRevision,
                baseProjectId: original.id);
          } catch (caught) {
            error = caught;
          } finally {
            finished = true;
          }
        }, _RealHttpOverrides());
      });
      await waitForCondition(tester, () => finished);
      await tester.pumpAndSettle();
      if (failBackup) {
        expect(error, isA<HttpException>());
        expect(repository.project.toJson(), original.toJson());
      } else {
        expect(error, isNull);
        expect(repository.project.id, 'phone');
        expect(history.entries, hasLength(2));
        expect(history.entries.last.project.toJson(), original.toJson());
      }
      await tester.tap(find.text('关闭局域网共享'));
      await waitForCondition(
          tester, () => find.text('开启局域网共享').evaluate().isNotEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }
}
