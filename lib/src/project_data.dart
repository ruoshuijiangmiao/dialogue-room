import 'package:characters/characters.dart';

enum DialogueLineType { dialogue, narration, action }

extension DialogueLineTypeLabel on DialogueLineType {
  String get label => switch (this) {
        DialogueLineType.dialogue => '对白',
        DialogueLineType.narration => '旁白',
        DialogueLineType.action => '动作',
      };

  static DialogueLineType parse(Object? value) =>
      DialogueLineType.values.firstWhere((type) => type.name == value,
          orElse: () => DialogueLineType.dialogue);
}

class CharacterProfile {
  const CharacterProfile({
    required this.id,
    required this.name,
    this.nickname = '',
    this.role = '',
    this.personality = '',
    this.voice = '',
    this.goal = '',
    this.notes = '',
    this.colorValue = 0xFF5F8F75,
    this.avatarText = '',
    this.avatarTextColorValue = 0xFFFFFFFF,
  });

  final String id;
  final String name;
  final String nickname;
  final String role;
  final String personality;
  final String voice;
  final String goal;
  final String notes;
  final int colorValue;
  final String avatarText;
  final int avatarTextColorValue;

  String get avatarLabel {
    final custom = _firstCharacter(avatarText);
    if (custom.isNotEmpty) return custom;
    final initial = _firstCharacter(name);
    return initial.isEmpty ? '?' : initial;
  }

  factory CharacterProfile.fromJson(Map<String, dynamic> json) =>
      CharacterProfile(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '未命名角色',
        nickname: json['nickname'] as String? ?? '',
        role: json['role'] as String? ?? '',
        personality: json['personality'] as String? ?? '',
        voice: json['voice'] as String? ?? '',
        goal: json['goal'] as String? ?? '',
        notes: json['notes'] as String? ?? '',
        colorValue: json['colorValue'] as int? ?? 0xFF5F8F75,
        avatarText:
            _firstCharacter(_optionalField<String>(json, 'avatarText', '')),
        avatarTextColorValue:
            _optionalField<int>(json, 'avatarTextColorValue', 0xFFFFFFFF),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'nickname': nickname,
        'role': role,
        'personality': personality,
        'voice': voice,
        'goal': goal,
        'notes': notes,
        'colorValue': colorValue,
        'avatarText': _firstCharacter(avatarText),
        'avatarTextColorValue': avatarTextColorValue,
      };
}

String _firstCharacter(String value) =>
    value.trim().characters.firstOrNull ?? '';

T _optionalField<T>(Map<String, dynamic> json, String key, T fallback) {
  if (!json.containsKey(key)) return fallback;
  final value = json[key];
  if (value is! T) throw FormatException('Invalid $key field.');
  return value;
}

/// A destination within this project. A null line identity means scene start.
class StoryTarget {
  const StoryTarget({required this.sceneId, this.lineId});

  final String sceneId;
  final String? lineId;

  factory StoryTarget.fromJson(Map<String, dynamic> json) {
    final sceneId = json['sceneId'];
    final lineId = json['lineId'];
    if (sceneId is! String ||
        sceneId.trim().isEmpty ||
        (lineId != null && (lineId is! String || lineId.trim().isEmpty))) {
      throw const FormatException('Invalid story destination.');
    }
    return StoryTarget(sceneId: sceneId, lineId: lineId as String?);
  }

  Map<String, dynamic> toJson() => {'sceneId': sceneId, 'lineId': lineId};

  StoryTarget copyWith(
          {String? sceneId, String? lineId, bool clearLine = false}) =>
      StoryTarget(
        sceneId: sceneId ?? this.sceneId,
        lineId: clearLine ? null : lineId ?? this.lineId,
      );

  @override
  bool operator ==(Object other) =>
      other is StoryTarget &&
      other.sceneId == sceneId &&
      other.lineId == lineId;

  @override
  int get hashCode => Object.hash(sceneId, lineId);
}

