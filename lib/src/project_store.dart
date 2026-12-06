import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'project_data.dart';

abstract interface class ProjectRepository {
  Future<ProjectData> load();
  Future<void> save(ProjectData project);
}

abstract interface class ProjectLibraryRepository implements ProjectRepository {
  Future<List<ProjectData>> listProjects();
  Future<ProjectData> createProject(String name);
  Future<ProjectData> selectProject(String projectId);
  Future<void> saveAndSelect(ProjectData project);
}

class JsonProjectStore implements ProjectLibraryRepository {
  JsonProjectStore({Future<Directory> Function()? directoryProvider})
      : _directoryProvider =
            directoryProvider ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _directoryProvider;
  static final Map<String, Future<void>> _queues = {};

  Future<File> get _file async {
    final directory = await _directoryProvider();
    return File(path.join(directory.path, 'dialogue_studio_projects.json'));
  }

  Future<T> _serialized<T>(Future<T> Function(File file) operation) async {
    final file = await _file;
    var key = path.normalize(file.absolute.path);
    if (Platform.isWindows) key = key.toLowerCase();
    final previous = _queues[key] ?? Future<void>.value();
    final pending = previous.then((_) => operation(file));
    late final Future<void> completion;
    completion = pending
        .then<void>((_) {}, onError: (Object _, StackTrace __) {})
        .whenComplete(() {
      if (identical(_queues[key], completion)) _queues.remove(key);
    });
    _queues[key] = completion;
    return pending;
  }

  Future<_ProjectLibrary> _read(File file) async {
    if (!await file.exists()) {
      final legacy = File(path.join(file.parent.path, 'dialogue_studio.json'));
      final project = await legacy.exists()
          ? _decodeProject(jsonDecode(await legacy.readAsString()))
          : ProjectData.demo();
      final library = _ProjectLibrary(project.id, [project]);
      // Keep the original single-project file untouched for recovery.
      await _write(file, library);
      return library;
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map ||
        decoded['schemaVersion'] != 1 ||
        decoded['activeProjectId'] is! String ||
        decoded['projects'] is! List) {
      throw const FormatException('Invalid project library.');
    }
    final projects = (decoded['projects'] as List).map(_decodeProject).toList();
    final ids = projects.map((project) => project.id).toSet();
    if (projects.isEmpty ||
        ids.length != projects.length ||
        !ids.contains(decoded['activeProjectId'])) {
      throw const FormatException('Project library identities are invalid.');
    }
    return _ProjectLibrary(decoded['activeProjectId'] as String, projects);
  }

  static ProjectData _decodeProject(Object? value) {
    if (value is! Map ||
        value['id'] is! String ||
        (value['id'] as String).trim().isEmpty ||
        value['name'] is! String ||
        value['characters'] is! List ||
        value['scenes'] is! List) {
      throw const FormatException('Invalid project data.');
    }
    try {
      _validateFields(value, integerFields: const [
        'revision',
        'serverRevision',
        'syncedRevision'
      ]);
      for (final character in value['characters'] as List) {
        if (character is! Map ||
            !_isId(character['id']) ||
            character['name'] is! String) {
          throw const FormatException('Invalid character data.');
        }
        _validateFields(character, textFields: const [
          'nickname',
          'role',
          'personality',
          'voice',
          'goal',
          'notes',
          'avatarText',
        ], integerFields: const [
          'colorValue',
          'avatarTextColorValue',
        ]);
      }
      for (final scene in value['scenes'] as List) {
        if (scene is! Map || !_isId(scene['id']) || scene['title'] is! String) {
          throw const FormatException('Invalid scene data.');
        }
        _validateFields(scene,
            textFields: const ['location', 'time', 'purpose'],
            integerFields: const ['revision']);
        if (scene.containsKey('characterIds') &&
            (scene['characterIds'] is! List ||
                !(scene['characterIds'] as List).every((id) => id is String))) {
          throw const FormatException('Invalid scene character identities.');
        }
        if (scene.containsKey('lines') && scene['lines'] is! List) {
          throw const FormatException('Invalid scene dialogue.');
        }
        for (final line in scene['lines'] as List? ?? const []) {
          if (line is! Map ||
              !_isId(line['id']) ||
              !DialogueLineType.values
                  .any((type) => type.name == line['type']) ||
              (line['characterId'] != null && line['characterId'] is! String)) {
            throw const FormatException('Invalid dialogue line.');
          }
          _validateFields(line,
              textFields: const ['text', 'emotion', 'note', 'chapterTitle']);
          _validateStoryTarget(line['previousTarget']);
          _validateStoryTarget(line['nextTarget']);
        }
      }
      return ProjectData.fromJson(Map<String, dynamic>.from(value));
    } on Object catch (error) {
      throw FormatException('Invalid project data: $error');
    }
  }

