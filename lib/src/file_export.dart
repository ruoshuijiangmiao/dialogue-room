import 'package:flutter/services.dart';

abstract interface class TextFileExporter {
  Future<bool> saveText({
    required String fileName,
    required String mimeType,
    required String contents,
  });
}

class MethodChannelTextFileExporter implements TextFileExporter {
  MethodChannelTextFileExporter({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  static const channelName = 'dialogue_studio/file_export';
  static const _saveTextMethod = 'saveTextFile';

  final MethodChannel _channel;

  @override
  Future<bool> saveText({
    required String fileName,
    required String mimeType,
    required String contents,
  }) async {
    return await _channel.invokeMethod<bool>(_saveTextMethod, {
          'fileName': fileName,
          'mimeType': mimeType,
          'contents': contents,
        }) ??
        false;
  }
}
