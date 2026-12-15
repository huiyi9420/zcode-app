import 'package:flutter/cupertino.dart' show CupertinoPageRoute, CupertinoIcons;
import 'package:flutter/material.dart';

typedef ChatToolDestination = ({
  IconData icon,
  String title,
  WidgetBuilder page,
});

/// One modal workspace for chat tools. The nested navigator owns Back; the
/// presenting navigator owns Close so even a deep page exits in one action.
class ChatToolPanel extends InheritedWidget {
  const ChatToolPanel._({required this.close, required super.child});
  final VoidCallback close;

  static ChatToolPanel? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatToolPanel>();

  static Widget? closeButton(BuildContext context) {
    final panel = of(context);
    return panel == null
        ? null
        : IconButton(
            icon: const Icon(CupertinoIcons.xmark, size: 18),
            tooltip: '关闭工具面板',
            onPressed: panel.close,
          );
  }

  static Widget? backButton(BuildContext context) =>
      of(context) == null || !Navigator.canPop(context)
      ? null
      : IconButton(
          icon: const Icon(CupertinoIcons.chevron_back, size: 20),
          tooltip: '返回上一级',
          onPressed: () => Navigator.of(context).maybePop(),
        );

  static Future<T?> push<T>(BuildContext context, WidgetBuilder builder) =>
      Navigator.of(context).push<T>(CupertinoPageRoute<T>(builder: builder));

  static Future<void> show(
    BuildContext context, {
    required List<ChatToolDestination> destinations,
    VoidCallback? onNewChat,
    WidgetBuilder? rootPage,
  }) {
    final navigator = GlobalKey<NavigatorState>();
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      constraints: const BoxConstraints(maxWidth: 640),
      clipBehavior: Clip.antiAlias,
      builder: (sheetContext) {
        void close() {
          if (sheetContext.mounted &&
              ModalRoute.of(sheetContext)?.isCurrent == true) {
            Navigator.of(sheetContext).pop();
          }
        }

        return FractionallySizedBox(
          heightFactor: .88,
          child: ChatToolPanel._(
            close: close,
            child: NavigatorPopHandler<void>(
              onPopWithResult: (_) => navigator.currentState?.maybePop(),
              child: Navigator(
                key: navigator,
                onGenerateRoute: (_) => CupertinoPageRoute<void>(
                  builder: (menuContext) =>
                      rootPage?.call(menuContext) ??
                      Scaffold(
                        appBar: AppBar(
                          automaticallyImplyLeading: false,
                          centerTitle: true,
                          title: const Text('更多'),
                          actions: [ChatToolPanel.closeButton(menuContext)!],
                        ),
                        body: SafeArea(
                          top: false,
                          child: ListView(
                            padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
                            children: [
                              for (final item in destinations)
                                ListTile(
                                  leading: Icon(item.icon),
                                  title: Text(item.title),
                                  trailing: const Icon(
                                    CupertinoIcons.chevron_forward,
                                    size: 16,
                                  ),
                                  onTap: () =>
                                      push<void>(menuContext, item.page),
                                ),
                              if (onNewChat != null) const Divider(height: 24),
                              if (onNewChat != null)
                                ListTile(
                                  leading: const Icon(Icons.add_rounded),
                                  title: const Text('新对话'),
                                  onTap: () {
                                    close();
                                    onNewChat();
                                  },
                                ),
                            ],
                          ),
                        ),
                      ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  bool updateShouldNotify(ChatToolPanel oldWidget) => close != oldWidget.close;
}

class ChatToolPage extends StatelessWidget {
  const ChatToolPage({super.key, required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      centerTitle: true,
      title: Text(title),
      leading: ChatToolPanel.backButton(context),
      actions: [
        if (ChatToolPanel.closeButton(context) case final Widget close) close,
      ],
    ),
    body: child,
  );
}
