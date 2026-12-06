import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'file_export.dart';
import 'app_appearance.dart';
import 'character_editor.dart';
import 'story_navigation.dart';
import 'lan_sync.dart';
import 'navigation_item_actions.dart';
import 'project_history.dart';
import 'project_data.dart';
import 'project_store.dart';
import 'project_manager_dialog.dart';
import 'sync_settings.dart';
import 'sync_overwrite_dialog.dart';

export 'character_editor.dart' show CharacterAvatar, CharacterEditorDialog;

enum _SceneExportFormat { markdown, plainText }

class WorkspaceScreen extends StatefulWidget {
  const WorkspaceScreen({
    super.key,
    required this.repository,
    this.syncClientFactory,
    this.syncSettingsRepository,
    this.historyRepository,
    this.fileExporter,
  });

  final ProjectRepository repository;
  final ProjectSyncClient Function(String address, String connectionCode)?
      syncClientFactory;
  final SyncSettingsRepository? syncSettingsRepository;
  final ProjectHistoryRepository? historyRepository;
  final TextFileExporter? fileExporter;

  @override
  State<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<WorkspaceScreen> {
  ProjectData? _project;
  SyncSettings _syncSettings = const SyncSettings();
  List<ProjectHistoryEntry> _historyEntries = const [];
  String? _historyLoadError;
  Timer? _historyTimer;
  String? _selectedSceneId;
  String? _selectedCharacterId;
  String? _storyTargetLineId;
  int _storyJumpSerial = 0;
  final _sceneDrafts = <String, String>{};
  String _navigationSection = 'scenes';
  String _saveState = '正在打开';
  bool _previewMode = false;
  bool _loading = true;
  bool _loadFailed = false;
  LocalSyncHost? _syncHost;
  ProjectSyncClient? _syncClient;
  List<String> _hostAddresses = const [];
  ProjectData? _conflictProject;
  String _syncState = '未连接';
  int _saveRevision = 0;
  Future<void> _saveQueue = Future<void>.value();
  Future<void> _syncQueue = Future<void>.value();
  bool _syncRequested = false;
  bool _syncLoopRunning = false;
  bool _changingSync = false;
  bool _changingProject = false;
  int _projectEpoch = 0;
  int _hostEpoch = 0;
  late final ProjectHistoryRepository _historyRepository =
      widget.historyRepository ?? JsonProjectHistoryStore();

  SceneData? get _scene {
    final project = _project;
    if (project == null) return null;
    for (final scene in project.scenes) {
      if (scene.id == _selectedSceneId) return scene;
    }
    return project.scenes.isEmpty ? null : project.scenes.first;
  }

  CharacterProfile? get _selectedCharacter {
    final project = _project;
    if (project == null) return null;
    for (final character in project.characters) {
      if (character.id == _selectedCharacterId) return character;
    }
    if (project.characters.isEmpty) return null;
    return project.characters.first;
  }

  @override
  void initState() {
    super.initState();
    _loadProject();
    _loadSyncSettings();
  }

  SyncSettingsRepository get _syncSettingsRepository =>
      widget.syncSettingsRepository ?? JsonSyncSettingsStore();

  TextFileExporter get _fileExporter =>
      widget.fileExporter ?? MethodChannelTextFileExporter();

  Future<void> _loadSyncSettings() async {
    try {
      final settings = await _syncSettingsRepository.load();
      if (mounted) {
        setState(() => _syncSettings = settings);
        _configureHistoryTimer();
      }
    } catch (_) {
      // Sync settings are optional; a read failure must not block project access.
    }
  }

  Future<void> _loadProject() async {
    try {
      final project = await widget.repository.load();
      List<ProjectHistoryEntry> history = const [];
      String? historyError;
      try {
        history = await _historyRepository.load();
      } catch (_) {
        historyError = '历史记录无法读取；项目内容仍可正常使用。';
      }
      if (!mounted) return;
      setState(() {
        _project = project;
        _selectedSceneId = project.scenes.firstOrNull?.id;
        _selectedCharacterId = project.characters.firstOrNull?.id;
        _saveState = '已保存到本机';
        _historyEntries = history;
        _historyLoadError = historyError;
        _loading = false;
      });
      _configureHistoryTimer();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadFailed = true;
        _loading = false;
        _saveState = '打开失败';
      });
    }
  }

  void _configureHistoryTimer() {
    _historyTimer?.cancel();
    if (!mounted || _changingProject) return;
    final minutes = _syncSettings.autoSaveIntervalMinutes;
    if (minutes <= 0) return;
    _historyTimer = Timer.periodic(Duration(minutes: minutes), (_) {
      unawaited(_saveHistorySnapshot());
    });
  }

  Future<bool> _saveHistorySnapshot({
    ProjectData? project,
    bool force = false,
  }) async {
    final current = project ?? _project;
    if (current == null || (!force && _hasHistorySnapshot(current))) {
      return false;
    }
    final entry =
        ProjectHistoryEntry(savedAt: DateTime.now(), project: current);
    try {
      await _historyRepository.add(entry);
    } on Object {
      if (mounted) {
        setState(() => _historyLoadError = '历史记录无法保存；当前对白仍保存在项目文件中。');
      }
      return false;
    }
    if (!mounted) return true;
    setState(() {
      _historyEntries = [entry, ..._historyEntries];
      _historyLoadError = null;
    });
    return true;
  }

  bool _hasHistorySnapshot(ProjectData project) => _historyEntries.any(
        (entry) =>
            entry.project.id == project.id &&
            jsonEncode(entry.project.toJson()) == jsonEncode(project.toJson()),
      );

  String _projectSignature(ProjectData project) =>
      '${project.id}:${project.revision}:${project.serverRevision}:'
      '${jsonEncode(project.toJson())}';

  Future<bool> _ensureHistorySnapshot(ProjectData project) async {
    return _saveHistorySnapshot(project: project, force: true);
  }

  Future<void> _updateSyncSettings(SyncSettings settings) async {
    await _syncSettingsRepository.save(settings);
    if (!mounted) return;
    setState(() => _syncSettings = settings);
    _configureHistoryTimer();
  }

  Future<void> _enqueueRepositorySave(Future<void> Function() operation) {
    final queued = _saveQueue.then((_) => operation());
    // Keep the queue usable after a failed write. The caller still receives the
    // original error so it can update the visible save/sync state.
    _saveQueue = queued.catchError((Object _) {});
    return queued;
  }

  Future<void> _saveAsCurrent(ProjectData project) async {
    final repository = widget.repository;
    if (repository is ProjectLibraryRepository) {
      await repository.saveAndSelect(project);
    } else {
      await repository.save(project);
    }
  }

  Future<ProjectData?> _preserveStoredTarget(ProjectData incoming) async {
    final repository = widget.repository;
    if (repository is! ProjectLibraryRepository ||
        incoming.id == _project?.id) {
      return null;
    }
    final projects = await repository.listProjects();
    for (final project in projects) {
      if (project.id == incoming.id) {
        if (!await _ensureHistorySnapshot(project)) {
          throw StateError('Could not preserve the existing project.');
        }
        return project;
      }
    }
    return null;
  }

  void _setActiveProject(ProjectData project) {
    _sceneDrafts.clear();
    _storyTargetLineId = null;
    ++_storyJumpSerial;
    ++_saveRevision;
    ++_projectEpoch;
    _project = project;
    _selectedSceneId = project.scenes.firstOrNull?.id;
    _selectedCharacterId = project.characters.firstOrNull?.id;
    _navigationSection = 'scenes';
    _previewMode = false;
    _conflictProject = null;
    _saveState = '已保存到本机';
  }

  Future<void> _changeProject(Future<ProjectData> Function() select) async {
    if (_changingProject || _changingSync) {
      throw StateError('A project operation is already running.');
    }
    setState(() {
      _changingProject = true;
      _changingSync = true;
      _syncRequested = false;
      _syncClient = null;
      ++_hostEpoch;
      _syncState = '未连接';
    });
    _historyTimer?.cancel();
    try {
      await _stopSharing();
      await _syncQueue;
      await _enqueueRepositorySave(() async {
        final current = _project;
        if (current == null) throw StateError('No project is open.');
        // Retry the in-memory contents even if a previous queued save failed.
        await widget.repository.save(current);
        final selected = await select();
        if (mounted) setState(() => _setActiveProject(selected));
      });
    } catch (_) {
      if (mounted) setState(() => _saveState = '项目切换未完成');
      rethrow;
    } finally {
      _changingProject = false;
      _changingSync = false;
      _configureHistoryTimer();
    }
  }

  Future<void> _showProjects() async {
    final repository = widget.repository;
    if (repository is! ProjectLibraryRepository) return;
    try {
      await _saveQueue;
      final projects = await repository.listProjects();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => ProjectManagerDialog(
          projects: projects,
          activeProjectId: _project!.id,
          onSelect: (id) => _changeProject(() => repository.selectProject(id)),
          onCreate: (name) =>
              _changeProject(() => repository.createProject(name)),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('项目列表无法读取，请检查本机保存状态。')));
    }
  }

  void _commit(ProjectData updated) {
    if (_changingProject || updated.id != _project?.id) return;
    final revision = ++_saveRevision;
    final isWindowsHost = Theme.of(context).platform == TargetPlatform.windows;
    final project = updated.copyWith(
      serverRevision: isWindowsHost
          ? (_project?.serverRevision ?? updated.serverRevision) + 1
          : updated.serverRevision,
      syncedRevision: isWindowsHost ? updated.revision : updated.syncedRevision,
    );
    setState(() {
      _project = project;
      _saveState = '正在保存';
    });
    final operation =
        _enqueueRepositorySave(() => widget.repository.save(project));
    operation.then((_) {
      if (!mounted || revision != _saveRevision) return;
      setState(() => _saveState = '已保存到本机');
      _syncCurrentProject();
    }, onError: (Object _) {
      if (!mounted || revision != _saveRevision) return;
      setState(() => _saveState = '保存失败');
    });
  }

  Future<void> _startSharing() async {
    final epoch = ++_hostEpoch;
    void checkHost() {
      if (!mounted || _changingProject || epoch != _hostEpoch) {
        throw StateError('The shared project is no longer active.');
      }
    }

    final host = LocalSyncHost(
      readProject: () async {
        checkHost();
        return _project ?? await widget.repository.load();
      },
      writeProject: (project) =>
          _acceptRemoteProject(project, checkHost: checkHost),
      replaceProject: (project, expected) => _acceptRemoteProject(project,
          expected: expected, checkHost: checkHost),
    );
    try {
      await host.start();
      final addresses = await LocalSyncHost.localAddresses();
      if (!mounted || _changingProject || epoch != _hostEpoch) {
        await host.close();
        return;
      }
      setState(() {
        _syncHost = host;
        _hostAddresses = addresses;
        _syncState = '局域网共享中';
      });
    } catch (_) {
      await host.close();
      rethrow;
    }
  }

  Future<void> _stopSharing() async {
    ++_hostEpoch;
    final host = _syncHost;
    await host?.close();
    if (!mounted) return;
    setState(() {
      _syncHost = null;
      _hostAddresses = const [];
      _syncState = '未连接';
    });
  }

  Future<void> _acceptRemoteProject(ProjectData project,
      {ProjectData? expected, required void Function() checkHost}) async {
    final operation = _enqueueRepositorySave(() async {
      checkHost();
      final current = _project;
      if (current == null ||
          (expected == null && current.id != project.id) ||
          project.serverRevision != current.serverRevision + 1 ||
          (expected != null &&
              _projectSignature(current) != _projectSignature(expected))) {
        throw SyncConflict(current ?? await widget.repository.load());
      }
      final currentSignature = _projectSignature(current);
      if (!await _ensureHistorySnapshot(current)) {
        throw StateError('Could not preserve the host project history.');
      }
      await _preserveStoredTarget(project);
      checkHost();
      final latest = _project;
      if (latest == null || _projectSignature(latest) != currentSignature) {
        throw SyncConflict(latest ?? current);
      }
      await widget.repository.save(current);
      await _saveAsCurrent(project);
      final latestAfterWrite = _project;
      if (latestAfterWrite == null ||
          _projectSignature(latestAfterWrite) != currentSignature) {
        final preserved = latestAfterWrite ?? current;
        await _saveAsCurrent(preserved);
        throw SyncConflict(preserved);
      }
      if (!mounted) return;
      setState(() {
        if (current.id != project.id) {
          _setActiveProject(project);
        } else {
          _project = project;
        }
        _saveState = '已保存到本机';
        _syncState = '局域网客户端已更新';
      });
    });
    await operation;
  }

  Future<bool?> _connectToHost(
      String address, String connectionCode, SyncDirection direction) async {
    final client = (widget.syncClientFactory ?? LocalSyncClient.new)(
        address, connectionCode.trim());
    final transferred = await _overwriteFromClient(client, direction);
    if (!transferred) return null;
    var hostRemembered = false;
    try {
      final uri = client.baseUri;
      final savedAddress = Uri(
        scheme: uri.scheme,
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
      ).toString();
      final settings = _syncSettings.rememberHost(
        SavedSyncHost(name: uri.host, address: savedAddress),
      );
      await _syncSettingsRepository.save(settings);
      if (mounted) setState(() => _syncSettings = settings);
      hostRemembered = true;
    } catch (_) {
      hostRemembered = false;
    }
    return hostRemembered;
  }

  Future<bool> _overwriteFromClient(
      ProjectSyncClient client, SyncDirection direction) async {
    if (_changingSync) return false;
    _changingSync = true;
    _syncRequested = false;
    try {
      await _syncQueue;
      _syncRequested = false;
      await _saveQueue;
      final local = _project;
      if (!mounted || local == null) return false;
      final snapshot = await client.readProject();
      if (!mounted) return false;
      final confirmed = await confirmProjectOverwrite(context,
          local: local, remote: snapshot.project, direction: direction);
      if (!confirmed || !mounted) return false;
      if (!await _ensureHistorySnapshot(local)) {
        throw StateError('Could not preserve local project history.');
      }
      await _enqueueRepositorySave(() async {
        void checkLocal() {
          if (_project == null ||
              _projectSignature(_project!) != _projectSignature(local)) {
            throw StateError('The local project changed during confirmation.');
          }
        }

        checkLocal();
        final ProjectData saved;
        if (direction == SyncDirection.androidToPc) {
          saved = await client.replaceProject(local,
              baseRevision: snapshot.revision,
              baseProjectId: snapshot.project.id);
        } else {
          final latest = await client.readProject();
          if (_projectSignature(latest.project) !=
              _projectSignature(snapshot.project)) {
            throw SyncConflict(latest.project);
          }
          saved = snapshot.project.copyWith(
            serverRevision: snapshot.revision,
            syncedRevision: snapshot.project.revision,
          );
        }
        checkLocal();
        await _preserveStoredTarget(saved);
        checkLocal();
        await widget.repository.save(local);
        await _saveAsCurrent(saved);
        if (_project == null ||
            _projectSignature(_project!) != _projectSignature(local)) {
          await _saveAsCurrent(_project ?? local);
          throw StateError('The local project changed during the save.');
        }
        if (!mounted) return;
        setState(() {
          _syncClient = client;
          _conflictProject = null;
          _setActiveProject(saved);
          _saveState = '已保存到本机';
          _syncState = '已同步';
        });
      });
      return true;
    } finally {
      _changingSync = false;
    }
  }

  void _syncCurrentProject() {
    if (_changingSync || _syncClient == null || _conflictProject != null) {
      return;
    }
    _syncRequested = true;
    if (_syncLoopRunning) return;
    _syncLoopRunning = true;
    _syncQueue = _syncQueue.then((_) async {
      while (_syncRequested &&
          !_changingSync &&
          _syncClient != null &&
          _conflictProject == null) {
        _syncRequested = false;
        final client = _syncClient;
        final project = _project;
        if (client == null || project == null || _conflictProject != null) {
          break;
        }
        if (mounted) setState(() => _syncState = '正在同步');
        try {
          final saved = await client.writeProject(project,
              baseRevision: project.serverRevision);
          if (!mounted) break;
          var shouldSyncAgain = false;
          await _enqueueRepositorySave(() async {
            final latest = _project;
            if (!mounted ||
                latest == null ||
                !identical(_syncClient, client) ||
                latest.id != project.id) {
              return;
            }
            final synchronized = latest.copyWith(
              serverRevision: saved.serverRevision,
              syncedRevision: project.revision,
            );
            shouldSyncAgain = latest.revision != project.revision;
            setState(() {
              _project = synchronized;
              _syncState = latest.revision == project.revision ? '已同步' : '正在同步';
            });
            await widget.repository.save(synchronized);
          });
          if (shouldSyncAgain) _syncRequested = true;
        } on SyncConflict catch (conflict) {
          if (!mounted || !identical(_syncClient, client)) break;
          setState(() {
            _conflictProject = conflict.remoteProject;
            _syncState = '有冲突';
          });
          break;
        } catch (_) {
          _syncRequested = false;
          if (mounted && identical(_syncClient, client)) {
            setState(() => _syncState = '离线草稿');
          }
          break;
        }
      }
      _syncLoopRunning = false;
    }).catchError((Object _) {
      _syncLoopRunning = false;
      if (mounted && _syncClient != null) {
        setState(() => _syncState = '离线草稿');
      }
    });
  }

  Future<void> _reloadRemoteProject() async {
    final client = _syncClient;
    if (client == null || _conflictProject == null) return;
    await _overwriteFromClient(client, SyncDirection.pcToAndroid);
  }

  Future<void> _copyLocalDraft() async {
    final project = _project;
    if (project == null) return;
    final output = project.scenes
        .map((scene) => exportSceneAsMarkdown(project, scene))
        .join('\n\n---\n\n');
    await Clipboard.setData(
        ClipboardData(text: '# ${project.name}\n\n$output'));
  }

  Future<void> _showSyncSettings() async {
    final initialAddress = _syncClient?.baseUri.toString() ?? '';
    var direction = _syncSettings.syncDirection;
    var working = false;
    var error = '';
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _SyncDialogControllers(
        initialAddress: initialAddress,
        builder: (context, address, connectionCode) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('局域网同步'),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (Theme.of(context).platform ==
                          TargetPlatform.windows) ...[
                        Text(
                            _syncHost?.isRunning == true
                                ? '本机正在共享项目'
                                : '本机可作为 Windows 主机',
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 12),
                        if (_syncHost?.isRunning == true) ...[
                          for (final ip in _hostAddresses)
                            SelectableText('http://$ip:${_syncHost!.boundPort}',
                                style: const TextStyle(fontSize: 13)),
                          if (_hostAddresses.isEmpty)
                            const Text('暂未找到局域网 IPv4 地址，请确认电脑已连接 Wi-Fi 或网线。'),
                          const SizedBox(height: 10),
                          Row(children: [
                            const Text('连接码', style: TextStyle(fontSize: 13)),
                            const SizedBox(width: 8),
                            Expanded(
                                child: SelectableText(_syncHost!.connectionCode,
                                    style: const TextStyle(
                                        fontSize: 12,
                                        fontFamily: 'monospace'))),
                            IconButton(
                              tooltip: '复制连接码',
                              onPressed: () => Clipboard.setData(ClipboardData(
                                  text: _syncHost!.connectionCode)),
                              icon: const Icon(Icons.copy_rounded, size: 18),
                            ),
                          ]),
                          Text('仅在需要手机访问时开启；连接码只用于同一局域网。',
                              style: TextStyle(
                                  fontSize: 11,
                                  color: WorkspacePalette.of(context).muted)),
                        ] else
                          const Text('开启后，手机可通过同一 Wi-Fi 网络读取和修改当前项目。'),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: working
                              ? null
                              : () async {
                                  setDialogState(() {
                                    working = true;
                                    error = '';
                                  });
                                  try {
                                    if (_syncHost?.isRunning == true) {
                                      await _stopSharing();
                                    } else {
                                      await _startSharing();
                                    }
                                  } catch (exception) {
                                    error = '无法开启共享：$exception';
                                  }
                                  if (dialogContext.mounted) {
                                    setDialogState(() => working = false);
                                  }
                                },
                          icon: Icon(_syncHost?.isRunning == true
                              ? Icons.stop_rounded
                              : Icons.wifi_tethering_rounded),
                          label: Text(_syncHost?.isRunning == true
                              ? '关闭局域网共享'
                              : '开启局域网共享'),
                        ),
                      ] else ...[
                        if (_syncSettings.savedHosts.isNotEmpty) ...[
                          const Text('已保存的设备',
                              style: TextStyle(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 6),
                          for (final host in _syncSettings.savedHosts)
                            ListTile(
                              key: ValueKey('saved-host:${host.address}'),
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(Icons.computer_rounded,
                                  color: WorkspacePalette.of(context).muted),
                              title: Text(host.name,
                                  maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(_displaySyncAddress(host.address)),
                              onTap: () {
                                address.text = host.address;
                                connectionCode.clear();
                                setDialogState(() => error = '');
                              },
                              trailing: IconButton(
                                tooltip: '删除已保存设备',
                                onPressed: working
                                    ? null
                                    : () async {
                                        final settings = _syncSettings
                                            .removeHost(host.address);
                                        try {
                                          await _syncSettingsRepository
                                              .save(settings);
                                          if (mounted) {
                                            setState(
                                                () => _syncSettings = settings);
                                          }
                                          if (dialogContext.mounted) {
                                            setDialogState(() => error = '');
                                          }
                                        } catch (_) {
                                          if (dialogContext.mounted) {
                                            setDialogState(
                                                () => error = '无法删除设备记录。');
                                          }
                                        }
                                      },
                                icon: const Icon(Icons.close_rounded, size: 18),
                              ),
                            ),
                          const SizedBox(height: 12),
                        ],
                        TextField(
                          key: const ValueKey('sync-address-input'),
                          controller: address,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            labelText: 'Windows 主机地址',
                            hintText: '例如 192.168.1.20:47821',
                            prefixIcon: Icon(Icons.lan_outlined),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          key: const ValueKey('sync-code-input'),
                          controller: connectionCode,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: const InputDecoration(
                              labelText: '连接码',
                              prefixIcon: Icon(Icons.key_outlined)),
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<SyncDirection>(
                          key: const ValueKey('sync-direction'),
                          initialValue: direction,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: '覆盖方向'),
                          items: const [
                            DropdownMenuItem(
                                value: SyncDirection.pcToAndroid,
                                child: Text('PC 覆盖安卓')),
                            DropdownMenuItem(
                                value: SyncDirection.androidToPc,
                                child: Text('安卓覆盖 PC')),
                          ],
                          onChanged: working
                              ? null
                              : (selected) async {
                                  if (selected == null) return;
                                  setDialogState(() => direction = selected);
                                  try {
                                    await _updateSyncSettings(_syncSettings
                                        .copyWith(syncDirection: selected));
                                  } catch (_) {
                                    error = '无法记住覆盖方向，本次选择仍有效。';
                                  }
                                  if (dialogContext.mounted) {
                                    setDialogState(() {});
                                  }
                                },
                        ),
                        const SizedBox(height: 12),
                        Text(
                            _syncClient == null
                                ? '先查看两端项目并确认覆盖，之后的修改会自动同步。'
                                : '当前状态：$_syncState',
                            style: TextStyle(
                                fontSize: 12,
                                color: WorkspacePalette.of(context).muted)),
                        if (_conflictProject != null) ...[
                          const SizedBox(height: 14),
                          Text('主机上的项目已更新。你的本地草稿仍保留在本机。',
                              style: TextStyle(
                                  color: Theme.of(context).colorScheme.tertiary,
                                  fontSize: 13)),
                          const SizedBox(height: 8),
                          Wrap(spacing: 8, runSpacing: 8, children: [
                            OutlinedButton.icon(
                              onPressed: () async {
                                await _copyLocalDraft();
                                if (dialogContext.mounted) {
                                  setDialogState(
                                      () => error = '本地场景已复制为 Markdown。');
                                }
                              },
                              icon:
                                  const Icon(Icons.copy_all_outlined, size: 17),
                              label: const Text('复制本地草稿'),
                            ),
                            TextButton(
                              onPressed: working
                                  ? null
                                  : () async {
                                      setDialogState(() => working = true);
                                      try {
                                        await _reloadRemoteProject();
                                      } on SyncConflict {
                                        error = '项目已变化，请重新确认覆盖。';
                                      } catch (_) {
                                        if (dialogContext.mounted) {
                                          setDialogState(() =>
                                              error = '覆盖未完成，请检查两端项目和历史记录。');
                                        }
                                      }
                                      if (dialogContext.mounted) {
                                        setDialogState(() => working = false);
                                      }
                                    },
                              child: const Text('载入主机版本'),
                            ),
                          ]),
                        ],
                        const SizedBox(height: 14),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          FilledButton.icon(
                            onPressed: working
                                ? null
                                : () async {
                                    setDialogState(() {
                                      working = true;
                                      error = '';
                                    });
                                    try {
                                      final remembered = await _connectToHost(
                                          address.text,
                                          connectionCode.text,
                                          direction);
                                      error = remembered == null
                                          ? '已取消覆盖。'
                                          : remembered
                                              ? '已连接，已按所选方向覆盖项目。'
                                              : '覆盖已完成，但设备地址未能保存。';
                                    } on SyncConflict {
                                      error = '项目已变化，请重新确认覆盖。';
                                    } on HttpException catch (exception) {
                                      error = '无法覆盖：${exception.message}';
                                    } catch (_) {
                                      error = '覆盖未完成，请检查两端项目和历史记录。';
                                    }
                                    if (dialogContext.mounted) {
                                      setDialogState(() => working = false);
                                    }
                                  },
                            icon: const Icon(Icons.link_rounded),
                            label: Text(working ? '正在连接…' : '连接并确认覆盖'),
                          ),
                          if (_syncClient != null) ...[
                            const SizedBox(width: 8),
                            IconButton(
                              tooltip: '立即同步本地草稿',
                              onPressed: _conflictProject != null || working
                                  ? null
                                  : () {
                                      _syncCurrentProject();
                                      setDialogState(() => error = '正在同步本地修改…');
                                    },
                              icon: const Icon(Icons.sync_rounded),
                            ),
                          ],
                          if (_syncClient != null) ...[
                            const SizedBox(width: 8),
                            IconButton(
                              tooltip: '断开连接',
                              onPressed: working
                                  ? null
                                  : () async {
                                      setDialogState(() => working = true);
                                      await _syncQueue;
                                      _syncRequested = false;
                                      setState(() {
                                        _syncClient = null;
                                        _syncState = '未连接';
                                      });
                                      if (dialogContext.mounted) {
                                        setDialogState(() => working = false);
                                      }
                                    },
                              icon: const Icon(Icons.link_off_rounded),
                            ),
                          ],
                        ]),
                      ],
                      if (error.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(error,
                            style: TextStyle(
                                fontSize: 12,
                                color: error.startsWith('连接失败') ||
                                        error.startsWith('无法') ||
                                        error.startsWith('覆盖未完成') ||
                                        error.startsWith('项目已变化')
                                    ? Theme.of(context).colorScheme.error
                                    : WorkspacePalette.of(context).green)),
                      ],
                    ]),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('完成'))
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showHistory() async {
    List<ProjectHistoryEntry> entries;
    try {
      entries = await _historyRepository.load();
    } catch (_) {
      entries = _historyEntries;
      _historyLoadError = '历史记录文件无法读取；无法显示或保存新历史。';
    }
    if (!mounted) return;
    setState(() => _historyEntries = entries);
    var allProjects = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, update) {
        final visible = entries
            .where((entry) => allProjects || entry.project.id == _project?.id)
            .toList();
        return AlertDialog(
          title: const Text('对白历史记录'),
          content: SizedBox(
            width: 440,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('全部项目历史'),
                value: allProjects,
                onChanged: (value) => update(() => allProjects = value),
              ),
              if (_historyLoadError != null) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _historyLoadError!,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.tertiary),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (visible.isEmpty)
                const Align(
                    alignment: Alignment.centerLeft, child: Text('还没有保存的历史记录。'))
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: visible.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final entry = visible[index];
                      final time = entry.savedAt.toLocal();
                      final timestamp =
                          '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')} ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
                      return ListTile(
                        title: Text(entry.project.name),
                        subtitle: Text(
                            '$timestamp · ${entry.project.scenes.length} 个场景'),
                        trailing: const Icon(Icons.restore_rounded),
                        onTap: () async {
                          final confirmed = await showDialog<bool>(
                            context: dialogContext,
                            builder: (confirmContext) => AlertDialog(
                              title: const Text('恢复这份历史记录？'),
                              content: Text(entry.project.id == _project?.id
                                  ? '当前项目会先另存为历史记录，恢复后会作为一次新的修改保存。'
                                  : '将恢复并切换到这份记录所属的项目，先保存相关项目的历史。局域网连接会断开。'),
                              actions: [
                                TextButton(
                                    onPressed: () =>
                                        Navigator.pop(confirmContext, false),
                                    child: const Text('取消')),
                                FilledButton(
                                    onPressed: () =>
                                        Navigator.pop(confirmContext, true),
                                    child: const Text('恢复')),
                              ],
                            ),
                          );
                          if (confirmed == true && mounted) {
                            try {
                              await _restoreHistory(entry);
                              if (dialogContext.mounted) {
                                Navigator.pop(dialogContext);
                              }
                            } catch (_) {
                              if (dialogContext.mounted) {
                                ScaffoldMessenger.of(dialogContext)
                                    .showSnackBar(
                                  const SnackBar(
                                      content: Text('历史记录恢复失败，当前项目未改变。')),
                                );
                              }
                            }
                          }
                        },
                      );
                    },
                  ),
                ),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('关闭')),
          ],
        );
      }),
    );
  }

  Future<void> _restoreHistory(ProjectHistoryEntry entry) async {
    final current = _project;
    if (current == null) return;
    final isHost = Theme.of(context).platform == TargetPlatform.windows;
    if (!await _ensureHistorySnapshot(current)) {
      throw StateError('无法保存当前项目历史记录');
    }
    final storedTarget = await _preserveStoredTarget(entry.project);
    final versionBase = entry.project.id == current.id
        ? current
        : storedTarget ?? entry.project;
    if (entry.project.id != current.id) {
      _syncClient = null;
      _syncRequested = false;
      await _stopSharing();
      await _syncQueue;
    }
    final restored = entry.project.copyWith(
      revision: versionBase.revision + 1,
      serverRevision: versionBase.serverRevision + (isHost ? 1 : 0),
      syncedRevision:
          isHost ? versionBase.revision + 1 : versionBase.syncedRevision,
    );
    await _enqueueRepositorySave(() async {
      final latest = _project;
      if (latest == null ||
          latest.id != current.id ||
          jsonEncode(latest.toJson()) != jsonEncode(current.toJson())) {
        throw StateError('The project changed while history was being saved.');
      }
      await widget.repository.save(current);
      await _saveAsCurrent(restored);
      final latestAfterSave = _project;
      if (latestAfterSave == null ||
          latestAfterSave.id != current.id ||
          jsonEncode(latestAfterSave.toJson()) !=
              jsonEncode(current.toJson())) {
        final preserved = latestAfterSave ?? current;
        await _saveAsCurrent(preserved);
        throw StateError(
            'The project changed while history was being restored.');
      }
      if (!mounted) return;
      setState(() {
        _setActiveProject(restored);
        if (restored.id != current.id) {
          _syncClient = null;
          _conflictProject = null;
          _syncState = '未连接';
        }
      });
    });
    _syncCurrentProject();
  }

  Future<void> _showAppSettings() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('设置'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (widget.repository is ProjectLibraryRepository) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.folder_open_rounded),
                  title: const Text('项目管理'),
                  subtitle: Text('当前：${_project?.name ?? ''}'),
                  onTap: () {
                    Navigator.pop(dialogContext);
                    _showProjects();
                  },
                ),
                const Divider(height: 1),
              ],
              const AppearanceSettingsTile(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('历史记录自动保存'),
                subtitle: const Text('对白仍会即时保存在本机。'),
                trailing: DropdownButton<int>(
                  value: _syncSettings.autoSaveIntervalMinutes,
                  items: const [
                    DropdownMenuItem(value: 0, child: Text('关闭')),
                    DropdownMenuItem(value: 1, child: Text('每分钟')),
                    DropdownMenuItem(value: 5, child: Text('5 分钟')),
                    DropdownMenuItem(value: 15, child: Text('15 分钟')),
                    DropdownMenuItem(value: 30, child: Text('30 分钟')),
                    DropdownMenuItem(value: 60, child: Text('1 小时')),
                  ],
                  onChanged: (minutes) async {
                    if (minutes == null) return;
                    await _updateSyncSettings(_syncSettings.copyWith(
                        autoSaveIntervalMinutes: minutes));
                    if (context.mounted) setDialogState(() {});
                  },
                ),
              ),
              const Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history_rounded),
                title: const Text('对白历史记录'),
                subtitle: Text(
                    '${_historyEntries.where((entry) => entry.project.id == _project?.id).length} 条当前项目记录'),
                onTap: () {
                  Navigator.pop(dialogContext);
                  _showHistory();
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.save_outlined),
                title: const Text('手动保存历史记录'),
                onTap: () async {
                  final saved = await _saveHistorySnapshot(force: true);
                  if (context.mounted) {
                    setDialogState(() {});
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(saved ? '历史记录已保存。' : '历史记录保存失败。'),
                      ),
                    );
                  }
                },
              ),
              const Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.wifi_tethering_rounded),
                title: const Text('局域网同步设置'),
                onTap: () {
                  Navigator.pop(dialogContext);
                  _showSyncSettings();
                },
              ),
            ])),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('完成')),
          ],
        ),
      ),
    );
  }

  void _updateScene(SceneData updatedScene) {
    final project = _project;
    if (project == null) return;
    _commit(project.copyWith(
      scenes: [
        for (final scene in project.scenes)
          if (scene.id == updatedScene.id) updatedScene else scene,
      ],
      revision: project.revision + 1,
    ));
  }

  void _appendDialogue(DialogueLine line) {
    final scene = _scene;
    if (scene == null) return;
    _updateScene(scene.copyWith(
      lines: [...scene.lines, line],
      revision: scene.revision + 1,
    ));
  }

  void _navigateStory(StoryTarget target) {
    final project = _project;
    if (project == null || !project.hasStoryTarget(target)) return;
    setState(() {
      _selectedSceneId = target.sceneId;
      _storyTargetLineId = target.lineId;
      ++_storyJumpSerial;
    });
  }

  void _selectScene(SceneData scene) {
    setState(() {
      _selectedSceneId = scene.id;
      _storyTargetLineId = null;
      ++_storyJumpSerial;
    });
  }

  Future<void> _addScene() async {
    final project = _project;
    if (project == null) return;
    final scene = SceneData(
      id: _newId(),
      title: '新场景 ${project.scenes.length + 1}',
      characterIds:
          project.characters.take(2).map((character) => character.id).toList(),
    );
    _commit(project.copyWith(
      scenes: [...project.scenes, scene],
      revision: project.revision + 1,
    ));
    setState(() {
      _selectedSceneId = scene.id;
      _navigationSection = 'scenes';
    });
  }

  Future<void> _addCharacter({CharacterProfile? initial}) async {
    final epoch = _projectEpoch;
    final project = _project;
    if (project == null) return;
    final character = await showDialog<CharacterProfile>(
      context: context,
      builder: (context) => CharacterEditorDialog(
        initial: initial,
        colorValue: initial?.colorValue ??
            _characterColors[
                project.characters.length % _characterColors.length],
      ),
    );
    if (character == null ||
        !mounted ||
        epoch != _projectEpoch ||
        _changingProject) {
      return;
    }
    final latest = _project!;
    final characters = initial == null
        ? [...latest.characters, character]
        : [
            for (final existing in latest.characters)
              if (existing.id == character.id) character else existing,
          ];
    _commit(latest.copyWith(
      characters: characters,
      revision: latest.revision + 1,
    ));
    setState(() {
      _selectedCharacterId = character.id;
      _navigationSection = 'characters';
    });
  }

  Future<void> _confirmDeleteCharacter(CharacterProfile character) async {
    final epoch = _projectEpoch;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除人物？'),
        content: Text('删除「${character.name}」后，对话内容会保留，相关台词将显示为未指定角色。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton.tonal(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        epoch != _projectEpoch ||
        _changingProject) {
      return;
    }
    final project = _project!;
    final characters =
        project.characters.where((item) => item.id != character.id).toList();
    final scenes = project.scenes
        .map((scene) => scene.copyWith(
              characterIds:
                  scene.characterIds.where((id) => id != character.id).toList(),
              lines: scene.lines
                  .map((line) => line.characterId == character.id
                      ? line.copyWith(clearCharacter: true)
                      : line)
                  .toList(),
            ))
        .toList();
    _commit(project.copyWith(
      characters: characters,
      scenes: scenes,
      revision: project.revision + 1,
    ));
    setState(() {
      if (!characters.any((item) => item.id == _selectedCharacterId)) {
        _selectedCharacterId = characters.firstOrNull?.id;
      }
    });
  }

  void _handleSceneAction(String id, NavigationItemAction action, int epoch) {
    if (!mounted || epoch != _projectEpoch || _changingProject) return;
    final scene = _project?.scenes.where((scene) => scene.id == id).firstOrNull;
    if (scene == null) return;
    switch (action) {
      case NavigationItemAction.edit:
        _editSceneDetails(scene);
      case NavigationItemAction.delete:
        _confirmDeleteScene(scene);
    }
  }

  void _handleCharacterAction(
      String id, NavigationItemAction action, int epoch) {
    if (!mounted || epoch != _projectEpoch || _changingProject) return;
    final character = _project?.characters
        .where((character) => character.id == id)
        .firstOrNull;
    if (character == null) return;
    switch (action) {
      case NavigationItemAction.edit:
        _addCharacter(initial: character);
      case NavigationItemAction.delete:
        _confirmDeleteCharacter(character);
    }
  }

  Future<void> _confirmDeleteScene(SceneData scene) async {
    final epoch = _projectEpoch;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除场景？'),
        content: Text('删除「${scene.title}」也会删除其中的全部对白。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton.tonal(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        epoch != _projectEpoch ||
        _changingProject) {
      return;
    }
    final project = _project!;
    if (!project.scenes.any((item) => item.id == scene.id)) return;
    final deletedCurrent = _scene?.id == scene.id;
    final remaining =
        project.scenes.where((item) => item.id != scene.id).toList();
    _commit(
        project.copyWith(scenes: remaining, revision: project.revision + 1));
    if (deletedCurrent) {
      setState(() {
        _selectedSceneId = remaining.firstOrNull?.id;
        // Discard callbacks and composer state belonging to the deleted scene.
        ++_projectEpoch;
      });
    }
  }

  Future<void> _editSceneDetails(SceneData scene) async {
    final epoch = _projectEpoch;
    final result = await showDialog<SceneDetails>(
      context: context,
      builder: (context) => SceneDetailsDialog(scene: scene),
    );
    if (result == null ||
        !mounted ||
        epoch != _projectEpoch ||
        _changingProject) {
      return;
    }
    final latest =
        _project?.scenes.where((item) => item.id == scene.id).firstOrNull;
    if (latest == null) return;
    _updateScene(latest.copyWith(
      title: result.title,
      location: result.location,
      time: result.time,
      purpose: result.purpose,
    ));
  }

  Future<void> _addLine([
    DialogueLineType type = DialogueLineType.dialogue,
  ]) async {
    final epoch = _projectEpoch;
    final project = _project;
    final scene = _scene;
    if (project == null || scene == null) return;
    final line = await showModalBottomSheet<DialogueLine>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => LineComposer(
        project: project,
        characters: _sceneCharacters(project, scene),
        defaultCharacterId: _selectedCharacter?.id,
        initialType: type,
      ),
    );
    if (line == null ||
        !mounted ||
        epoch != _projectEpoch ||
        _changingProject) {
      return;
    }
    final latest =
        _project?.scenes.where((item) => item.id == scene.id).firstOrNull;
    if (latest == null) return;
    _updateScene(latest.copyWith(
        lines: [...latest.lines, line], revision: latest.revision + 1));
  }

  Future<void> _editLine(DialogueLine line) async {
    final epoch = _projectEpoch;
    final project = _project;
    final scene = _scene;
    if (project == null || scene == null) return;
    final updated = await showModalBottomSheet<DialogueLine>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => LineComposer(
        project: project,
        characters: _sceneCharacters(project, scene),
        initial: line,
      ),
    );
    if (updated == null ||
        !mounted ||
        epoch != _projectEpoch ||
        _changingProject) {
      return;
    }
    final latest =
        _project?.scenes.where((item) => item.id == scene.id).firstOrNull;
    if (latest == null || !latest.lines.any((item) => item.id == line.id)) {
      return;
    }
    _updateScene(latest.copyWith(
      lines: [
        for (final item in latest.lines)
          if (item.id == line.id) updated else item
      ],
      revision: latest.revision + 1,
    ));
  }

  void _reorderLine(int oldIndex, int newIndex) {
    final scene = _scene;
    if (scene == null) return;
    final lines = [...scene.lines];
    final line = lines.removeAt(oldIndex);
    lines.insert(newIndex, line);
    _updateScene(scene.copyWith(lines: lines, revision: scene.revision + 1));
  }

  void _deleteLine(DialogueLine line) {
    final scene = _scene;
    if (scene == null) return;
    _updateScene(scene.copyWith(
      lines: scene.lines.where((item) => item.id != line.id).toList(),
      revision: scene.revision + 1,
    ));
  }

  void _duplicateLine(DialogueLine line) {
    final scene = _scene;
    if (scene == null) return;
    final index = scene.lines.indexWhere((item) => item.id == line.id);
    final duplicate = DialogueLine(
      id: _newId(),
      type: line.type,
      characterId: line.characterId,
      text: line.text,
      emotion: line.emotion,
      note: line.note,
      chapterTitle: line.chapterTitle,
      previousTarget: line.previousTarget,
      nextTarget: line.nextTarget,
    );
    final lines = [...scene.lines]..insert(index + 1, duplicate);
    _updateScene(scene.copyWith(lines: lines, revision: scene.revision + 1));
  }

  Future<void> _exportScene() async {
    final project = _project;
    final scene = _scene;
    if (project == null || scene == null) return;
    final format = await showDialog<_SceneExportFormat>(
      context: context,
      builder: (dialogContext) {
        var selected = _SceneExportFormat.markdown;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('确认导出场景'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              const Align(
                alignment: Alignment.centerLeft,
                child: Text('导出格式'),
              ),
              const SizedBox(height: 8),
              SegmentedButton<_SceneExportFormat>(
                segments: const [
                  ButtonSegment(
                    value: _SceneExportFormat.markdown,
                    label: Text('Markdown'),
                  ),
                  ButtonSegment(
                    value: _SceneExportFormat.plainText,
                    label: Text('纯文本'),
                  ),
                ],
                selected: {selected},
                onSelectionChanged: (selection) =>
                    setDialogState(() => selected = selection.first),
              ),
              const SizedBox(height: 10),
              const Text('下一步可选择文件名和保存位置。'),
            ]),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('取消')),
              FilledButton.icon(
                onPressed: () => Navigator.pop(dialogContext, selected),
                icon: const Icon(Icons.ios_share_rounded, size: 17),
                label: const Text('选择保存位置'),
              ),
            ],
          ),
        );
      },
    );
    if (format == null || !mounted) return;
    final isMarkdown = format == _SceneExportFormat.markdown;
    final extension = isMarkdown ? 'md' : 'txt';
    final contents = isMarkdown
        ? exportSceneAsMarkdown(project, scene)
        : exportSceneAsPlainText(project, scene);
    final safeTitle =
        scene.title.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_').trim();
    try {
      final saved = await _fileExporter.saveText(
        fileName: '${safeTitle.isEmpty ? 'scene' : safeTitle}.$extension',
        mimeType: isMarkdown ? 'text/markdown' : 'text/plain',
        contents: contents,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(saved ? '场景已导出为 .$extension 文件' : '已取消导出'),
      ));
    } on PlatformException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出失败：${error.message ?? '无法保存文件'}')),
      );
    }
  }

  Future<void> _showCharacterSheet() async {
    final epoch = _projectEpoch;
    final project = _project;
    if (project == null) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: CharacterDetailsPanel(
          project: project,
          character: _selectedCharacter,
          onEdit: (character) {
            Navigator.pop(context);
            if (!mounted || epoch != _projectEpoch || _changingProject) return;
            _addCharacter(initial: character);
          },
          onDelete: (character) {
            Navigator.pop(context);
            if (!mounted || epoch != _projectEpoch || _changingProject) return;
            _confirmDeleteCharacter(character);
          },
        ),
      ),
    );
  }

  Future<void> _showNavigationSheet() async {
    final epoch = _projectEpoch;
    final project = _project;
    if (project == null) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: SizedBox(
            height: 420,
            child: _NavigationPane(
              project: project,
              section: _navigationSection,
              syncState: _syncState,
              syncConnected:
                  _syncClient != null || _syncHost?.isRunning == true,
              hasConflict: _conflictProject != null,
              onOpenSync: () {
                Navigator.pop(context);
                _showAppSettings();
              },
              selectedSceneId: _selectedSceneId,
              selectedCharacterId: _selectedCharacterId,
              onSectionChanged: (section) {
                setState(() => _navigationSection = section);
                setSheetState(() {});
              },
              onSceneSelected: (scene) {
                if (epoch == _projectEpoch && !_changingProject) {
                  _selectScene(scene);
                }
                Navigator.pop(context);
              },
              onCharacterSelected: (character) {
                if (epoch == _projectEpoch && !_changingProject) {
                  setState(() => _selectedCharacterId = character.id);
                }
                Navigator.pop(context);
              },
              onSceneAction: (scene, action) {
                Navigator.pop(context);
                _handleSceneAction(scene.id, action, epoch);
              },
              onCharacterAction: (character, action) {
                Navigator.pop(context);
                _handleCharacterAction(character.id, action, epoch);
              },
              onAddScene: () {
                Navigator.pop(context);
                if (!mounted || epoch != _projectEpoch || _changingProject) {
                  return;
                }
                _addScene();
              },
              onAddCharacter: () {
                Navigator.pop(context);
                if (!mounted || epoch != _projectEpoch || _changingProject) {
                  return;
                }
                _addCharacter();
              },
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _historyTimer?.cancel();
    final host = _syncHost;
    if (host != null) unawaited(host.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_loadFailed || _project == null) {
      return Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.folder_off_outlined,
                size: 38, color: WorkspacePalette.of(context).muted),
            const SizedBox(height: 12),
            const Text('项目数据暂时无法读取'),
            const SizedBox(height: 12),
            FilledButton(onPressed: _loadProject, child: const Text('重试')),
          ]),
        ),
      );
    }
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 980;
      final showDetails = constraints.maxWidth >= 1430;
      final project = _project!;
      final scene = _scene;
      final epoch = _projectEpoch;
      return Scaffold(
        backgroundColor: WorkspacePalette.of(context).subtle,
        appBar: wide
            ? null
            : AppBar(
                leading: IconButton(
                  tooltip: '打开导航',
                  onPressed: _showNavigationSheet,
                  icon: const Icon(Icons.menu_rounded),
                ),
                title: Row(children: [
                  Icon(Icons.forum_rounded,
                      color: WorkspacePalette.of(context).green, size: 21),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Text(scene?.title ?? '对白间',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ]),
                actions: [
                  IconButton(
                      tooltip: '人物资料',
                      onPressed: _showCharacterSheet,
                      icon: const Icon(Icons.badge_outlined)),
                  IconButton(
                      tooltip: '设置',
                      onPressed: _showAppSettings,
                      icon: const Icon(Icons.settings_outlined)),
                  IconButton(
                      tooltip: '局域网同步',
                      onPressed: _showSyncSettings,
                      icon: const Icon(Icons.wifi_tethering_rounded)),
                  IconButton(
                      tooltip: '导出场景',
                      onPressed: _exportScene,
                      icon: const Icon(Icons.ios_share_rounded)),
                ],
              ),
        body: Row(children: [
          if (wide)
            SizedBox(
              width: 248,
              child: _NavigationPane(
                project: project,
                section: _navigationSection,
                syncState: _syncState,
                syncConnected:
                    _syncClient != null || _syncHost?.isRunning == true,
                hasConflict: _conflictProject != null,
                onOpenSync: _showAppSettings,
                selectedSceneId: _selectedSceneId,
                selectedCharacterId: _selectedCharacterId,
                onSectionChanged: (section) =>
                    setState(() => _navigationSection = section),
                onSceneSelected: _selectScene,
                onCharacterSelected: (character) =>
                    setState(() => _selectedCharacterId = character.id),
                onSceneAction: (scene, action) =>
                    _handleSceneAction(scene.id, action, epoch),
                onCharacterAction: (character, action) =>
                    _handleCharacterAction(character.id, action, epoch),
                onAddScene: _addScene,
                onAddCharacter: _addCharacter,
              ),
            ),
          if (wide)
            VerticalDivider(
                width: 1,
                thickness: 1,
                color: WorkspacePalette.of(context).line),
          Expanded(
            child: scene == null
                ? _EmptyScene(onAdd: _addScene)
                : _ConversationEditor(
                    key: ValueKey('${project.id}:$_projectEpoch'),
                    project: project,
                    scene: scene,
                    previewMode: _previewMode,
                    saveState: _saveState,
                    selectedCharacterId: _selectedCharacterId,
                    onSendDialogue: _appendDialogue,
                    onPreviewChanged: (value) =>
                        setState(() => _previewMode = value),
                    onEditScene: () => _editSceneDetails(scene),
                    onEditLine: _editLine,
                    onDeleteLine: _deleteLine,
                    onDuplicateLine: _duplicateLine,
                    onReorderLine: _reorderLine,
                    onAddTypedLine: (type) => _addLine(type),
                    onExport: _exportScene,
                    onOpenCharacter: _showCharacterSheet,
                    targetLineId: _storyTargetLineId,
                    jumpSerial: _storyJumpSerial,
                    onNavigateStory: _navigateStory,
                    draft: _sceneDrafts[scene.id] ?? '',
                    onDraftChanged: (draft) => _sceneDrafts[scene.id] = draft,
                  ),
          ),
          if (showDetails)
            VerticalDivider(
                width: 1,
                thickness: 1,
                color: WorkspacePalette.of(context).line),
          if (showDetails)
            SizedBox(
              width: 270,
              child: CharacterDetailsPanel(
                project: project,
                character: _selectedCharacter,
                onEdit: (character) => _addCharacter(initial: character),
                onDelete: _confirmDeleteCharacter,
              ),
            ),
        ]),
      );
    });
  }
}