class DialogueLine {
  const DialogueLine({
    required this.id,
    required this.type,
    this.characterId,
    this.text = '',
    this.emotion = '',
    this.note = '',
    this.chapterTitle = '',
    this.previousTarget,
    this.nextTarget,
  });

  final String id;
  final DialogueLineType type;
  final String? characterId;
  final String text;
  final String emotion;
  final String note;
  final String chapterTitle;
  final StoryTarget? previousTarget;
  final StoryTarget? nextTarget;

  factory DialogueLine.fromJson(Map<String, dynamic> json) => DialogueLine(
        id: json['id'] as String? ?? '',
        type: DialogueLineTypeLabel.parse(json['type']),
        characterId: json['characterId'] as String?,
        text: json['text'] as String? ?? '',
        emotion: json['emotion'] as String? ?? '',
        note: json['note'] as String? ?? '',
        chapterTitle: _optionalField<String>(json, 'chapterTitle', ''),
        previousTarget: json['previousTarget'] == null
            ? null
            : StoryTarget.fromJson(
                Map<String, dynamic>.from(json['previousTarget'] as Map)),
        nextTarget: json['nextTarget'] == null
            ? null
            : StoryTarget.fromJson(
                Map<String, dynamic>.from(json['nextTarget'] as Map)),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'characterId': characterId,
        'text': text,
        'emotion': emotion,
        'note': note,
        'chapterTitle': chapterTitle,
        'previousTarget': previousTarget?.toJson(),
        'nextTarget': nextTarget?.toJson(),
      };

  DialogueLine copyWith({
    DialogueLineType? type,
    String? characterId,
    String? text,
    String? emotion,
    String? note,
    String? chapterTitle,
    StoryTarget? previousTarget,
    StoryTarget? nextTarget,
    bool clearCharacter = false,
    bool clearPreviousTarget = false,
    bool clearNextTarget = false,
  }) =>
      DialogueLine(
        id: id,
        type: type ?? this.type,
        characterId: clearCharacter ? null : characterId ?? this.characterId,
        text: text ?? this.text,
        emotion: emotion ?? this.emotion,
        note: note ?? this.note,
        chapterTitle: chapterTitle ?? this.chapterTitle,
        previousTarget:
            clearPreviousTarget ? null : previousTarget ?? this.previousTarget,
        nextTarget: clearNextTarget ? null : nextTarget ?? this.nextTarget,
      );
}

class SceneData {
  const SceneData({
    required this.id,
    required this.title,
    this.location = '',
    this.time = '',
    this.purpose = '',
    this.characterIds = const [],
    this.lines = const [],
    this.revision = 0,
  });

  final String id;
  final String title;
  final String location;
  final String time;
  final String purpose;
  final List<String> characterIds;
  final List<DialogueLine> lines;
  final int revision;

  factory SceneData.fromJson(Map<String, dynamic> json) => SceneData(
        id: json['id'] as String? ?? '',
        title: json['title'] as String? ?? '未命名场景',
        location: json['location'] as String? ?? '',
        time: json['time'] as String? ?? '',
        purpose: json['purpose'] as String? ?? '',
        characterIds:
            (json['characterIds'] as List<dynamic>? ?? []).cast<String>(),
        lines: (json['lines'] as List<dynamic>? ?? [])
            .map((line) =>
                DialogueLine.fromJson(Map<String, dynamic>.from(line as Map)))
            .toList(),
        revision: json['revision'] as int? ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'location': location,
        'time': time,
        'purpose': purpose,
        'characterIds': characterIds,
        'lines': lines.map((line) => line.toJson()).toList(),
        'revision': revision,
      };

  SceneData copyWith({
    String? title,
    String? location,
    String? time,
    String? purpose,
    List<String>? characterIds,
    List<DialogueLine>? lines,
    int? revision,
  }) =>
      SceneData(
        id: id,
        title: title ?? this.title,
        location: location ?? this.location,
        time: time ?? this.time,
        purpose: purpose ?? this.purpose,
        characterIds: characterIds ?? this.characterIds,
        lines: lines ?? this.lines,
        revision: revision ?? this.revision,
      );
}

