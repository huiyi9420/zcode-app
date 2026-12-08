// 灵动岛几何解析单测 — 覆盖 18 Pro 小岛 / 旧机型大岛 / 无岛设备 / 未知机型兜底。
// 数据源: safearea.info（iOS 27.0 实测）: 岛高 36.67、岛底距安全区 11.33；
// 18 Pro 系岛宽 94.67，14Pro~17 全系 125.33。
import 'package:flutter_test/flutter_test.dart';

import 'package:zcode_app/core/services/island_metrics.dart';

void main() {
  // 安全区上沿: 17 Pro / 17 Pro Max / 18 Pro / 18 Pro Max 均为 62pt
  const padTop62 = 62.0;

  test('iPhone 18 Pro Max (19,3) → 小岛 94.67pt, 岛顶由安全区反推', () {
    final m = IslandMetrics.resolve(machine: 'iPhone19,3', padTop: padTop62)!;
    expect(m.width, IslandMetrics.smallIslandWidth); // 94.67
    expect(m.height, 36.67);
    // 岛底 = 62 - 11.33 = 50.67, 岛顶 = 50.67 - 36.67 = 14
    expect(m.top, closeTo(14.0, 0.01));
  });

  test('iPhone 18 Pro (19,2) 与 Duo (19,4) 同为小岛', () {
    for (final machine in ['iPhone19,2', 'iPhone19,4', 'iPhone19,7']) {
      final m = IslandMetrics.resolve(machine: machine, padTop: padTop62);
      expect(m?.width, IslandMetrics.smallIslandWidth, reason: machine);
    }
  });

  test('iPhone 17 Pro Max (18,2) 仍是大岛 125.33 — 与 18 Pro Max 同屏幕同安全区',
      () {
    final m = IslandMetrics.resolve(machine: 'iPhone18,2', padTop: padTop62)!;
    expect(m.width, IslandMetrics.wideIslandWidth);
    expect(m.top, closeTo(14.0, 0.01));
  });

  test('14 Pro 起各代都是大岛', () {
    for (final machine in [
      'iPhone14,2', // 14 Pro
      'iPhone15,2', // 15 Pro
      'iPhone16,1', // 15 Pro 另一标识
      'iPhone17,1', // 16 Pro
      'iPhone18,3', // 17
    ]) {
      final m = IslandMetrics.resolve(machine: machine, padTop: padTop62);
      expect(m?.width, IslandMetrics.wideIslandWidth, reason: machine);
    }
  });

  test('刘海屏 iPhone (如 14,1) 无灵动岛 → null', () {
    expect(
      IslandMetrics.resolve(machine: 'iPhone14,1', padTop: 47),
      isNull,
    );
  });

  test('iPad (安全区上沿 24) 无灵动岛 → null', () {
    expect(IslandMetrics.resolve(machine: 'iPad14,5', padTop: 24), isNull);
  });

  test('无安全区上沿 → null (横屏/无状态栏)', () {
    expect(IslandMetrics.resolve(machine: 'iPhone19,3', padTop: 0), isNull);
  });

  test('service: 机型未知但安全区像带岛机型 → 标准岛兜底 (不整块消失)', () {
    IslandMetricsService.debugSetMachine(null);
    // 安全区 62 → 视为带岛机型, 兜底大岛
    final m = IslandMetricsService.resolve(62);
    expect(m, isNotNull);
    expect(m!.width, IslandMetrics.wideIslandWidth);

    // 安全区 24 (iPad) → 不兜底
    expect(IslandMetricsService.resolve(24), isNull);
  });

  test('service: 已知机型走精确宽度 (18 Pro Max 小岛)', () {
    IslandMetricsService.debugSetMachine('iPhone19,3');
    final m = IslandMetricsService.resolve(62)!;
    expect(m.width, IslandMetrics.smallIslandWidth);
  });
}