String _displaySyncAddress(String address) {
  final uri = Uri.tryParse(address);
  if (uri == null) return address;
  return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
}

class _SyncDialogControllers extends StatefulWidget {
  const _SyncDialogControllers({
    required this.initialAddress,
    required this.builder,
  });

  final String initialAddress;
  final Widget Function(
    BuildContext context,
    TextEditingController address,
    TextEditingController connectionCode,
  ) builder;

  @override
  State<_SyncDialogControllers> createState() => _SyncDialogControllersState();
}

class _SyncDialogControllersState extends State<_SyncDialogControllers> {
  late final TextEditingController _address;
  late final TextEditingController _connectionCode;

  @override
  void initState() {
    super.initState();
    _address = TextEditingController(text: widget.initialAddress);
    _connectionCode = TextEditingController();
  }

  @override
  void dispose() {
    _address.dispose();
    _connectionCode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _address, _connectionCode);
}

const _characterColors = [
  0xFF6C9C82,
  0xFF8291A8,
  0xFFC28A64,
  0xFF9886AF,
  0xFF5594A0,
];

String _newId() => DateTime.now().microsecondsSinceEpoch.toString();

List<CharacterProfile> _sceneCharacters(ProjectData project, SceneData scene) {
  final sceneIds = scene.characterIds.toSet();
  final selected = project.characters
      .where((character) => sceneIds.contains(character.id))
      .toList();
  return selected.isEmpty ? project.characters : selected;
}