class ProjectData {
  const ProjectData({
    required this.id,
    required this.name,
    required this.characters,
    required this.scenes,
    this.revision = 0,
    this.serverRevision = 0,
    this.syncedRevision = 0,
  });

  final String id;
  final String name;
  final List<CharacterProfile> characters;
  final List<SceneData> scenes;
  final int revision;
  final int serverRevision;
  final int syncedRevision;

  bool hasStoryTarget(StoryTarget target) {
    final scene =
        scenes.where((scene) => scene.id == target.sceneId).firstOrNull;
    if (scene == null) return false;
    return target.lineId == null ||
        scene.lines.any((line) =>
            line.id == target.lineId && line.chapterTitle.trim().isNotEmpty);
  }

  String storyTargetLabel(StoryTarget target) {
    final scene =
        scenes.where((scene) => scene.id == target.sceneId).firstOrNull;
    if (scene == null) return '目标已删除';
    if (target.lineId == null) return scene.title;
    final line = scene.lines
        .where((line) =>
            line.id == target.lineId && line.chapterTitle.trim().isNotEmpty)
        .firstOrNull;
    return line == null ? '目标已删除' : '${scene.title} · ${line.chapterTitle}';
  }

  factory ProjectData.fromJson(Map<String, dynamic> json) => ProjectData(
        id: json['id'] as String? ?? 'project',
        name: json['name'] as String? ?? '新建项目',
        characters: (json['characters'] as List<dynamic>? ?? [])
            .map((character) => CharacterProfile.fromJson(
                Map<String, dynamic>.from(character as Map)))
            .toList(),
        scenes: (json['scenes'] as List<dynamic>? ?? [])
            .map((scene) =>
                SceneData.fromJson(Map<String, dynamic>.from(scene as Map)))
            .toList(),
        revision: json['revision'] as int? ?? 0,
        serverRevision: json['serverRevision'] as int? ?? 0,
        syncedRevision:
            json['syncedRevision'] as int? ?? (json['revision'] as int? ?? 0),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'characters':
            characters.map((character) => character.toJson()).toList(),
        'scenes': scenes.map((scene) => scene.toJson()).toList(),
        'revision': revision,
        'serverRevision': serverRevision,
        'syncedRevision': syncedRevision,
      };

  ProjectData copyWith({
    String? name,
    List<CharacterProfile>? characters,
    List<SceneData>? scenes,
    int? revision,
    int? serverRevision,
    int? syncedRevision,
  }) =>
      ProjectData(
        id: id,
        name: name ?? this.name,
        characters: characters ?? this.characters,
        scenes: scenes ?? this.scenes,
        revision: revision ?? this.revision,
        serverRevision: serverRevision ?? this.serverRevision,
        syncedRevision: syncedRevision ?? this.syncedRevision,
      );

