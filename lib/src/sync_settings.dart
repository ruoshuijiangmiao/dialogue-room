import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

enum SyncDirection { pcToAndroid, androidToPc }

abstract interface class SyncSettingsRepository {
  Future<SyncSettings> load();
  Future<void> save(SyncSettings settings);
}

class SavedSyncHost {
  const SavedSyncHost({required this.name, required this.address});

  final String name;
  final String address;

  factory SavedSyncHost.fromJson(Map<String, dynamic> json) => SavedSyncHost(
        name: json['name'] as String? ?? '',
        address: json['address'] as String? ?? '',
      );

  Map<String, String> toJson() => {'name': name, 'address': address};
}

class SyncSettings {
  const SyncSettings({
    this.savedHosts = const [],
    this.autoSaveIntervalMinutes = 5,
    this.syncDirection = SyncDirection.pcToAndroid,
  });

  final List<SavedSyncHost> savedHosts;
  final int autoSaveIntervalMinutes;
  final SyncDirection syncDirection;

  factory SyncSettings.fromJson(Map<String, dynamic> json) => SyncSettings(
        savedHosts: (json['savedHosts'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((host) =>
                SavedSyncHost.fromJson(Map<String, dynamic>.from(host)))
            .where((host) => host.address.isNotEmpty)
            .toList(),
        autoSaveIntervalMinutes: (json['autoSaveIntervalMinutes'] as int?) ?? 5,
        syncDirection: SyncDirection.values.firstWhere(
          (direction) => direction.name == json['syncDirection'],
          orElse: () => SyncDirection.pcToAndroid,
        ),
      );

  Map<String, Object?> toJson() => {
        'savedHosts': savedHosts.map((host) => host.toJson()).toList(),
        'autoSaveIntervalMinutes': autoSaveIntervalMinutes,
        'syncDirection': syncDirection.name,
      };

  SyncSettings copyWith({
    List<SavedSyncHost>? savedHosts,
    int? autoSaveIntervalMinutes,
    SyncDirection? syncDirection,
  }) =>
      SyncSettings(
        savedHosts: savedHosts ?? this.savedHosts,
        autoSaveIntervalMinutes:
            autoSaveIntervalMinutes ?? this.autoSaveIntervalMinutes,
        syncDirection: syncDirection ?? this.syncDirection,
      );

  SyncSettings rememberHost(SavedSyncHost host) {
    final address = host.address.trim();
    final updated = [
      SavedSyncHost(name: host.name.trim(), address: address),
      ...savedHosts.where((saved) => saved.address != address),
    ];
    return copyWith(savedHosts: updated);
  }

  SyncSettings removeHost(String address) => copyWith(
        savedHosts:
            savedHosts.where((host) => host.address != address).toList(),
      );
}

class JsonSyncSettingsStore implements SyncSettingsRepository {
  JsonSyncSettingsStore({
    Future<Directory> Function()? directoryProvider,
  }) : _directoryProvider =
            directoryProvider ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _directoryProvider;

  Future<File> get _file async => File(path.join(
      (await _directoryProvider()).path, 'dialogue_sync_settings.json'));

  @override
  Future<SyncSettings> load() async {
    final file = await _file;
    if (!await file.exists()) return const SyncSettings();
    final decoded = jsonDecode(await file.readAsString());
    return SyncSettings.fromJson(Map<String, dynamic>.from(decoded as Map));
  }

  @override
  Future<void> save(SyncSettings settings) async {
    final file = await _file;
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(settings.toJson()), flush: true);
    await temporary.rename(file.path);
  }
}