extension _FirstOrNull<T> on List<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

class _NavigationPane extends StatelessWidget {
  const _NavigationPane({
    required this.project,
    required this.section,
    required this.syncState,
    required this.syncConnected,
    required this.hasConflict,
    required this.onOpenSync,
    required this.selectedSceneId,
    required this.selectedCharacterId,
    required this.onSectionChanged,
    required this.onSceneSelected,
    required this.onCharacterSelected,
    required this.onSceneAction,
    required this.onCharacterAction,
    required this.onAddScene,
    required this.onAddCharacter,
  });

  final ProjectData project;
  final String section;
  final String syncState;
  final bool syncConnected;
  final bool hasConflict;
  final VoidCallback onOpenSync;
  final String? selectedSceneId;
  final String? selectedCharacterId;
  final ValueChanged<String> onSectionChanged;
  final ValueChanged<SceneData> onSceneSelected;
  final ValueChanged<CharacterProfile> onCharacterSelected;
  final void Function(SceneData, NavigationItemAction) onSceneAction;
  final void Function(CharacterProfile, NavigationItemAction) onCharacterAction;
  final VoidCallback onAddScene;
  final VoidCallback onAddCharacter;

  @override
  Widget build(BuildContext context) => Container(
        color: WorkspacePalette.of(context).panel,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 16, 19),
            child: Row(children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                    color: const Color(0xFF39785B),
                    borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.forum_rounded,
                    color: Colors.white, size: 21),
              ),
              const SizedBox(width: 11),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('对白间',
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: WorkspacePalette.of(context).ink)),
                const SizedBox(height: 2),
                Text('人物与故事工作台',
                    style: TextStyle(
                        fontSize: 11,
                        color: WorkspacePalette.of(context).muted)),
              ]),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15),
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                  color: WorkspacePalette.of(context).narration,
                  borderRadius: BorderRadius.circular(8)),
              child: Row(children: [
                _SectionButton(
                  label: '场景',
                  icon: Icons.chat_bubble_outline_rounded,
                  selected: section == 'scenes',
                  onPressed: () => onSectionChanged('scenes'),
                ),
                _SectionButton(
                  label: '人物',
                  icon: Icons.people_alt_outlined,
                  selected: section == 'characters',
                  onPressed: () => onSectionChanged('characters'),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 21),
          Padding(
            padding: const EdgeInsets.fromLTRB(19, 0, 11, 8),
            child: Row(children: [
              Expanded(
                child: Text(section == 'scenes' ? '对话场景' : '人物设定',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: WorkspacePalette.of(context).muted)),
              ),
              IconButton(
                tooltip: section == 'scenes' ? '新建场景' : '新建人物',
                visualDensity: VisualDensity.compact,
                onPressed: section == 'scenes' ? onAddScene : onAddCharacter,
                icon: const Icon(Icons.add_rounded, size: 20),
              ),
            ]),
          ),
          Expanded(
            child: section == 'scenes'
                ? _sceneList(context)
                : _characterList(context),
          ),
          Divider(height: 1, color: WorkspacePalette.of(context).line),
          Padding(
            padding: const EdgeInsets.fromLTRB(17, 13, 17, 16),
            child: Row(children: [
              Icon(_syncStatusIcon,
                  size: 17, color: WorkspacePalette.of(context).muted),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(_syncStatus,
                      style: TextStyle(
                          fontSize: 11,
                          color: WorkspacePalette.of(context).muted))),
              IconButton(
                tooltip: '设置',
                visualDensity: VisualDensity.compact,
                onPressed: onOpenSync,
                icon: const Icon(Icons.settings_ethernet_rounded, size: 18),
              ),
            ]),
          ),
        ]),
      );

  Widget _sceneList(BuildContext context) {
    if (project.scenes.isEmpty) {
      return Center(
          child: Text('还没有场景',
              style: TextStyle(
                  color: WorkspacePalette.of(context).muted, fontSize: 13)));
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
      itemCount: project.scenes.length,
      separatorBuilder: (_, __) => const SizedBox(height: 3),
      itemBuilder: (context, index) {
        final scene = project.scenes[index];
        final selected = scene.id == selectedSceneId;
        return NavigationItemActions(
          key: ValueKey('scene-item:${scene.id}'),
          onSelected: (action) => onSceneAction(scene, action),
          child: Material(
            color: selected
                ? WorkspacePalette.of(context).bubble
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => onSceneSelected(scene),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(11, 10, 9, 10),
                child: Row(children: [
                  Icon(
                      selected
                          ? Icons.chat_bubble_rounded
                          : Icons.chat_bubble_outline_rounded,
                      size: 17,
                      color: selected
                          ? WorkspacePalette.of(context).green
                          : WorkspacePalette.of(context).muted),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(scene.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: WorkspacePalette.of(context).ink)),
                          const SizedBox(height: 4),
                          Text(
                              '${scene.location.isEmpty ? '未设置地点' : scene.location}  ·  ${scene.lines.length} 句',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 10,
                                  color: WorkspacePalette.of(context).muted)),
                        ]),
                  ),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }

  String get _syncStatus => syncConnected
      ? syncState
      : syncState == '未连接'
          ? '仅保存在本机'
          : syncState;

  IconData get _syncStatusIcon => hasConflict
      ? Icons.warning_amber_rounded
      : syncConnected
          ? Icons.wifi_tethering_rounded
          : Icons.cloud_off_outlined;

  Widget _characterList(BuildContext context) {
    if (project.characters.isEmpty) {
      return Center(
          child: Text('还没有人物',
              style: TextStyle(
                  color: WorkspacePalette.of(context).muted, fontSize: 13)));
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
      itemCount: project.characters.length,
      separatorBuilder: (_, __) => const SizedBox(height: 3),
      itemBuilder: (context, index) {
        final character = project.characters[index];
        final selected = character.id == selectedCharacterId;
        return NavigationItemActions(
          key: ValueKey('character-item:${character.id}'),
          onSelected: (action) => onCharacterAction(character, action),
          child: Material(
            color: selected
                ? WorkspacePalette.of(context).bubble
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => onCharacterSelected(character),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                child: Row(children: [
                  CharacterAvatar(character: character, size: 34),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(character.name,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: WorkspacePalette.of(context).ink)),
                        const SizedBox(height: 3),
                        Text(character.role.isEmpty ? '未设置身份' : character.role,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 10,
                                color: WorkspacePalette.of(context).muted)),
                      ])),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SectionButton extends StatelessWidget {
  const _SectionButton(
      {required this.label,
      required this.icon,
      required this.selected,
      required this.onPressed});

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Material(
          color: selected
              ? WorkspacePalette.of(context).panel
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: onPressed,
            child: SizedBox(
              height: 35,
              child:
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon,
                    size: 15,
                    color: selected
                        ? WorkspacePalette.of(context).green
                        : WorkspacePalette.of(context).muted),
                const SizedBox(width: 6),
                Text(label,
                    style: TextStyle(
                        fontSize: 12,
                        color: selected
                            ? WorkspacePalette.of(context).ink
                            : WorkspacePalette.of(context).muted,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w400)),
              ]),
            ),
          ),
        ),
      );
}

