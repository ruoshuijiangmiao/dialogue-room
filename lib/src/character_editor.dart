import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'project_data.dart';

const _avatarColors = [
  0xFF6C9C82,
  0xFF8291A8,
  0xFFC28A64,
  0xFF9886AF,
  0xFF5594A0,
  0xFF202923,
  0xFFFFFFFF,
];

class CharacterAvatar extends StatelessWidget {
  const CharacterAvatar({super.key, required this.character, this.size = 36});

  final CharacterProfile character;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '${character.name}的头像',
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: Color(character.colorValue),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text(
            character.avatarLabel,
            style: TextStyle(
              color: Color(character.avatarTextColorValue),
              fontSize: size * .42,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
}

class CharacterEditorDialog extends StatefulWidget {
  const CharacterEditorDialog({
    super.key,
    this.initial,
    required this.colorValue,
  });

  final CharacterProfile? initial;
  final int colorValue;

  @override
  State<CharacterEditorDialog> createState() => _CharacterEditorDialogState();
}

class _CharacterEditorDialogState extends State<CharacterEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _nickname;
  late final TextEditingController _role;
  late final TextEditingController _personality;
  late final TextEditingController _voice;
  late final TextEditingController _goal;
  late final TextEditingController _notes;
  late final TextEditingController _avatarText;
  late final TextEditingController _backgroundColor;
  late final TextEditingController _textColor;
  late int _colorValue;
  late int _textColorValue;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _name = TextEditingController(text: initial?.name ?? '');
    _nickname = TextEditingController(text: initial?.nickname ?? '');
    _role = TextEditingController(text: initial?.role ?? '');
    _personality = TextEditingController(text: initial?.personality ?? '');
    _voice = TextEditingController(text: initial?.voice ?? '');
    _goal = TextEditingController(text: initial?.goal ?? '');
    _notes = TextEditingController(text: initial?.notes ?? '');
    _avatarText = TextEditingController(text: initial?.avatarText ?? '');
    _colorValue = initial?.colorValue ?? widget.colorValue;
    _textColorValue = initial?.avatarTextColorValue ?? 0xFFFFFFFF;
    _backgroundColor = TextEditingController(text: _hex(_colorValue));
    _textColor = TextEditingController(text: _hex(_textColorValue));
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _nickname,
      _role,
      _personality,
      _voice,
      _goal,
      _notes,
      _avatarText,
      _backgroundColor,
      _textColor,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String _hex(int value) =>
      (value & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

  int? _parseColor(String value) {
    final hex = value.trim().replaceFirst(RegExp(r'^#'), '');
    if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(hex)) return null;
    return 0xFF000000 | int.parse(hex, radix: 16);
  }

  CharacterProfile _profile() => CharacterProfile(
        id: widget.initial?.id ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        name: _name.text.trim(),
        nickname: _nickname.text.trim(),
        role: _role.text.trim(),
        personality: _personality.text.trim(),
        voice: _voice.text.trim(),
        goal: _goal.text.trim(),
        notes: _notes.text.trim(),
        colorValue: _colorValue,
        avatarText: _avatarText.text.trim().characters.firstOrNull ?? '',
        avatarTextColorValue: _textColorValue,
      );

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(context, _profile());
  }

  Widget _field({
    required String label,
    required TextEditingController controller,
    String? keyName,
    String? hint,
    int maxLines = 1,
    bool isRequired = false,
    bool refreshPreview = false,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextFormField(
          key: keyName == null ? null : ValueKey(keyName),
          controller: controller,
          minLines: 1,
          maxLines: maxLines,
          onChanged: refreshPreview ? (_) => setState(() {}) : null,
          validator: isRequired
              ? (value) =>
                  value == null || value.trim().isEmpty ? '请填写姓名' : null
              : null,
          decoration: InputDecoration(labelText: label, hintText: hint),
        ),
      );

  Widget _colorPicker({
    required String label,
    required String keyName,
    required TextEditingController controller,
    required int selected,
    required ValueChanged<int> onChanged,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 6),
          Wrap(spacing: 4, runSpacing: 4, children: [
            for (final color in _avatarColors)
              Semantics(
                button: true,
                selected: selected == color,
                label: '$label #${_hex(color)}',
                child: Tooltip(
                  message: '#${_hex(color)}',
                  child: InkResponse(
                    onTap: () => setState(() {
                      controller.text = _hex(color);
                      onChanged(color);
                    }),
                    radius: 24,
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Center(
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Color(color),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Theme.of(context).colorScheme.outline,
                            ),
                          ),
                          child: selected == color
                              ? Icon(Icons.check_rounded,
                                  size: 18,
                                  color: ThemeData.estimateBrightnessForColor(
                                              Color(color)) ==
                                          Brightness.dark
                                      ? Colors.white
                                      : Colors.black)
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
          const SizedBox(height: 6),
          TextFormField(
            key: ValueKey(keyName),
            controller: controller,
            autocorrect: false,
            enableSuggestions: false,
            inputFormatters: [LengthLimitingTextInputFormatter(7)],
            autovalidateMode: AutovalidateMode.onUserInteraction,
            decoration: InputDecoration(
              labelText: '$label色值',
              hintText: '例如：39785B 或 #39785B',
              errorMaxLines: 3,
            ),
            validator: (value) => _parseColor(value ?? '') == null
                ? '请输入 6 位十六进制颜色，如 39785B'
                : null,
            onChanged: (value) {
              final color = _parseColor(value);
              if (color != null) setState(() => onChanged(color));
            },
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.initial == null ? '新建人物' : '编辑人物'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                      child: CharacterAvatar(character: _profile(), size: 64)),
                  const SizedBox(height: 20),
                  _field(
                      label: '姓名 *',
                      controller: _name,
                      keyName: 'character-name-input',
                      hint: '例如：周宁',
                      isRequired: true,
                      refreshPreview: true),
                  TextFormField(
                    key: const ValueKey('avatar-character-input'),
                    controller: _avatarText,
                    inputFormatters: [
                      LengthLimitingTextInputFormatter(1,
                          maxLengthEnforcement: MaxLengthEnforcement
                              .truncateAfterCompositionEnds),
                    ],
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: '自定义头像字符',
                      helperText: '留空用姓名首字，也可输入一个汉字、字母或表情。',
                      helperMaxLines: 3,
                    ),
                  ),
                  const SizedBox(height: 16),
                  _colorPicker(
                      label: '头像背景',
                      keyName: 'avatar-background-color-input',
                      controller: _backgroundColor,
                      selected: _colorValue,
                      onChanged: (value) => _colorValue = value),
                  _colorPicker(
                      label: '头像文字',
                      keyName: 'avatar-text-color-input',
                      controller: _textColor,
                      selected: _textColorValue,
                      onChanged: (value) => _textColorValue = value),
                  const Divider(),
                  const SizedBox(height: 12),
                  _field(label: '昵称', controller: _nickname),
                  _field(label: '身份 / 定位', controller: _role),
                  _field(label: '性格关键词', controller: _personality, maxLines: 2),
                  _field(label: '说话风格', controller: _voice, maxLines: 2),
                  _field(label: '目标与冲突', controller: _goal, maxLines: 2),
                  _field(
                      label: '备注',
                      controller: _notes,
                      keyName: 'character-notes-input',
                      maxLines: 2),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(onPressed: _save, child: const Text('保存人物')),
        ],
      );
}
