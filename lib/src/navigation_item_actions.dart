import 'package:flutter/material.dart';

enum NavigationItemAction { edit, delete }

class NavigationItemActions extends StatelessWidget {
  const NavigationItemActions({
    super.key,
    required this.onSelected,
    required this.child,
  });

  final ValueChanged<NavigationItemAction> onSelected;
  final Widget child;

  Future<void> _showMenu(BuildContext context, Offset globalPosition) async {
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
    final position = overlay.globalToLocal(globalPosition);
    final action = await showMenu<NavigationItemAction>(
      context: context,
      semanticLabel: '条目操作',
      position: RelativeRect.fromSize(
          Rect.fromLTWH(position.dx, position.dy, 0, 0), overlay.size),
      items: const [
        PopupMenuItem(
          value: NavigationItemAction.edit,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.edit_outlined),
            title: Text('编辑'),
          ),
        ),
        PopupMenuItem(
          value: NavigationItemAction.delete,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.delete_outline_rounded),
            title: Text('删除'),
          ),
        ),
      ],
    );
    if (action != null && context.mounted) onSelected(action);
  }

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapUp: (details) => _showMenu(context, details.globalPosition),
      onLongPressStart:
          platform == TargetPlatform.android || platform == TargetPlatform.iOS
              ? (details) => _showMenu(context, details.globalPosition)
              : null,
      child: child,
    );
  }
}