  factory ProjectData.demo() {
    const reader = CharacterProfile(
      id: 'reader',
      name: '周宁',
      nickname: '小周',
      role: '读书会志愿者',
      personality: '热心、留意细节',
      voice: '句子短，习惯先确认情况',
      goal: '准备好第一次读书会',
      colorValue: 0xFF6C9C82,
    );
    const librarian = CharacterProfile(
      id: 'librarian',
      name: '陈远',
      role: '图书馆管理员',
      personality: '冷静、观察细致',
      voice: '语气平稳，安排清楚',
      goal: '协助读书会准时开始',
      colorValue: 0xFF8291A8,
    );
    const scene = SceneData(
      id: 'scene-reading-club',
      title: '读书会开场前',
      location: '社区图书馆 · 阅览室',
      time: '上午',
      purpose: '在读书会开始前布置阅览室',
      characterIds: ['reader', 'librarian'],
      lines: [
        DialogueLine(
          id: 'line-1',
          type: DialogueLineType.narration,
          text: '阳光透过阅览室的窗户，桌上摆着几摞书。',
        ),
        DialogueLine(
          id: 'line-2',
          type: DialogueLineType.dialogue,
          characterId: 'reader',
          text: '你看，这里还少一把椅子。',
          emotion: '压低声音',
        ),
        DialogueLine(
          id: 'line-3',
          type: DialogueLineType.dialogue,
          characterId: 'librarian',
          text: '储物间里还有，我去搬一把。',
        ),
        DialogueLine(
          id: 'line-4',
          type: DialogueLineType.action,
          text: '陈远推开储物间的门。',
        ),
        DialogueLine(
          id: 'line-5',
          type: DialogueLineType.dialogue,
          characterId: 'reader',
          text: '要不要顺便拿两支笔？',
          emotion: '想起一件事',
        ),
      ],
    );
    return const ProjectData(
      id: 'dialogue-studio-demo',
      name: '示例项目',
      characters: [reader, librarian],
      scenes: [scene],
    );
  }
}

String exportSceneAsMarkdown(ProjectData project, SceneData scene) {
  final characters = {
    for (final character in project.characters) character.id: character
  };
  final output = StringBuffer('# ${scene.title}\n');
  if (scene.location.isNotEmpty || scene.time.isNotEmpty) {
    output.writeln('\n_${[
      scene.location,
      scene.time
    ].where((value) => value.isNotEmpty).join(' · ')}_');
  }
  output.writeln();
  for (final line in scene.lines) {
    if (line.chapterTitle.trim().isNotEmpty) {
      output.writeln('## ${line.chapterTitle}\n');
    }
    switch (line.type) {
      case DialogueLineType.dialogue:
        final name = characters[line.characterId]?.name ?? '未指定角色';
        final cue = line.emotion.isEmpty ? '' : '（${line.emotion}）';
        output.writeln('**$name**$cue：${line.text}');
      case DialogueLineType.narration:
        output.writeln('> 旁白：${line.text}');
      case DialogueLineType.action:
        output.writeln('*${line.text}*');
    }
    if (line.note.isNotEmpty) output.writeln('> 编者注：${line.note}');
    _writeStoryLinks(output, project, line);
    output.writeln();
  }
  return output.toString().trimRight();
}

String exportSceneAsPlainText(ProjectData project, SceneData scene) {
  final characters = {
    for (final character in project.characters) character.id: character
  };
  final output = StringBuffer(scene.title);
  if (scene.location.isNotEmpty || scene.time.isNotEmpty) {
    output.write('\n${[
      scene.location,
      scene.time
    ].where((value) => value.isNotEmpty).join(' · ')}');
  }
  output.write('\n\n');
  for (final line in scene.lines) {
    if (line.chapterTitle.trim().isNotEmpty) {
      output.writeln('【小章节】${line.chapterTitle}\n');
    }
    switch (line.type) {
      case DialogueLineType.dialogue:
        final name = characters[line.characterId]?.name ?? '未指定角色';
        final cue = line.emotion.isEmpty ? '' : '（${line.emotion}）';
        output.writeln('$name$cue：${line.text}');
      case DialogueLineType.narration:
        output.writeln('旁白：${line.text}');
      case DialogueLineType.action:
        output.writeln('【动作】${line.text}');
    }
    if (line.note.isNotEmpty) output.writeln('编者注：${line.note}');
    _writeStoryLinks(output, project, line);
    output.writeln();
  }
  return output.toString().trimRight();
}

void _writeStoryLinks(
    StringBuffer output, ProjectData project, DialogueLine line) {
  if (line.previousTarget case final previous?) {
    output.writeln('上一情节：${project.storyTargetLabel(previous)}');
  }
  if (line.nextTarget case final next?) {
    output.writeln('下一情节：${project.storyTargetLabel(next)}');
  }
}
