import 'package:dialogue_studio/src/project_data.dart';
import 'package:dialogue_studio/src/project_history.dart';
import 'package:dialogue_studio/src/project_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_screen_test.dart' as helpers;

class MemoryProjectLibrary implements ProjectLibraryRepository {
  MemoryProjectLibrary(this.projects) : activeId = projects.first.id;
  final List<ProjectData> projects;
  String activeId;
  bool failSaves = false;

  @override
  Future<ProjectData> load() async =>
      projects.singleWhere((p) => p.id == activeId);
  @override
  Future<List<ProjectData>> listProjects() async => [...projects];
  @override
  Future<void> save(ProjectData project) async {
    if (failSaves) throw StateError('write failed');
    final index = projects.indexWhere((p) => p.id == project.id);
    if (index < 0) {
      projects.add(project);
    } else {
      projects[index] = project;
    }
  }

  @override
  Future<void> saveAndSelect(ProjectData project) async {
    await save(project);
    activeId = project.id;
  }

  @override
  Future<ProjectData> selectProject(String projectId) async {
    final project = projects.singleWhere((p) => p.id == projectId);
    activeId = project.id;
    return project;
  }

  @override
  Future<ProjectData> createProject(String name) async {
    final project = ProjectData(
        id: 'new-${projects.length}',
        name: name.trim(),
        characters: const [],
        scenes: const []);
    await saveAndSelect(project);
    return project;
  }
}

ProjectData secondProject() {
  final demo = ProjectData.demo();
  return ProjectData(
    id: 'second-project',
    name: '第二部作品',
    characters: demo.characters,
    scenes: demo.scenes,
  );
}

Future<void> openProjects(WidgetTester tester) async {
  await tester.tap(find.byTooltip('设置'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('项目管理'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('creates a blank project and reopens the last active project',
      (tester) async {
    final original = ProjectData.demo();
    final repository = MemoryProjectLibrary([original]);
    await tester.pumpWidget(helpers.testApp(repository));
    await tester.pumpAndSettle();
    await openProjects(tester);
    await tester.enterText(
        find.byKey(const ValueKey('new-project-name')), '  新的故事  ');
    await tester.tap(find.text('新建项目'));
    await tester.pumpAndSettle();
    expect((await repository.load()).name, '新的故事');
    expect((await repository.load()).characters, isEmpty);
    expect((await repository.load()).scenes, isEmpty);
    expect(repository.projects.first.toJson(), original.toJson());
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(helpers.testApp(repository));
    await tester.pumpAndSettle();
    await openProjects(tester);
    expect(find.text('新的故事'), findsOneWidget);
    expect(find.text('当前项目'), findsOneWidget);
  });

  testWidgets('switching preserves saved dialogue and clears unsent composer',
      (tester) async {
    final original = ProjectData.demo();
    final repository = MemoryProjectLibrary([original, secondProject()]);
    await tester.pumpWidget(helpers.testApp(repository));
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('dialogue-composer-input'));
    await tester.enterText(input, '第一部独有对白');
    await tester.pump();
    await tester.tap(find.byTooltip('发送对白'));
    await tester.pumpAndSettle();
    await tester.enterText(input, '第一部未发送草稿');
    await openProjects(tester);
    await tester.tap(find.byKey(const ValueKey('project:second-project')));
    await tester.pumpAndSettle();
    expect(find.text('第一部独有对白'), findsNothing);
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    await openProjects(tester);
    await tester.tap(find.byKey(ValueKey('project:${original.id}')));
    await tester.pumpAndSettle();
    expect((await repository.load()).scenes.single.lines.last.text, '第一部独有对白');
    await tester.drag(find.byType(ReorderableListView), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(find.text('第一部独有对白'), findsOneWidget);
    expect(repository.projects.last.toJson(), secondProject().toJson());
  });

  testWidgets(
      'save failure blocks switching without losing the current project',
      (tester) async {
    final original = ProjectData.demo();
    final repository = MemoryProjectLibrary([original, secondProject()]);
    await tester.pumpWidget(helpers.testApp(repository));
    await tester.pumpAndSettle();
    await openProjects(tester);
    repository.failSaves = true;
    await tester.tap(find.byKey(const ValueKey('project:second-project')));
    await tester.pumpAndSettle();
    expect(repository.activeId, original.id);
    expect(find.text('操作未完成，请检查本机保存状态后重试。'), findsOneWidget);
  });

  testWidgets('history defaults to the current project', (tester) async {
    final original = ProjectData.demo();
    final other = secondProject();
    final history = helpers.MemoryProjectHistoryRepository()
      ..entries.addAll([
        ProjectHistoryEntry(savedAt: DateTime.utc(2026), project: original),
        ProjectHistoryEntry(savedAt: DateTime.utc(2026), project: other),
      ]);
    await tester.pumpWidget(helpers.testApp(
        MemoryProjectLibrary([original, other]),
        historyRepository: history));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('对白历史记录'));
    await tester.pumpAndSettle();
    expect(find.text(other.name), findsNothing);
    await tester.tap(find.text('全部项目历史'));
    await tester.pumpAndSettle();
    expect(find.text(other.name), findsOneWidget);
  });

  testWidgets(
      'restoring another project keeps its revisions and active selection',
      (tester) async {
    final original = ProjectData.demo();
    final other = secondProject().copyWith(revision: 100, serverRevision: 80);
    final repository = MemoryProjectLibrary([original, other]);
    final history = helpers.MemoryProjectHistoryRepository()
      ..entries.add(ProjectHistoryEntry(
          savedAt: DateTime.utc(2026), project: secondProject()));
    await tester
        .pumpWidget(helpers.testApp(repository, historyRepository: history));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('对白历史记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部项目历史'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(other.name));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复').last);
    await tester.pumpAndSettle();
    final restored = await repository.load();
    expect(restored.id, other.id);
    expect(restored.revision, 101);
    expect(restored.serverRevision, 81);
    expect(repository.projects.first.toJson(), original.toJson());
    expect(
        history.entries.any((entry) => entry.project.revision == 100), isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