class _ConversationEditor extends StatelessWidget {
  const _ConversationEditor({
    super.key,
    required this.project,
    required this.scene,
    required this.previewMode,
    required this.saveState,
    required this.selectedCharacterId,
    required this.onSendDialogue,
    required this.onPreviewChanged,
    required this.onEditScene,
    required this.onEditLine,
    required this.onDeleteLine,
    required this.onDuplicateLine,
    required this.onReorderLine,
    required this.onAddTypedLine,
    required this.onExport,
    required this.onOpenCharacter,
    required this.onNavigateStory,
    required this.draft,
    required this.onDraftChanged,
    this.targetLineId,
    this.jumpSerial = 0,
  });

  final ProjectData project;
  final SceneData scene;
  final bool previewMode;
  final String saveState;
  final String? selectedCharacterId;
  final ValueChanged<DialogueLine> onSendDialogue;
  final ValueChanged<bool> onPreviewChanged;
  final VoidCallback onEditScene;
  final ValueChanged<DialogueLine> onEditLine;
  final ValueChanged<DialogueLine> onDeleteLine;
  final ValueChanged<DialogueLine> onDuplicateLine;
  final void Function(int oldIndex, int newIndex) onReorderLine;
  final ValueChanged<DialogueLineType> onAddTypedLine;
  final VoidCallback onExport;
  final VoidCallback onOpenCharacter;
  final ValueChanged<StoryTarget> onNavigateStory;
  final String draft;
  final ValueChanged<String> onDraftChanged;
  final String? targetLineId;
  final int jumpSerial;

