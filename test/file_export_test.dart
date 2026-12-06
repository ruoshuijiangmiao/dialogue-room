import 'package:dialogue_studio/src/file_export.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(MethodChannelTextFileExporter.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('sends the file details and reports a successful save', () async {
    MethodCall? receivedCall;
    messenger.setMockMethodCallHandler(channel, (call) async {
      receivedCall = call;
      return true;
    });

    final saved = await MethodChannelTextFileExporter().saveText(
      fileName: 'dialogue.txt',
      mimeType: 'text/plain',
      contents: '你好',
    );

    expect(saved, isTrue);
    expect(receivedCall?.method, 'saveTextFile');
    expect(receivedCall?.arguments, {
      'fileName': 'dialogue.txt',
      'mimeType': 'text/plain',
      'contents': '你好',
    });
  });

  test('reports cancellation as false', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => false);

    final saved = await MethodChannelTextFileExporter().saveText(
      fileName: 'dialogue.txt',
      mimeType: 'text/plain',
      contents: 'dialogue',
    );

    expect(saved, isFalse);
  });
}