  static bool _isId(Object? value) =>
      value is String && value.trim().isNotEmpty;

  static void _validateStoryTarget(Object? value) {
    if (value == null) return;
    if (value is! Map ||
        !_isId(value['sceneId']) ||
        (value['lineId'] != null && !_isId(value['lineId']))) {
      throw const FormatException('Invalid story destination.');
    }
  }

  static void _validateFields(Map value,
      {List<String> textFields = const [],
      List<String> integerFields = const []}) {
    if (textFields
            .any((key) => value.containsKey(key) && value[key] is! String) ||
        integerFields
            .any((key) => value.containsKey(key) && value[key] is! int)) {
      throw const FormatException('Invalid project field type.');
    }
  }

  Future<void> _write(File file, _ProjectLibrary library) async {
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
        jsonEncode({
          'schemaVersion': 1,
          'activeProjectId': library.activeProjectId,
          'projects':
              library.projects.map((project) => project.toJson()).toList(),
        }),
        flush: true);
    await temporary.rename(file.path);
  }

  @override
  Future<ProjectData> load() => _serialized((file) async {
        final library = await _read(file);
        return library.projects
            .firstWhere((project) => project.id == library.activeProjectId);
      });

  @override
  Future<List<ProjectData>> listProjects() => _serialized((file) async {
        final library = await _read(file);
        return List<ProjectData>.unmodifiable(library.projects);
      });

  @override
  Future<void> save(ProjectData project) => _save(project, select: false);

  @override
  Future<void> saveAndSelect(ProjectData project) =>
      _save(project, select: true);

  Future<void> _save(ProjectData project, {required bool select}) =>
      _serialized((file) async {
        _decodeProject(project.toJson());
        final library = await _read(file);
        final exists = library.projects.any((entry) => entry.id == project.id);
        final updated = [
          for (final entry in library.projects)
            if (entry.id == project.id) project else entry,
          if (!exists) project,
        ];
        await _write(
            file,
            _ProjectLibrary(
                select ? project.id : library.activeProjectId, updated));
      });

  @override
  Future<ProjectData> createProject(String name) => _serialized((file) async {
        final title = name.trim();
        if (title.isEmpty || title.runes.length > 80) {
          throw ArgumentError.value(name, 'name', 'Use 1 to 80 characters.');
        }
        final library = await _read(file);
        final random = Random.secure();
        String id;
        do {
          id = List.generate(16,
                  (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
              .join();
        } while (library.projects.any((project) => project.id == id));
        final project = ProjectData(
          id: id,
          name: title,
          characters: const [],
          scenes: const [],
        );
        await _write(file, _ProjectLibrary(id, [...library.projects, project]));
        return project;
      });

  @override
  Future<ProjectData> selectProject(String projectId) =>
      _serialized((file) async {
        final library = await _read(file);
        final selected = library.projects
            .where((project) => project.id == projectId)
            .firstOrNull;
        if (selected == null) {
          throw StateError('The selected project does not exist.');
        }
        await _write(file, _ProjectLibrary(projectId, library.projects));
        return selected;
      });
}

class _ProjectLibrary {
  const _ProjectLibrary(this.activeProjectId, this.projects);
  final String activeProjectId;
  final List<ProjectData> projects;
}
