import 'dart:io';

import 'package:dialogue_studio/main.dart';
import 'package:dialogue_studio/src/app_appearance.dart';
import 'package:dialogue_studio/src/project_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_screen_test.dart'
    show
        MemoryProjectRepository,
        MemoryProjectHistoryRepository,
        MemorySyncSettingsRepository;

class MemoryAppearanceStore implements AppearanceStore {
  ThemeMode mode = ThemeMode.light;
  bool failSaves = false;

  @override
  Future<ThemeMode> load() async => mode;

  @override
  Future<void> save(ThemeMode mode) async {
    if (failSaves) throw StateError('simulated storage failure');
    this.mode = mode;
  }
}

void main() {
  test('appearance survives a new store and controller', () async {
    final directory = await Directory.systemTemp.createTemp('dialogue-theme');
    addTearDown(() => directory.delete(recursive: true));
    final first = AppearanceController(
      JsonAppearanceStore(directoryProvider: () async => directory),
    );
    addTearDown(first.dispose);
    await first.load();
    expect(first.mode, ThemeMode.light);

    await first.setMode(ThemeMode.dark);
    final restored = AppearanceController(
      JsonAppearanceStore(directoryProvider: () async => directory),
    );
    addTearDown(restored.dispose);
    await restored.load();
    expect(restored.mode, ThemeMode.dark);

    await restored.setMode(ThemeMode.light);
    expect(
        await JsonAppearanceStore(directoryProvider: () async => directory)
            .load(),
        ThemeMode.light);
  });

  test('failed save keeps the last saved appearance and allows retry',
      () async {
    final store = MemoryAppearanceStore()..failSaves = true;
    final controller = AppearanceController(store);
    addTearDown(controller.dispose);
    await controller.load();

    await expectLater(controller.setMode(ThemeMode.dark), throwsStateError);
    expect(controller.mode, ThemeMode.light);
    expect(controller.saving, isFalse);

    store.failSaves = false;
    await controller.setMode(ThemeMode.dark);
    expect(controller.mode, ThemeMode.dark);
    expect(store.mode, ThemeMode.dark);
  });

  test('damaged preference falls back to day mode without touching the file',
      () async {
    final directory = await Directory.systemTemp.createTemp('dialogue-theme');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/dialogue_appearance.json');
    await file.writeAsString('{damaged');
    final controller = AppearanceController(
      JsonAppearanceStore(directoryProvider: () async => directory),
    );
    addTearDown(controller.dispose);
    await controller.load();

    expect(controller.mode, ThemeMode.light);
    expect(await file.readAsString(), '{damaged');
  });

  testWidgets('setting stays available after a failed save', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = MemoryAppearanceStore()..failSaves = true;
    final controller = AppearanceController(store);
    addTearDown(controller.dispose);
    await controller.load();
    await tester.pumpWidget(AppearanceScope(
      controller: controller,
      child: const MaterialApp(
        home: Scaffold(body: AppearanceSettingsTile()),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('appearance-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('夜间模式').last);
    await tester.pumpAndSettle();

    expect(find.text('外观设置保存失败，请重试。'), findsOneWidget);
    expect(controller.mode, ThemeMode.light);
    expect(tester.takeException(), isNull);
    store.failSaves = false;
    await tester.tap(find.byKey(const ValueKey('appearance-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('夜间模式').last);
    await tester.pumpAndSettle();
    expect(controller.mode, ThemeMode.dark);
  });

  testWidgets('settings tile changes app theme and restores it after relaunch',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = MemoryAppearanceStore();
    final repository = MemoryProjectRepository(ProjectData.demo());
    Widget app() => DialogueStudioApp(
          repository: repository,
          appearanceStore: store,
          historyRepository: MemoryProjectHistoryRepository(),
          syncSettingsRepository: MemorySyncSettingsRepository(),
        );
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('appearance-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('夜间模式').last);
    await tester.pumpAndSettle();

    expect(store.mode, ThemeMode.dark);
    expect(Theme.of(tester.element(find.text('设置').first)).brightness,
        Brightness.dark);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    final dialogue = find.text('你看，这里还少一把椅子。');
    expect(tester.widget<Text>(dialogue).style!.color!.computeLuminance(),
        greaterThan(0.6));
    expect(
        tester
            .element(dialogue)
            .findAncestorWidgetOfExactType<Material>()!
            .color!
            .computeLuminance(),
        lessThan(0.1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark);
    expect(find.text('读书会开场前'), findsWidgets);
  });
}