  @override
  Widget build(BuildContext context) {
    final characters = {
      for (final character in project.characters) character.id: character
    };
    final activeCharacters = _sceneCharacters(project, scene);
    final composerCharacters = [
      ...activeCharacters,
      ...project.characters.where((character) =>
          !activeCharacters.any((active) => active.id == character.id)),
    ];
    final title = scene.title.isEmpty ? '未命名场景' : scene.title;
    return Column(children: [
      Container(
        color: WorkspacePalette.of(context).panel,
        padding: const EdgeInsets.fromLTRB(25, 18, 20, 17),
        child: Row(children: [
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Row(children: [
                  Flexible(
                      child: Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: WorkspacePalette.of(context).ink))),
                  IconButton(
                      tooltip: '编辑场景信息',
                      onPressed: onEditScene,
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.edit_outlined,
                          size: 16, color: WorkspacePalette.of(context).muted)),
                ]),
                const SizedBox(height: 1),
                Text(
                  [scene.location, scene.time]
                          .where((value) => value.isNotEmpty)
                          .join('  ·  ')
                          .isEmpty
                      ? '添加地点与时间，让场景更清楚'
                      : [scene.location, scene.time]
                          .where((value) => value.isNotEmpty)
                          .join('  ·  '),
                  style: TextStyle(
                      fontSize: 11, color: WorkspacePalette.of(context).muted),
                ),
              ])),
          if (MediaQuery.sizeOf(context).width >= 980) ...[
            _SaveIndicator(state: saveState),
            const SizedBox(width: 12),
            IconButton(
              tooltip: previewMode ? '返回写作' : '阅读预览',
              onPressed: () => onPreviewChanged(!previewMode),
              style: IconButton.styleFrom(
                  backgroundColor: previewMode
                      ? WorkspacePalette.of(context).bubble
                      : WorkspacePalette.of(context).subtle),
              icon: Icon(
                  previewMode
                      ? Icons.edit_note_rounded
                      : Icons.menu_book_outlined,
                  size: 19,
                  color: previewMode
                      ? WorkspacePalette.of(context).green
                      : WorkspacePalette.of(context).muted),
            ),
            const SizedBox(width: 5),
            IconButton(
                tooltip: '导出场景',
                onPressed: onExport,
                icon: Icon(Icons.ios_share_rounded,
                    size: 19, color: WorkspacePalette.of(context).muted)),
          ],
        ]),
      ),
      Divider(height: 1, color: WorkspacePalette.of(context).line),
      Container(
        height: 51,
        color: WorkspacePalette.of(context).subtle,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(children: [
          Icon(Icons.people_alt_outlined,
              size: 16, color: WorkspacePalette.of(context).muted),
          const SizedBox(width: 8),
          Text('出场人物',
              style: TextStyle(
                  fontSize: 11, color: WorkspacePalette.of(context).muted)),
          const SizedBox(width: 12),
          if (activeCharacters.isEmpty)
            Text('还没有人物',
                style: TextStyle(
                    fontSize: 11, color: WorkspacePalette.of(context).muted))
          else
            ...activeCharacters.map((character) => Padding(
                  padding: const EdgeInsets.only(right: 7),
                  child: Tooltip(
                    message: character.name,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: onOpenCharacter,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        CharacterAvatar(character: character, size: 25),
                        const SizedBox(width: 5),
                        Text(character.name,
                            style: TextStyle(
                                fontSize: 11,
                                color: WorkspacePalette.of(context).ink)),
                      ]),
                    ),
                  ),
                )),
          const Spacer(),
          if (scene.purpose.isNotEmpty &&
              MediaQuery.sizeOf(context).width > 780)
            Flexible(
              child: Text(scene.purpose,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                      fontSize: 10, color: WorkspacePalette.of(context).muted)),
            ),
        ]),
      ),
      Expanded(
        child: Container(
          color: WorkspacePalette.of(context).narration,
          child: scene.lines.isEmpty
              ? _EmptyLines(previewMode: previewMode)
              : StoryDialogueList(
                  project: project,
                  scene: scene,
                  previewMode: previewMode,
                  onReorder: onReorderLine,
                  onNavigate: onNavigateStory,
                  targetLineId: targetLineId,
                  jumpSerial: jumpSerial,
                  itemBuilder: (context, index) {
                    final line = scene.lines[index];
                    final character = characters[line.characterId];
                    return _DialogueTile(
                      key: ValueKey(line.id),
                      line: line,
                      character: character,
                      previewMode: previewMode,
                      onEdit: () => onEditLine(line),
                      onDelete: () => onDeleteLine(line),
                      onDuplicate: () => onDuplicateLine(line),
                      dragHandle: previewMode
                          ? null
                          : ReorderableDragStartListener(
                              index: index,
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Icon(Icons.drag_indicator_rounded,
                                    size: 18,
                                    color: WorkspacePalette.of(context).muted),
                              ),
                            ),
                    );
                  },
                ),
        ),
      ),
      if (!previewMode)
        _DialogueComposer(
          key: ValueKey(scene.id),
          initialText: draft,
          onDraftChanged: onDraftChanged,
          characters: composerCharacters,
          selectedCharacterId: selectedCharacterId,
          saveState: saveState,
          onSend: onSendDialogue,
          onAddTypedLine: onAddTypedLine,
        )
      else
        Container(
          color: WorkspacePalette.of(context).panel,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: TextButton.icon(
            onPressed: () => onPreviewChanged(false),
            icon: const Icon(Icons.edit_note_rounded, size: 18),
            label: const Text('返回写作'),
          ),
        ),
    ]);
  }
}

