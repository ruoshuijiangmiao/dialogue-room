import 'package:flutter/material.dart';

import 'project_data.dart';

class ProjectManagerDialog extends StatefulWidget {
  const ProjectManagerDialog({
    super.key,
    required this.projects,
    required this.activeProjectId,
    required this.onSelect,
    required this.onCreate,
  });

  final List<ProjectData> projects;
  final String activeProjectId;
  final Future<void> Function(String projectId) onSelect;
  final Future<void> Function(String name) onCreate;

  @override
  State<ProjectManagerDialog> createState() => _ProjectManagerDialogState();
}

class _ProjectManagerDialogState extends State<ProjectManagerDialog> {
  final _name = TextEditingController();
  bool _working = false;
  String? _nameError;
  String? _operationError;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_working) return;
    setState(() {
      _working = true;
      _operationError = null;
    });
    try {
      await operation();
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _operationError = '操作未完成，请检查本机保存状态后重试。';
      });
    }
  }

  void _create() {
    if (_working) return;
    final name = _name.text.trim();
    if (name.isEmpty || name.runes.length > 80) {
      setState(() => _nameError = '请输入 1 至 80 个字的项目名称。');
      return;
    }
    _run(() => widget.onCreate(name));
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_working,
        child: AlertDialog(
          title: const Text('项目管理'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '切换前会保存当前项目；局域网连接会断开。下次启动会打开上次使用的项目。',
                    style: TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  for (final project in widget.projects)
                    ListTile(
                      key: ValueKey('project:${project.id}'),
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.folder_outlined),
                      title: Text(project.name,
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                          '${project.characters.length} 个人物 · ${project.scenes.length} 个场景'),
                      trailing: project.id == widget.activeProjectId
                          ? const Text('当前项目')
                          : const Icon(Icons.chevron_right_rounded),
                      enabled:
                          !_working && project.id != widget.activeProjectId,
                      onTap: () => _run(() => widget.onSelect(project.id)),
                    ),
                  const Divider(),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('new-project-name'),
                    controller: _name,
                    enabled: !_working,
                    maxLength: 80,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                        labelText: '项目名称', errorText: _nameError),
                    onChanged: (_) {
                      if (_nameError != null) {
                        setState(() => _nameError = null);
                      }
                    },
                    onSubmitted: (_) => _create(),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _working ? null : _create,
                    icon: const Icon(Icons.create_new_folder_outlined),
                    label: const Text('新建项目'),
                  ),
                  if (_working) ...[
                    const SizedBox(height: 16),
                    const LinearProgressIndicator(semanticsLabel: '正在保存并打开项目'),
                  ],
                  if (_operationError != null) ...[
                    const SizedBox(height: 12),
                    Text(_operationError!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: _working ? null : () => Navigator.pop(context),
                child: const Text('关闭')),
          ],
        ),
      );
}
