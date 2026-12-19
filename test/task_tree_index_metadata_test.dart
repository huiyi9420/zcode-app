import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/data/models/workspace.dart';

void main() {
  test(
    'desktop delete markers are separate from archived and forked sessions',
    () {
      Map<String, dynamic> row(String id, {bool archived = false}) => {
        'taskId': id,
        'workspacePath': '/fixture',
        'hostId': 'fixture',
        'archived': archived,
      };
      final tasks = Task.parseTreeTasks({
        'tasks': [
          row('active'),
          row('archived', archived: true),
          {...row('branch'), 'forkedFromTaskId': 'deleted-parent'},
        ],
        'deletedTasks': [row('deleted-parent')],
      });
      expect(tasks.map((task) => task.id), ['active', 'archived', 'branch']);
      expect(tasks.where((task) => task.archived).single.id, 'archived');
    },
  );

  test('partial index upsert preserves archive, pin and routing metadata', () {
    final previous = Task(
      id: 's',
      workspaceKey: '/fixture',
      title: 'Old title',
      status: TaskStatus.idle,
      archived: true,
      pinned: true,
      hostId: 'host',
      projectId: 'project',
    );
    final indexUpdate = Task(
      id: 's',
      workspaceKey: '/fixture',
      title: 'New title',
      status: TaskStatus.complete,
    );

    final merged = indexUpdate.withTaskTreeMetadata(previous);
    expect(merged.archived, isTrue);
    expect(merged.pinned, isTrue);
    expect(merged.hostId, 'host');
    expect(merged.projectId, 'project');
    expect(merged.title, 'New title');
    expect(merged.status, TaskStatus.complete);
    expect(
      indexUpdate
          .withTaskTreeMetadata(previous.copyWith(archived: false))
          .archived,
      isFalse,
    );
  });
  test('tree only emits neutral updates for matching terminal transitions', () {
    Task row(TaskStatus status, {String? host = 'a', bool archived = false}) =>
        Task(
          id: 'id',
          workspaceKey: '/fixture',
          title: 'private',
          hostId: host,
          status: status,
          archived: archived,
        );
    final running = row(TaskStatus.running);
    for (final status in [TaskStatus.complete, TaskStatus.error]) {
      final terminal = row(status);
      expect(terminal.shouldNotifyStatusUpdateFrom(running), isTrue);
      expect(terminal.shouldNotifyStatusUpdateFrom(terminal), isFalse);
      expect(terminal.shouldNotifyStatusUpdateFrom(null), isFalse);
      expect(
        terminal.shouldNotifyStatusUpdateFrom(
          row(TaskStatus.running, host: 'b'),
        ),
        isFalse,
      );
    }
    expect(row(TaskStatus.idle).shouldNotifyStatusUpdateFrom(running), isFalse);
    expect(
      row(
        TaskStatus.complete,
        archived: true,
      ).shouldNotifyStatusUpdateFrom(running),
      isFalse,
    );
  });
}