class _SaveIndicator extends StatelessWidget {
  const _SaveIndicator({required this.state});

  final String state;

  @override
  Widget build(BuildContext context) {
    final saving = state == '正在保存';
    final failed = state == '保存失败';
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(
          saving
              ? Icons.sync_rounded
              : failed
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded,
          size: 14,
          color: failed
              ? Theme.of(context).colorScheme.error
              : WorkspacePalette.of(context).muted),
      const SizedBox(width: 5),
      Text(state,
          style: TextStyle(
              fontSize: 10,
              color: failed
                  ? Theme.of(context).colorScheme.error
                  : WorkspacePalette.of(context).muted)),
    ]);
  }
}

class _DialogueComposer extends StatefulWidget {
  const _DialogueComposer({
    super.key,
    required this.initialText,
    required this.onDraftChanged,
    required this.characters,
    required this.selectedCharacterId,
    required this.saveState,
    required this.onSend,
    required this.onAddTypedLine,
  });

  final List<CharacterProfile> characters;
  final String? selectedCharacterId;
  final String saveState;
  final ValueChanged<DialogueLine> onSend;
  final ValueChanged<DialogueLineType> onAddTypedLine;
  final String initialText;
  final ValueChanged<String> onDraftChanged;

  @override
  State<_DialogueComposer> createState() => _DialogueComposerState();
}

