import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/workflow_runs.dart';
import 'package:zcode_app/features/chat/widgets/workflow_directory.dart';
import 'package:zcode_app/providers/chat_provider.dart';

import 'workflow_parity_test.dart' as fixture;

void main() {
  for (final scale in [1.0, 1.5]) {
    testWidgets('narrow iPhone, readable workflow at text scale $scale', (
      t,
    ) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final fake = fixture.FixtureChat();
      const run = WorkflowRun({
        'runId': 'layout',
        'status': 'running',
        'label': '示例：七个阶段的工作流',
        'currentPhase': '按计划实现并跑回归检查',
        'phaseNames': [
          '确认起点并记录现有检查的基线',
          '把规格落成实施计划，并请独立评审员检查',
          '按计划实现并跑回归检查',
          '运行所有门禁，不通过就修复',
          '换人复审改动，逐条独立复核',
          '修复复审确认的问题',
          '归档阶段',
        ],
        'actors': [
          {
            'siteId': 'design',
            'ordinal': 1,
            'name': '设计师',
            'status': 'idle',
            'sessionId': 'design-fixture',
          },
          {
            'siteId': 'review',
            'ordinal': 1,
            'name': '独立评审员',
            'status': 'idle',
            'sessionId': 'review-fixture',
          },
          {
            'siteId': 'dev',
            'ordinal': 1,
            'name': '当前负责实现的工程师',
            'status': 'running',
            'sessionId': 'dev-fixture',
          },
        ],
      });
      await t.pumpWidget(
        ProviderScope(
          overrides: [chatProvider(fixture.chat).overrideWith((_) => fake)],
          child: MaterialApp(
            theme: ThemeData.dark(),
            builder: (_, child) => MediaQuery(
              data: MediaQueryData(
                size: const Size(390, 844),
                textScaler: TextScaler.linear(scale),
              ),
              child: child!,
            ),
            home: const WorkflowRunDetail(chat: fixture.chat, initial: run),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('第 3 / 7 阶段'), findsOneWidget);
      expect(find.text('当前负责实现的工程师').hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
