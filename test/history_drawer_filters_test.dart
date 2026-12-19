import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/data/models/workspace.dart';
import 'package:zcode_app/features/chat/widgets/history_drawer.dart';
import 'package:zcode_app/providers/app_providers.dart';

void main() {
  testWidgets(
    'iOS drawer filters loaded tasks without mixing archive or workspace routes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      Task task(
        String title,
        String workspace,
        int hour, {
        bool archived = false,
        bool running = false,
        bool onlyCreated = false,
      }) {
        final time = DateTime(2026, 12, 1, hour);
        return Task(
          id: title,
          workspaceKey: workspace,
          title: title,
          archived: archived,
          status: running ? TaskStatus.running : TaskStatus.idle,
          updatedAt: onlyCreated ? null : time,
          createdAt: time,
        );
      }

      final events = <(String, String)>[];
      var closing = 0;
      Future<void> settle() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            allTasksProvider.overrideWith(
              (_) => [
                task('本项目较早', '/work/a/', 7),
                task('跨项目最近', '/work/b', 11),
                task('跨项目旧任务在跑', '/work/b', 8, running: true),
                task('有创建时间', '/work/c', 10, onlyCreated: true),
                task('跨项目已归档', '/work/b', 12, archived: true),
                task('本项目已归档', '/work/a', 12, archived: true),
                task('没有路径不显示', '', 13),
              ],
            ),
          ],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.iOS),
            home: Scaffold(
              body: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 315,
                  child: HistoryDrawer(
                    workspacePath: '/work/a',
                    currentTaskId: null,
                    onSelected: (id) => events.add((id, 'project')),
                    onSelectedInWorkspace: (id, ws) => events.add((id, ws)),
                    onNewChat: () {},
                    onSwitchWorkspace: (_) {},
                    onOpenSearch: () {},
                    onClose: () => closing++,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await settle();
      Future<void> filter(String label) async {
        await tester.tap(find.byKey(const ValueKey('history-filter')));
        await settle();
        await tester.tap(find.byKey(ValueKey('history-filter-$label')));
        await settle();
      }

      expect(find.text('本项目较早'), findsOneWidget);
      expect(find.text('跨项目最近'), findsNothing);
      expect(find.text('本项目已归档'), findsNothing);

      await tester.longPress(find.text('本项目较早'));
      await settle();
      expect(find.text('删除会话'), findsNothing);
      expect(find.widgetWithText(ListTile, '归档'), findsOneWidget);
      Navigator.of(tester.element(find.widgetWithText(ListTile, '归档'))).pop();
      await settle();

      await filter('recent');
      expect(find.text('没有路径不显示'), findsNothing);
      expect(find.text('跨项目已归档'), findsNothing);
      expect(
        tester.getTopLeft(find.text('跨项目最近')).dy,
        lessThan(tester.getTopLeft(find.text('有创建时间')).dy),
      );
      expect(
        tester.getTopLeft(find.text('有创建时间')).dy,
        lessThan(tester.getTopLeft(find.text('跨项目旧任务在跑')).dy),
      );
      await tester.tap(find.text('跨项目最近'));
      expect(events.single, ('跨项目最近', '/work/b'));
      expect(closing, 1);

      await filter('running');
      expect(find.text('跨项目旧任务在跑'), findsOneWidget);
      expect(find.text('本项目较早'), findsNothing);
      expect(find.text('跨项目最近'), findsNothing);

      await filter('recent');
      await tester.tap(find.text('归档'));
      await settle();
      expect(find.text('本项目已归档'), findsOneWidget);
      expect(find.text('跨项目已归档'), findsOneWidget);
      expect(find.text('跨项目最近'), findsNothing);
      await filter('project');
      expect(find.text('本项目已归档'), findsOneWidget);
      expect(find.text('跨项目已归档'), findsNothing);
      await tester.longPress(find.text('本项目已归档'));
      await settle();
      expect(find.text('删除会话'), findsNothing);
      final unarchive = find.widgetWithText(ListTile, '取消归档');
      expect(unarchive, findsOneWidget);
      Navigator.of(tester.element(unarchive)).pop();
      await settle();
      await tester.tap(find.text('已归档'));
      await settle();
      await tester.tap(find.text('本项目较早'));
      expect(events.last, ('本项目较早', 'project'));
    },
  );
}
