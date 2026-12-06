import 'package:dialogue_studio/src/character_editor.dart';
import 'package:dialogue_studio/src/project_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _openEditor(
  WidgetTester tester, {
  CharacterProfile? initial,
  ValueChanged<CharacterProfile>? onSaved,
  ThemeData? theme,
}) async {
  await tester.pumpWidget(MaterialApp(
    theme: theme,
    home: Scaffold(
      body: Builder(
          builder: (context) => TextButton(
                onPressed: () async {
                  final result = await showDialog<CharacterProfile>(
                    context: context,
                    builder: (_) => CharacterEditorDialog(
                      initial: initial,
                      colorValue: 0xFF6C9C82,
                    ),
                  );
                  if (result != null) onSaved?.call(result);
                },
                child: const Text('打开人物编辑器'),
              )),
    ),
  ));
  await tester.tap(find.text('打开人物编辑器'));
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String key, String text) async {
  final field = find.byKey(ValueKey(key));
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await tester.pump();
}

void main() {
  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    testWidgets(
        '${platform.name} preserves avatar IME composition until commit',
        (tester) async {
      await _openEditor(tester,
          initial: const CharacterProfile(id: 'a', name: '周宁'));
      final input = find.byKey(const ValueKey('avatar-character-input'));
      await tester.ensureVisible(input);
      await tester.tap(input);
      await tester.pump();

      Future<void> compose(String text, {required bool active}) async {
        tester.testTextInput.updateEditingValue(TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
          composing:
              active ? TextRange(start: 0, end: text.length) : TextRange.empty,
        ));
        await tester.pump();
      }

      await compose('s', active: true);
      await compose('su', active: true);
      expect(tester.widget<TextFormField>(input).controller?.text, 'su');
      await compose('苏', active: false);
      expect(tester.widget<TextFormField>(input).controller?.text, '苏');
      await compose('', active: false);
      await compose('👩‍🚀周', active: true);
      expect(tester.widget<TextFormField>(input).controller?.text, '👩‍🚀周');
      await compose('👩‍🚀周', active: false);
      expect(tester.widget<TextFormField>(input).controller?.text, '👩‍🚀');
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(platform));

    testWidgets('${platform.name} saves one grapheme during avatar composition',
        (tester) async {
      CharacterProfile? saved;
      await _openEditor(tester,
          initial: const CharacterProfile(id: 'a', name: '周宁'),
          onSaved: (value) => saved = value);
      final input = find.byKey(const ValueKey('avatar-character-input'));
      await tester.ensureVisible(input);
      await tester.tap(input);
      tester.testTextInput.updateEditingValue(const TextEditingValue(
        text: 'su',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      ));
      await tester.pump();
      expect(tester.widget<TextFormField>(input).controller?.text, 'su');
      await tester.tap(find.text('保存人物'));
      await tester.pumpAndSettle();
      expect(saved?.avatarText, 's');
      expect(saved?.avatarLabel, 's');
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('avatar applies custom text and both configured colors',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: CharacterAvatar(
      character: CharacterProfile(
          id: 'a',
          name: '陈远',
          avatarText: '远',
          colorValue: 0xFF123456,
          avatarTextColorValue: 0xFFFEDCBA),
    ))));
    final text = tester.widget<Text>(find.text('远'));
    final background = tester.widget<Container>(find.descendant(
        of: find.byType(CharacterAvatar), matching: find.byType(Container)));
    expect(text.style?.color, const Color(0xFFFEDCBA));
    expect((background.decoration as BoxDecoration).color,
        const Color(0xFF123456));
  });

  testWidgets('avatar renders the first complete visible name character',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: CharacterAvatar(
      character: CharacterProfile(id: 'a', name: '👩‍🚀周'),
    ))));
    expect(find.text('👩‍🚀'), findsOneWidget);
  });

  testWidgets('custom avatar character and both colors save and reopen',
      (tester) async {
    CharacterProfile? saved;
    await _openEditor(tester,
        initial: const CharacterProfile(
          id: 'a',
          name: '周宁',
          voice: '短句',
          notes: '保留资料',
        ),
        onSaved: (value) => saved = value);
    await _enter(tester, 'avatar-character-input', '👩‍🚀');
    expect(find.text('👩‍🚀'), findsWidgets);
    await _enter(tester, 'avatar-background-color-input', '#123456');
    await _enter(tester, 'avatar-text-color-input', 'FEDCBA');
    await tester.tap(find.text('保存人物'));
    await tester.pumpAndSettle();
    expect(saved?.id, 'a');
    expect(saved?.avatarText, '👩‍🚀');
    expect(saved?.colorValue, 0xFF123456);
    expect(saved?.avatarTextColorValue, 0xFFFEDCBA);
    expect(saved?.voice, '短句');
    expect(saved?.notes, '保留资料');

    await _openEditor(tester, initial: saved);
    final avatar = tester.widget<CharacterAvatar>(find.byType(CharacterAvatar));
    expect(avatar.character.avatarLabel, '👩‍🚀');
    expect(avatar.character.colorValue, 0xFF123456);
    expect(avatar.character.avatarTextColorValue, 0xFFFEDCBA);
  });

  testWidgets('blank custom character follows the edited name immediately',
      (tester) async {
    CharacterProfile? saved;
    await _openEditor(tester,
        initial: const CharacterProfile(
          id: 'a',
          name: '周宁',
          avatarText: '苏',
        ),
        onSaved: (value) => saved = value);
    await _enter(tester, 'avatar-character-input', '');
    await _enter(tester, 'character-name-input', '陈远');
    final avatar = tester.widget<CharacterAvatar>(find.byType(CharacterAvatar));
    expect(avatar.character.avatarLabel, '陈');
    await tester.tap(find.text('保存人物'));
    await tester.pumpAndSettle();
    expect(saved?.avatarText, '');
    expect(saved?.avatarLabel, '陈');
  });

  testWidgets('avatar input accepts only one visible character',
      (tester) async {
    await _openEditor(tester);
    await _enter(tester, 'avatar-character-input', '👩‍🚀周');
    final field = tester.widget<TextFormField>(
        find.byKey(const ValueKey('avatar-character-input')));
    expect(field.controller?.text, '👩‍🚀');
  });

  testWidgets('invalid hex color keeps dialog open with a useful error',
      (tester) async {
    await _openEditor(tester,
        initial: const CharacterProfile(id: 'a', name: '周'));
    await _enter(tester, 'avatar-background-color-input', '123');
    await tester.tap(find.text('保存人物'));
    await tester.pumpAndSettle();
    expect(find.byType(CharacterEditorDialog), findsOneWidget);
    expect(find.text('请输入 6 位十六进制颜色，如 39785B'), findsOneWidget);
  });

  testWidgets('editor stays scrollable on a narrow phone in night mode',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _openEditor(tester,
        initial: const CharacterProfile(id: 'a', name: '周宁'),
        theme: ThemeData.dark());
    await _enter(tester, 'avatar-background-color-input', '223344');
    await tester
        .ensureVisible(find.byKey(const ValueKey('character-notes-input')));
    expect(tester.takeException(), isNull);
    expect(find.text('保存人物'), findsOneWidget);
  });
}