class _DialogueComposerState extends State<_DialogueComposer> {
  late final TextEditingController _text;
  late String? _characterId;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: widget.initialText);
    _characterId = _initialCharacterId;
  }

  String? get _initialCharacterId =>
      widget.characters
          .where((character) => character.id == widget.selectedCharacterId)
          .firstOrNull
          ?.id ??
      widget.characters.firstOrNull?.id;

  @override
  void didUpdateWidget(covariant _DialogueComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final externalSelectionChanged =
        oldWidget.selectedCharacterId != widget.selectedCharacterId;
    if (externalSelectionChanged &&
        widget.characters
            .any((character) => character.id == widget.selectedCharacterId)) {
      _characterId = widget.selectedCharacterId;
    } else if (!widget.characters
        .any((character) => character.id == _characterId)) {
      _characterId = _initialCharacterId;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _send() {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    widget.onSend(DialogueLine(
      id: _newId(),
      type: DialogueLineType.dialogue,
      characterId: _characterId,
      text: text,
    ));
    _text.clear();
    widget.onDraftChanged('');
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final canSend = _text.text.trim().isNotEmpty;
    final characterWidth =
        MediaQuery.sizeOf(context).width < 600 ? 106.0 : 150.0;
    return SafeArea(
      top: false,
      child: Container(
        color: WorkspacePalette.of(context).panel,
        padding: const EdgeInsets.fromLTRB(12, 7, 12, 9),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            _SaveIndicator(state: widget.saveState),
            const Spacer(),
            PopupMenuButton<DialogueLineType>(
              tooltip: '添加旁白或动作',
              onSelected: widget.onAddTypedLine,
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: DialogueLineType.narration,
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.notes_rounded),
                    title: Text('添加旁白'),
                  ),
                ),
                PopupMenuItem(
                  value: DialogueLineType.action,
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.motion_photos_on_outlined),
                    title: Text('添加动作'),
                  ),
                ),
              ],
              child: Padding(
                padding: const EdgeInsets.all(7),
                child: Icon(Icons.add_circle_outline_rounded,
                    color: WorkspacePalette.of(context).muted, size: 20),
              ),
            ),
          ]),
          const SizedBox(height: 5),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (widget.characters.isNotEmpty) ...[
              SizedBox(
                width: characterWidth,
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: widget.characters
                            .any((character) => character.id == _characterId)
                        ? _characterId
                        : widget.characters.first.id,
                    isExpanded: true,
                    borderRadius: BorderRadius.circular(7),
                    icon: const Icon(Icons.expand_more_rounded, size: 18),
                    items: [
                      for (final character in widget.characters)
                        DropdownMenuItem(
                          value: character.id,
                          child: Text(character.name,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (id) => setState(() => _characterId = id),
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: TextField(
                key: const ValueKey('dialogue-composer-input'),
                controller: _text,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.newline,
                onChanged: (value) {
                  widget.onDraftChanged(value);
                  setState(() {});
                },
                decoration: InputDecoration(
                  hintText: '输入对白…',
                  isDense: true,
                  filled: true,
                  fillColor: WorkspacePalette.of(context).subtle,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(7),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 5),
            IconButton(
              tooltip: '发送对白',
              onPressed: canSend ? _send : null,
              color: WorkspacePalette.of(context).green,
              icon: const Icon(Icons.send_rounded, size: 20),
            ),
          ]),
        ]),
      ),
    );
  }
}

class _EmptyLines extends StatelessWidget {
  const _EmptyLines({required this.previewMode});

  final bool previewMode;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
                color: WorkspacePalette.of(context).panel,
                borderRadius: BorderRadius.circular(16)),
            child: Icon(Icons.forum_outlined,
                color: WorkspacePalette.of(context).muted, size: 25),
          ),
          const SizedBox(height: 13),
          Text('这个场景还没有对白',
              style: TextStyle(
                  color: WorkspacePalette.of(context).ink,
                  fontSize: 14,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 5),
          Text(previewMode ? '切回写作模式开始编写' : '从一句对白开始，搭起这场戏',
              style: TextStyle(
                  color: WorkspacePalette.of(context).muted, fontSize: 11)),
        ]),
      );
}

class _EmptyScene extends StatelessWidget {
  const _EmptyScene({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.chat_bubble_outline_rounded,
            color: WorkspacePalette.of(context).muted, size: 34),
        const SizedBox(height: 12),
        Text('先建一个场景，再开始写对白',
            style: TextStyle(
                color: WorkspacePalette.of(context).ink, fontSize: 14)),
        const SizedBox(height: 13),
        FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add_rounded),
            label: const Text('新建场景')),
      ]));
}

class _DialogueTile extends StatelessWidget {
  const _DialogueTile({
    super.key,
    required this.line,
    required this.character,
    required this.previewMode,
    required this.onEdit,
    required this.onDelete,
    required this.onDuplicate,
    required this.dragHandle,
  });

  final DialogueLine line;
  final CharacterProfile? character;
  final bool previewMode;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onDuplicate;
  final Widget? dragHandle;

  @override
  Widget build(BuildContext context) {
    if (line.type != DialogueLineType.dialogue) {
      final narration = line.type == DialogueLineType.narration;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (dragHandle != null) dragHandle!,
          Flexible(
            child: InkWell(
              onTap: previewMode ? null : onEdit,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 670),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                decoration: BoxDecoration(
                  color: narration
                      ? WorkspacePalette.of(context).narration
                      : Theme.of(context).colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(children: [
                  Text(narration ? '旁白' : '动作提示',
                      style: TextStyle(
                          fontSize: 9,
                          color: narration
                              ? WorkspacePalette.of(context).muted
                              : Theme.of(context)
                                  .colorScheme
                                  .onTertiaryContainer,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(line.text,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 12,
                          height: 1.6,
                          color: narration
                              ? WorkspacePalette.of(context).ink
                              : Theme.of(context)
                                  .colorScheme
                                  .onTertiaryContainer)),
                  if (line.note.isNotEmpty && !previewMode) ...[
                    const SizedBox(height: 5),
                    Text('注：${line.note}',
                        style: TextStyle(
                            fontSize: 10,
                            color: WorkspacePalette.of(context).muted)),
                  ],
                ]),
              ),
            ),
          ),
          if (!previewMode)
            _LineMenu(
                onEdit: onEdit, onDelete: onDelete, onDuplicate: onDuplicate),
        ]),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (dragHandle != null) dragHandle!,
        if (character == null)
          Container(
            width: 35,
            height: 35,
            decoration: BoxDecoration(
                color: WorkspacePalette.of(context).line,
                shape: BoxShape.circle),
            child: Icon(Icons.person_outline_rounded,
                size: 18, color: WorkspacePalette.of(context).muted),
          )
        else
          CharacterAvatar(character: character!, size: 35),
        const SizedBox(width: 10),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 5),
              child: Row(children: [
                Text(character?.name ?? '未指定角色',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: WorkspacePalette.of(context).ink)),
                if (line.emotion.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(line.emotion,
                      style: TextStyle(
                          fontSize: 10,
                          color: WorkspacePalette.of(context).muted)),
                ],
              ]),
            ),
            Material(
              color: WorkspacePalette.of(context).panel,
              borderRadius: const BorderRadius.only(
                topRight: Radius.circular(12),
                bottomLeft: Radius.circular(12),
                bottomRight: Radius.circular(12),
              ),
              child: InkWell(
                onTap: previewMode ? null : onEdit,
                borderRadius: const BorderRadius.only(
                  topRight: Radius.circular(12),
                  bottomLeft: Radius.circular(12),
                  bottomRight: Radius.circular(12),
                ),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 720),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
                  decoration: BoxDecoration(
                    border:
                        Border.all(color: WorkspacePalette.of(context).line),
                    borderRadius: const BorderRadius.only(
                      topRight: Radius.circular(12),
                      bottomLeft: Radius.circular(12),
                      bottomRight: Radius.circular(12),
                    ),
                  ),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(line.text,
                            style: TextStyle(
                                fontSize: 13,
                                height: 1.6,
                                color: WorkspacePalette.of(context).ink)),
                        if (line.note.isNotEmpty && !previewMode) ...[
                          const SizedBox(height: 6),
                          Text('注：${line.note}',
                              style: TextStyle(
                                  fontSize: 10,
                                  color: WorkspacePalette.of(context).muted)),
                        ],
                      ]),
                ),
              ),
            ),
          ]),
        ),
        if (!previewMode)
          _LineMenu(
              onEdit: onEdit, onDelete: onDelete, onDuplicate: onDuplicate),
      ]),
    );
  }
}

class _LineMenu extends StatelessWidget {
  const _LineMenu(
      {required this.onEdit,
      required this.onDelete,
      required this.onDuplicate});

  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onDuplicate;

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
        tooltip: '对白操作',
        padding: EdgeInsets.zero,
        iconSize: 18,
        icon: Icon(Icons.more_horiz_rounded,
            color: WorkspacePalette.of(context).muted),
        onSelected: (value) {
          if (value == 'edit') onEdit();
          if (value == 'duplicate') onDuplicate();
          if (value == 'delete') onDelete();
        },
        itemBuilder: (context) => const [
          PopupMenuItem(value: 'edit', child: Text('编辑')),
          PopupMenuItem(value: 'duplicate', child: Text('复制一行')),
          PopupMenuItem(value: 'delete', child: Text('删除')),
        ],
      );
}

