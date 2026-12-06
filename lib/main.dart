import 'package:flutter/material.dart';

import 'src/app_appearance.dart';
import 'src/project_history.dart';
import 'src/project_store.dart';
import 'src/sync_settings.dart';
import 'src/workspace_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DialogueStudioApp());
}

class DialogueStudioApp extends StatefulWidget {
  const DialogueStudioApp({
    super.key,
    this.repository,
    this.appearanceStore,
    this.historyRepository,
    this.syncSettingsRepository,
  });

  final ProjectRepository? repository;
  final AppearanceStore? appearanceStore;
  final ProjectHistoryRepository? historyRepository;
  final SyncSettingsRepository? syncSettingsRepository;

  @override
  State<DialogueStudioApp> createState() => _DialogueStudioAppState();
}

class _DialogueStudioAppState extends State<DialogueStudioApp> {
  late final ProjectRepository _repository =
      widget.repository ?? JsonProjectStore();
  late final AppearanceController _appearance =
      AppearanceController(widget.appearanceStore ?? JsonAppearanceStore());
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _loadAppearance();
  }

  Future<void> _loadAppearance() async {
    await _appearance.load();
    if (mounted) setState(() => _ready = true);
  }

  @override
  void dispose() {
    _appearance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppearanceScope(
        controller: _appearance,
        child: AnimatedBuilder(
          animation: _appearance,
          builder: (context, _) => MaterialApp(
            title: '对白间',
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(Brightness.light),
            darkTheme: buildAppTheme(Brightness.dark),
            themeMode: _appearance.mode,
            home: _ready
                ? WorkspaceScreen(
                    repository: _repository,
                    historyRepository: widget.historyRepository,
                    syncSettingsRepository: widget.syncSettingsRepository,
                  )
                : const Scaffold(
                    body: Center(child: CircularProgressIndicator()),
                  ),
          ),
        ),
      );
}
