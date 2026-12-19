import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/features/chat/widgets/work_hint_words.dart';

void main() {
  test('style persistence falls back to light and keeps known choices', () {
    expect(parseWorkHintStyles(['invalid']), defaultWorkHintStyles);
    expect(parseWorkHintStyles(['geek', 'plain', 'invalid']), {
      WorkHintStyle.geek,
      WorkHintStyle.plain,
    });
  });

  test('mixes only selected styles inside the current phase', () {
    const styles = {WorkHintStyle.light, WorkHintStyle.geek};
    final expected = styles
        .expand((s) => wordsForWorkHintStyle(WorkHintKind.thinking, s))
        .toSet();
    final deck = WorkHintDeck(Random(42));
    final spins = List.generate(
      60,
      (_) => deck.next(WorkHintKind.thinking, styles),
    );
    expect(spins.toSet(), expected);
    expect(spins, contains('给大脑热个身'));
    expect(spins, contains('编译思路（并没有真的编译）'));
    for (var i = 1; i < spins.length; i++) {
      expect(spins[i], isNot(spins[i - 1]));
    }
  });

  test(
    'maintains 348 short phrases without duplicates across 12 categories',
    () {
      expect(workHintWords.keys.toSet(), WorkHintKind.values.toSet());
      final all = workHintWords.values.expand((words) => words).toList();
      expect(all.length, 348);
      expect(all.toSet().length, 348);
      expect(
        all.every((word) => word.isNotEmpty && word.runes.length <= 19),
        isTrue,
      );
      expect(workHintWords.values.every((words) => words.length == 29), isTrue);
    },
  );

  test(
    'each shuffled deck exhausts before repetition, independent of other categories',
    () {
      final deck = WorkHintDeck(Random(7));
      final chosen = <String>{};
      for (var i = 0; i < workHintWords[WorkHintKind.searching]!.length; i++) {
        expect(
          chosen.add(deck.next(WorkHintKind.searching, {WorkHintStyle.banter})),
          isTrue,
        );
        deck.next(WorkHintKind.thinking);
      }
      expect(chosen, workHintWords[WorkHintKind.searching]!.toSet());
      final cycling = WorkHintDeck(Random(9));
      var previous = '';
      for (var i = 0; i < 101; i++) {
        final next = cycling.next(WorkHintKind.testing, {WorkHintStyle.banter});
        expect(next, isNot(previous));
        previous = next;
      }
    },
  );

  test(
    'command prefix provides a category, never executable code or generated copy',
    () {
      expect(kindForWorkTool('Read', null), WorkHintKind.reading);
      expect(kindForWorkTool('Grep', null), WorkHintKind.searching);
      expect(kindForWorkTool('Write', null), WorkHintKind.writing);
      expect(kindForWorkTool('Edit', null), WorkHintKind.editing);
      expect(
        kindForWorkTool('Bash', 'flutter test test/file.dart'),
        WorkHintKind.testing,
      );
      expect(
        kindForWorkTool('exec_command', 'npm run build'),
        WorkHintKind.building,
      );
      expect(
        kindForWorkTool('Bash', 'git diff --stat'),
        WorkHintKind.reviewing,
      );
      expect(
        kindForWorkTool('Bash', 'echo flutter test'),
        WorkHintKind.terminal,
      );
      expect(
        kindForWorkTool('Bash', {'command': 'go test'}),
        WorkHintKind.terminal,
      );
      expect(kindForWorkTool('unknown', null), WorkHintKind.working);
    },
  );
}