class CharacterDetailsPanel extends StatelessWidget {
  const CharacterDetailsPanel({
    super.key,
    required this.project,
    required this.character,
    required this.onEdit,
    required this.onDelete,
  });

  final ProjectData project;
  final CharacterProfile? character;
  final ValueChanged<CharacterProfile> onEdit;
  final ValueChanged<CharacterProfile> onDelete;

  @override
  Widget build(BuildContext context) {
    final current = character;
    return Container(
      color: WorkspacePalette.of(context).panel,
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
      child: current == null
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('人物资料',
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: WorkspacePalette.of(context).ink)),
              const SizedBox(height: 16),
              Text('还没有人物资料。先建立人物卡，写对白时就能随时查看语气与目标。',
                  style: TextStyle(
                      fontSize: 12,
                      height: 1.6,
                      color: WorkspacePalette.of(context).muted)),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                    child: Text('人物资料',
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: WorkspacePalette.of(context).ink))),
                PopupMenuButton<String>(
                  tooltip: '人物操作',
                  onSelected: (value) =>
                      value == 'edit' ? onEdit(current) : onDelete(current),
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'edit', child: Text('编辑人物')),
                    PopupMenuItem(value: 'delete', child: Text('删除人物')),
                  ],
                  icon: Icon(Icons.more_horiz_rounded,
                      color: WorkspacePalette.of(context).muted),
                ),
              ]),
              const SizedBox(height: 22),
              Center(
                  child: Column(children: [
                CharacterAvatar(character: current, size: 72),
                const SizedBox(height: 12),
                Text(current.name,
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: WorkspacePalette.of(context).ink)),
                if (current.nickname.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text('「${current.nickname}」',
                      style: TextStyle(
                          fontSize: 11,
                          color: WorkspacePalette.of(context).muted)),
                ],
                if (current.role.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                        color: WorkspacePalette.of(context).bubble,
                        borderRadius: BorderRadius.circular(20)),
                    child: Text(current.role,
                        style: TextStyle(
                            fontSize: 10,
                            color: WorkspacePalette.of(context).green)),
                  ),
                ],
              ])),
              const SizedBox(height: 28),
              _ProfileField(
                  label: '性格关键词', value: current.personality, empty: '还未填写'),
              _ProfileField(label: '说话风格', value: current.voice, empty: '还未填写'),
              _ProfileField(label: '当前目标', value: current.goal, empty: '还未填写'),
              if (current.notes.isNotEmpty)
                _ProfileField(label: '备注', value: current.notes, empty: ''),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => onEdit(current),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('编辑人物卡'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: WorkspacePalette.of(context).green,
                    side: BorderSide(color: WorkspacePalette.of(context).line),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(7)),
                  ),
                ),
              ),
            ]),
    );
  }
}

class _ProfileField extends StatelessWidget {
  const _ProfileField(
      {required this.label, required this.value, required this.empty});

  final String label;
  final String value;
  final String empty;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label,
              style: TextStyle(
                  fontSize: 10,
                  color: WorkspacePalette.of(context).muted,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(value.isEmpty ? empty : value,
              style: TextStyle(
                  fontSize: 12,
                  height: 1.6,
                  color: value.isEmpty
                      ? WorkspacePalette.of(context).muted
                      : WorkspacePalette.of(context).ink)),
        ]),
      );
}

class SceneDetails {
  const SceneDetails(
      {required this.title,
      required this.location,
      required this.time,
      required this.purpose});

  final String title;
  final String location;
  final String time;
  final String purpose;
}

class SceneDetailsDialog extends StatefulWidget {
  const SceneDetailsDialog({super.key, required this.scene});

  final SceneData scene;

  @override
  State<SceneDetailsDialog> createState() => _SceneDetailsDialogState();
}

class _SceneDetailsDialogState extends State<SceneDetailsDialog> {
  late final TextEditingController _title;
  late final TextEditingController _location;
  late final TextEditingController _time;
  late final TextEditingController _purpose;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.scene.title);
    _location = TextEditingController(text: widget.scene.location);
    _time = TextEditingController(text: widget.scene.time);
    _purpose = TextEditingController(text: widget.scene.purpose);
  }

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    _time.dispose();
    _purpose.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('场景信息'),
        content: SizedBox(
          width: 410,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            _DialogField(label: '场景名称', controller: _title),
            _DialogField(label: '地点', controller: _location),
            _DialogField(label: '时间 / 阶段', controller: _time),
            _DialogField(label: '场景目的', controller: _purpose, maxLines: 3),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(
              context,
              SceneDetails(
                title:
                    _title.text.trim().isEmpty ? '未命名场景' : _title.text.trim(),
                location: _location.text.trim(),
                time: _time.text.trim(),
                purpose: _purpose.text.trim(),
              ),
            ),
            child: const Text('保存'),
          ),
        ],
      );
}

class _DialogField extends StatelessWidget {
  const _DialogField(
      {required this.label, required this.controller, this.maxLines = 1});

  final String label;
  final TextEditingController controller;
  final int maxLines;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label,
              style: TextStyle(
                  fontSize: 11,
                  color: WorkspacePalette.of(context).muted,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 5),
          TextField(
            controller: controller,
            maxLines: maxLines,
            minLines: maxLines == 1 ? 1 : null,
            decoration: const InputDecoration(
                isDense: true,
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 11, vertical: 11)),
          ),
        ]),
      );
}

class LineComposer extends StatefulWidget {
  const LineComposer({
    super.key,
    required this.characters,
    this.project,
    this.initial,
    this.defaultCharacterId,
    this.initialType = DialogueLineType.dialogue,
  });

  final List<CharacterProfile> characters;
  final ProjectData? project;
  final DialogueLine? initial;
  final String? defaultCharacterId;
  final DialogueLineType initialType;

  @override
  State<LineComposer> createState() => _LineComposerState();
}

class _LineComposerState extends State<LineComposer> {
  late DialogueLineType _type;
  late String? _characterId;
  late final TextEditingController _text;
  late final TextEditingController _emotion;
  late final TextEditingController _note;
  late final TextEditingController _chapter;
  StoryTarget? _previousTarget;
  StoryTarget? _nextTarget;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _type = initial?.type ?? widget.initialType;
    _characterId = initial?.characterId ??
        widget.defaultCharacterId ??
        widget.characters.firstOrNull?.id;
    _text = TextEditingController(text: initial?.text ?? '');
    _emotion = TextEditingController(text: initial?.emotion ?? '');
    _note = TextEditingController(text: initial?.note ?? '');
    _chapter = TextEditingController(text: initial?.chapterTitle ?? '');
    _previousTarget = initial?.previousTarget;
    _nextTarget = initial?.nextTarget;
  }

  @override
  void dispose() {
    _text.dispose();
    _emotion.dispose();
    _note.dispose();
    _chapter.dispose();
    super.dispose();
  }

  void _save() {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    Navigator.pop(
      context,
      DialogueLine(
        id: widget.initial?.id ?? _newId(),
        type: _type,
        characterId: _type == DialogueLineType.dialogue ? _characterId : null,
        text: text,
        emotion: _emotion.text.trim(),
        note: _note.text.trim(),
        chapterTitle: _chapter.text.trim(),
        previousTarget: _previousTarget,
        nextTarget: _nextTarget,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDialogue = _type == DialogueLineType.dialogue;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
              color: WorkspacePalette.of(context).panel,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(14))),
          padding: const EdgeInsets.fromLTRB(20, 19, 20, 18),
          child: SingleChildScrollView(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Expanded(
                        child: Text(widget.initial == null ? '添加内容' : '编辑内容',
                            style: TextStyle(
                                fontSize: 16,
                                color: WorkspacePalette.of(context).ink,
                                fontWeight: FontWeight.w700))),
                    IconButton(
                        tooltip: '关闭',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded, size: 19)),
                  ]),
                  const SizedBox(height: 12),
                  SegmentedButton<DialogueLineType>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                          value: DialogueLineType.dialogue,
                          label: Text('对白'),
                          icon: Icon(Icons.chat_bubble_outline_rounded,
                              size: 16)),
                      ButtonSegment(
                          value: DialogueLineType.narration,
                          label: Text('旁白'),
                          icon: Icon(Icons.notes_rounded, size: 16)),
                      ButtonSegment(
                          value: DialogueLineType.action,
                          label: Text('动作'),
                          icon:
                              Icon(Icons.motion_photos_on_outlined, size: 16)),
                    ],
                    selected: {_type},
                    onSelectionChanged: (selection) =>
                        setState(() => _type = selection.first),
                  ),
                  if (isDialogue && widget.characters.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      initialValue: widget.characters
                              .any((character) => character.id == _characterId)
                          ? _characterId
                          : widget.characters.first.id,
                      decoration: const InputDecoration(
                          labelText: '说话人物',
                          prefixIcon:
                              Icon(Icons.person_outline_rounded, size: 19)),
                      items: [
                        for (final character in widget.characters)
                          DropdownMenuItem(
                              value: character.id, child: Text(character.name)),
                      ],
                      onChanged: (value) =>
                          setState(() => _characterId = value),
                    ),
                  ] else if (isDialogue) ...[
                    const SizedBox(height: 12),
                    Text('可先写下台词，之后再创建人物并补上说话人。',
                        style: TextStyle(
                            fontSize: 11,
                            color: WorkspacePalette.of(context).muted)),
                  ],
                  const SizedBox(height: 14),
                  TextField(
                    controller: _text,
                    autofocus: true,
                    minLines: 3,
                    maxLines: 7,
                    textInputAction: TextInputAction.newline,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: isDialogue
                          ? '台词内容'
                          : _type == DialogueLineType.narration
                              ? '旁白内容'
                              : '动作描述',
                      hintText: isDialogue ? '写下角色说的话…' : '写下这段场景中发生的事…',
                      alignLabelWithHint: true,
                    ),
                  ),
                  if (isDialogue) ...[
                    const SizedBox(height: 12),
                    TextField(
                        controller: _emotion,
                        decoration:
                            const InputDecoration(labelText: '情绪 / 语气（选填）')),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                      controller: _note,
                      decoration: const InputDecoration(labelText: '编者备注（选填）')),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('chapter-title-input'),
                    controller: _chapter,
                    decoration: const InputDecoration(
                      labelText: '小章节标题（选填）',
                      helperText: '在这条内容前开始新章节，可作为情节跳转目标。',
                      helperMaxLines: 2,
                    ),
                  ),
                  if (widget.project != null) ...[
                    const SizedBox(height: 16),
                    StoryTargetField(
                        project: widget.project!,
                        label: '上一情节',
                        value: _previousTarget,
                        onChanged: (value) =>
                            setState(() => _previousTarget = value)),
                    const SizedBox(height: 12),
                    StoryTargetField(
                        project: widget.project!,
                        label: '下一情节',
                        value: _nextTarget,
                        onChanged: (value) =>
                            setState(() => _nextTarget = value)),
                  ],
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: _text.text.trim().isEmpty ? null : _save,
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: Text(widget.initial == null ? '加入场景' : '保存修改'),
                    style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13)),
                  ),
                ]),
          ),
        ),
      ),
    );
  }
}
