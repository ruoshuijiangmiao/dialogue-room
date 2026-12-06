import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

abstract interface class AppearanceStore {
  Future<ThemeMode> load();
  Future<void> save(ThemeMode mode);
}

class JsonAppearanceStore implements AppearanceStore {
  JsonAppearanceStore({Future<Directory> Function()? directoryProvider})
      : _directoryProvider =
            directoryProvider ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _directoryProvider;

  Future<File> get _file async => File(path.join(
        (await _directoryProvider()).path,
        'dialogue_appearance.json',
      ));

  @override
  Future<ThemeMode> load() async {
    final file = await _file;
    if (!await file.exists()) return ThemeMode.light;
    final data = jsonDecode(await file.readAsString());
    if (data is! Map || data['themeMode'] is! String) {
      throw const FormatException('Invalid appearance settings');
    }
    return data['themeMode'] == 'dark' ? ThemeMode.dark : ThemeMode.light;
  }

  @override
  Future<void> save(ThemeMode mode) async {
    final file = await _file;
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      jsonEncode({'themeMode': mode == ThemeMode.dark ? 'dark' : 'light'}),
      flush: true,
    );
    await temporary.rename(file.path);
  }
}

class AppearanceController extends ChangeNotifier {
  AppearanceController(this.store);

  final AppearanceStore store;
  ThemeMode _mode = ThemeMode.light;
  bool _saving = false;
  bool _disposed = false;

  ThemeMode get mode => _mode;
  bool get saving => _saving;

  Future<void> load() async {
    try {
      _mode = await store.load();
    } on Object {
      // A missing or damaged preference must not prevent opening the project.
      _mode = ThemeMode.light;
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> setMode(ThemeMode mode) async {
    if (_saving || mode == _mode || _disposed) return;
    _saving = true;
    notifyListeners();
    try {
      await store.save(mode);
      _mode = mode;
    } finally {
      _saving = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class AppearanceScope extends InheritedNotifier<AppearanceController> {
  const AppearanceScope({
    super.key,
    required AppearanceController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppearanceController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.notifier;
}

class AppearanceSettingsTile extends StatelessWidget {
  const AppearanceSettingsTile({super.key});

  @override
  Widget build(BuildContext context) {
    final appearance = AppearanceScope.maybeOf(context);
    if (appearance == null) return const SizedBox.shrink();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(appearance.mode == ThemeMode.dark
          ? Icons.dark_mode_outlined
          : Icons.light_mode_outlined),
      title: const Text('外观模式'),
      trailing: DropdownButton<ThemeMode>(
        key: const ValueKey('appearance-mode'),
        value: appearance.mode,
        items: const [
          DropdownMenuItem(value: ThemeMode.light, child: Text('日间模式')),
          DropdownMenuItem(value: ThemeMode.dark, child: Text('夜间模式')),
        ],
        onChanged: appearance.saving
            ? null
            : (mode) async {
                if (mode == null) return;
                try {
                  await appearance.setMode(mode);
                } on Object {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('外观设置保存失败，请重试。')),
                    );
                  }
                }
              },
      ),
    );
  }
}

/// Colors shared by the existing workspace in both appearance modes.
class WorkspacePalette {
  const WorkspacePalette({
    required this.green,
    required this.ink,
    required this.muted,
    required this.line,
    required this.panel,
    required this.subtle,
    required this.bubble,
    required this.narration,
  });

  final Color green;
  final Color ink;
  final Color muted;
  final Color line;
  final Color panel;
  final Color subtle;
  final Color bubble;
  final Color narration;

  static WorkspacePalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? const WorkspacePalette(
              green: Color(0xFF8BCFA6),
              ink: Color(0xFFE1E9E2),
              muted: Color(0xFFA8B6AC),
              line: Color(0xFF39463D),
              panel: Color(0xFF1C2520),
              subtle: Color(0xFF151D18),
              bubble: Color(0xFF28382E),
              narration: Color(0xFF243029),
            )
          : const WorkspacePalette(
              green: Color(0xFF39785B),
              ink: Color(0xFF202923),
              muted: Color(0xFF77817B),
              line: Color(0xFFE7ECE8),
              panel: Colors.white,
              subtle: Color(0xFFF4F6F5),
              bubble: Color(0xFFE6F0E9),
              narration: Color(0xFFF1F4F2),
            );
}

ThemeData buildAppTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF39785B),
    brightness: brightness,
    surface: dark ? const Color(0xFF1C2520) : Colors.white,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor:
        dark ? const Color(0xFF151D18) : const Color(0xFFF4F6F5),
    fontFamily: 'Microsoft YaHei UI',
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF243029) : const Color(0xFFF4F6F5),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
    ),
  );
}
