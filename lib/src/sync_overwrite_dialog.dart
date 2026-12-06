import 'package:flutter/material.dart';

import 'project_data.dart';
import 'sync_settings.dart';

Future<bool> confirmProjectOverwrite(
  BuildContext context, {
  required ProjectData local,
  required ProjectData remote,
  required SyncDirection direction,
}) async {
  final fromPc = direction == SyncDirection.pcToAndroid;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('确认覆盖项目'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(fromPc ? 'PC 覆盖安卓' : '安卓覆盖 PC',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  Text(_describeProject('安卓本机', local)),
                  const SizedBox(height: 8),
                  Text(_describeProject('PC 主机', remote)),
                  const SizedBox(height: 16),
                  Text(fromPc ? '安卓当前项目（含离线草稿）将被电脑项目替换。' : '电脑当前项目将被安卓项目替换。'),
                  const SizedBox(height: 8),
                  const Text(
                      '覆盖前会保存历史记录，可在被覆盖设备的设置中恢复。项目库会保留其他项目；收到同一项目时更新该项目。'),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('确认覆盖')),
          ],
        ),
      ) ??
      false;
}

String _describeProject(String device, ProjectData project) {
  final lines =
      project.scenes.fold<int>(0, (sum, scene) => sum + scene.lines.length);
  return '$device：${project.name}\n'
      '${project.characters.length} 个人物 · ${project.scenes.length} 个场景 · $lines 句对白';
}
