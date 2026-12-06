import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'project_data.dart';

class ProjectHistoryEntry {
  const ProjectHistoryEntry({required this.savedAt, required this.project});

  final DateTime savedAt;
  final ProjectData project;

  factory ProjectHistoryEntry.fromJson(Map<String, dynamic> json) =>
      ProjectHistoryEntry(
        savedAt: DateTime.parse(json['savedAt'] as String),
        project: ProjectData.fromJson(
            Map<String, dynamic>.from(json['project'] as Map)),
      );

  Map<String, Object?> toJson() => {
        'savedAt': savedAt.toIso8601String(),
        'project': project.toJson(),
      };
}

abstract interface class ProjectHistoryRepository {
  Future<List<ProjectHistoryEntry>> load();
  Future<void> add(ProjectHistoryEntry entry);
}

class JsonProjectHistoryStore implements ProjectHistoryRepository {
  JsonProjectHistoryStore({
    Future<Directory> Function()? directoryProvider,
  }) : _directoryProvider =
            directoryProvider ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _directoryProvider;
  static final Map<String, Future<void>> _writeQueues = {};

  Future<File> get _file async => File(path.join(
        (await _directoryProvider()).path,
        'dialogue_project_history.json',
      ));

  @override
  Future<List<ProjectHistoryEntry>> load() async {
    final file = await _file;
    if (!await file.exists()) return const [];
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! List || decoded.any((entry) => entry is! Map)) {
      throw const FormatException('Project history must be a list of entries.');
    }
    try {
      return decoded
          .map((entry) => ProjectHistoryEntry.fromJson(
              Map<String, dynamic>.from(entry as Map)))
          .toList()
        ..sort((a, b) => b.savedAt.compareTo(a.savedAt));
    } on Object catch (error) {
      throw FormatException('Project history entry is invalid: $error');
    }
  }

  @override
  Future<void> add(ProjectHistoryEntry entry) async {
    final file = await _file;
    final queueKey = path.normalize(file.absolute.path);
    final previousWrite = _writeQueues[queueKey] ?? Future<void>.value();
    final operation = previousWrite.then((_) async {
      final entries = [...await load()];
      entries.add(entry);
      entries.sort((a, b) => b.savedAt.compareTo(a.savedAt));
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(
        jsonEncode(entries.map((item) => item.toJson()).toList()),
        flush: true,
      );
      await temporary.rename(file.path);
    });
    _writeQueues[queueKey] = operation.catchError((Object _) {});
    await operation;
  }
}
