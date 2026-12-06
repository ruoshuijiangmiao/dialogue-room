import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'project_data.dart';

class StoryTargetField extends StatelessWidget {
  const StoryTargetField(
      {super.key,
      required this.project,
      required this.label,
      required this.value,
      required this.onChanged});

  final ProjectData project;
  final String label;
  final StoryTarget? value;
  final ValueChanged<StoryTarget?> onChanged;

  @override
  Widget build(BuildContext context) {
    final targets = <StoryTarget?>[
      null,
      for (final scene in project.scenes) ...[
        StoryTarget(sceneId: scene.id),
        for (final line in scene.lines)
          if (line.chapterTitle.trim().isNotEmpty)
            StoryTarget(sceneId: scene.id, lineId: line.id),
      ],
    ];
    if (value != null && !targets.contains(value)) targets.add(value);
    final selected = targets.indexOf(value);
    return DropdownButtonFormField<int>(
      key: ValueKey('$label:$selected'),
      initialValue: selected < 0 ? 0 : selected,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (var i = 0; i < targets.length; i++)
          DropdownMenuItem(
              value: i,
              child: Text(
                  targets[i] == null ? '不设置' : _targetLabel(targets[i]!),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis)),
      ],
      onChanged: (index) {
        if (index != null) onChanged(targets[index]);
      },
    );
  }

  String _targetLabel(StoryTarget target) {
    final label = project.storyTargetLabel(target);
    if (target.lineId == null) return label;
    final scene =
        project.scenes.where((scene) => scene.id == target.sceneId).firstOrNull;
    final line =
        scene?.lines.where((line) => line.id == target.lineId).firstOrNull;
    if (scene == null || line == null) return label;
    if (scene.lines
            .where((item) => item.chapterTitle == line.chapterTitle)
            .length <
        2) {
      return label;
    }
    return '$label（第 ${scene.lines.indexOf(line) + 1} 条）';
  }
}

class StoryDialogueList extends StatefulWidget {
  const StoryDialogueList(
      {super.key,
      required this.project,
      required this.scene,
      required this.previewMode,
      required this.onReorder,
      required this.itemBuilder,
      required this.onNavigate,
      this.targetLineId,
      this.jumpSerial = 0});

  final ProjectData project;
  final SceneData scene;
  final bool previewMode;
  final void Function(int, int) onReorder;
  final Widget Function(BuildContext, int) itemBuilder;
  final ValueChanged<StoryTarget> onNavigate;
  final String? targetLineId;
  final int jumpSerial;

  @override
  State<StoryDialogueList> createState() => _StoryDialogueListState();
}

class _StoryDialogueListState extends State<StoryDialogueList> {
  final _scroll = ScrollController();
  final _anchors = <String, GlobalKey>{};
  int _scrollGeneration = 0;

  @override
  void initState() {
    super.initState();
    _scheduleJump();
  }

  @override
  void didUpdateWidget(covariant StoryDialogueList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.scene.id != oldWidget.scene.id ||
        widget.jumpSerial != oldWidget.jumpSerial) {
      _scheduleJump();
    }
    _anchors.removeWhere(
        (id, _) => !widget.scene.lines.any((line) => line.id == id));
  }

  void _scheduleJump() {
    final generation = ++_scrollGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) => _jump(generation));
  }

  Future<void> _jump(int generation) async {
    if (!mounted || generation != _scrollGeneration || !_scroll.hasClients) {
      return;
    }
    final id = widget.targetLineId;
    if (id == null) {
      _scroll.jumpTo(0);
      return;
    }
    final targetIndex = widget.scene.lines.indexWhere((line) => line.id == id);
    if (targetIndex < 0) {
      _scroll.jumpTo(0);
      return;
    }
    // Lazy rows have no BuildContext until they enter the viewport. Walk by a
    // viewport when needed, then align the real rendered chapter precisely.
    for (var attempt = 0; attempt <= widget.scene.lines.length + 1; attempt++) {
      if (!mounted || generation != _scrollGeneration || !_scroll.hasClients) {
        return;
      }
      final anchor = _anchors[id]?.currentContext;
      if (anchor != null && anchor.mounted) {
        await Scrollable.ensureVisible(anchor,
            alignment: 0, duration: const Duration(milliseconds: 160));
        return;
      }
      final visibleIndexes = <int>[
        for (var i = 0; i < widget.scene.lines.length; i++)
          if (_anchors[widget.scene.lines[i].id]?.currentContext != null) i,
      ];
      final backwards =
          visibleIndexes.isNotEmpty && targetIndex < visibleIndexes.first;
      final position = _scroll.position;
      final next = (_scroll.offset +
              (backwards ? -1 : 1) *
                  math.max(position.viewportDimension * .85, 100))
          .clamp(0.0, position.maxScrollExtent);
      if (next == _scroll.offset) return;
      _scroll.jumpTo(next);
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  @override
  void dispose() {
    ++_scrollGeneration;
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ReorderableListView.builder(
        scrollController: _scroll,
        buildDefaultDragHandles: false,
        padding: const EdgeInsets.fromLTRB(20, 25, 20, 28),
        itemCount: widget.scene.lines.length,
        onReorderItem: widget.previewMode ? (_, __) {} : widget.onReorder,
        itemBuilder: (context, index) {
          final line = widget.scene.lines[index];
          return Container(
            key: ValueKey(line.id),
            child: Column(
                key: _anchors.putIfAbsent(line.id, GlobalKey.new),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (line.chapterTitle.trim().isNotEmpty)
                    Semantics(
                        header: true,
                        child: Padding(
                          key: ValueKey('chapter:${line.id}'),
                          padding: const EdgeInsets.fromLTRB(8, 18, 8, 8),
                          child: Text(line.chapterTitle,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(
                                      color:
                                          Theme.of(context).colorScheme.primary,
                                      fontWeight: FontWeight.w700)),
                        )),
                  widget.itemBuilder(context, index),
                  if (line.previousTarget != null || line.nextTarget != null)
                    Wrap(spacing: 12, children: [
                      if (line.previousTarget != null)
                        _link(context, line, line.previousTarget!, true),
                      if (line.nextTarget != null)
                        _link(context, line, line.nextTarget!, false),
                    ]),
                ]),
          );
        },
      );

  Widget _link(BuildContext context, DialogueLine line, StoryTarget target,
      bool previous) {
    final label =
        '${previous ? '上一情节' : '下一情节'}：${widget.project.storyTargetLabel(target)}';
    return ConstrainedBox(
      constraints: BoxConstraints(
          maxWidth: math.max(100, MediaQuery.sizeOf(context).width - 60)),
      child: TextButton.icon(
        key: ValueKey('${previous ? 'previous' : 'next'}:${line.id}'),
        onPressed: widget.project.hasStoryTarget(target)
            ? () => widget.onNavigate(target)
            : null,
        icon: Icon(
            previous ? Icons.arrow_back_rounded : Icons.arrow_forward_rounded,
            size: 16),
        label: Text(label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(decoration: TextDecoration.underline)),
      ),
    );
  }
}
