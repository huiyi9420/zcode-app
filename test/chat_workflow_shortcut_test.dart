import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/workflow_runs.dart';
import 'package:zcode_app/features/chat/screens/chat_screen.dart';
import 'package:zcode_app/features/chat/widgets/composer_status.dart';
import 'package:zcode_app/providers/chat_provider.dart';

const path = '/workflow-fixture';
const chat = ChatRef(
  taskId: 'fixture',
  workspacePath: path,
  workspaceIdentity: path,
);

class _Relay extends Fake implements RelayClient {
  @override
  Stream<bool> get onRpcReadyChange => const Stream.empty();
}

class _Chat extends ChatNotifier {
  _Chat()
    : super(
        _Relay(),
        const ChatRef(workspacePath: path, workspaceIdentity: path),
        preferredModelReader: () => null,
        preferredModelSetter: (_) {},
        mergeDiscovered: (_) {},
      );

  void changeWorkflow(String status) {
    state = state.copyWith(
      workflowRuns: WorkflowRuns(
        runs: {
          'fixture-run': WorkflowRun({
            'runId': 'fixture-run',
            'status': status,
            'label': '测试工作流',
          }),
        },
      ),
    );
  }

  @override
  Future<Map<String, dynamic>> fetchWorkflowJournal({
    String? runId,
    int? afterSequence,
  }) async => const {'runs': []};
}

void main() {
  testWidgets(
    'bottom workflow shortcut appears only during a run; history stays in More',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final notifier = _Chat();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [chatProvider(chat).overrideWith((_) => notifier)],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.iOS),
            home: const ChatScreen(workspaceKey: path, taskId: 'fixture'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bar = find.byType(ComposerStatusBar);
      final workflow = find.descendant(
        of: bar,
        matching: find.byTooltip('查看工作流与历史'),
      );
      expect(workflow, findsNothing);
      expect(tester.getSize(bar).height, 0);

      notifier.changeWorkflow('pending');
      await tester.pumpAndSettle();
      expect(workflow, findsNothing);

      notifier.changeWorkflow('running');
      await tester.pumpAndSettle();
      expect(workflow, findsOneWidget);
      expect(find.text('工作流 1'), findsOneWidget);

      notifier.changeWorkflow('completed');
      await tester.pumpAndSettle();
      expect(workflow, findsNothing);
      expect(tester.getSize(bar).height, 0);

      await tester.tap(find.byTooltip('更多').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('工作流与历史'));
      await tester.pumpAndSettle();
      expect(find.text('当前会话的工作流'), findsOneWidget);
      expect(find.text('测试工作流'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
