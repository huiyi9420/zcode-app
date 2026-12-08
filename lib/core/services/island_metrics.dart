import 'package:device_info_plus/device_info_plus.dart';

import '../logging/app_logger.dart';

/// 灵动岛几何 (pt) — 按机型推导，数据源 safearea.info（iOS 27.0 实测）。
///
/// 两条稳定规律（跨代成立，比记死整屏尺寸可靠）：
/// 1. **岛高恒为 36.67pt**；**岛底边距安全区上沿恒为 11.33pt**
///    → 岛顶 = padding.top - 11.33 - 36.67（无需查表，安全区自己就够）。
/// 2. 岛宽分两档：iPhone 18 Pro 系「更小的灵动岛」= 94.67pt；
///    14 Pro ~ 17 全系 = 125.33pt（= Apple 公布 250pt 紧凑宽 - 两倍
///    62.33pt 槽位 = 125.34pt 相机区）。
///
/// 为什么不能只用安全区：iPhone 17 Pro Max 与 18 Pro Max 同为 440pt 宽、
/// 同安全区，岛宽却差 30pt — 屏幕尺寸区分不了，只能用机型标识。
class IslandMetrics {
  const IslandMetrics({
    required this.width,
    required this.height,
    required this.top,
  });

  /// 岛宽 (pt)
  final double width;

  /// 岛高 (pt) — 实测恒 36.67
  final double height;

  /// 岛顶距屏幕顶 (pt) — 由安全区反推，倾向 11~14 之间
  final double top;

  /// 岛高（实测常量）
  static const double islandHeight = 36.67;

  /// 岛底边距安全区上沿（实测常量）
  static const double gapBelowIsland = 11.33;

  /// iPhone 14 Pro ~ 17 全系的岛宽（相机区宽度）
  static const double wideIslandWidth = 125.33;

  /// iPhone 18 Pro / Pro Max / Duo 的「小岛」宽度
  static const double smallIslandWidth = 94.67;

  /// 由机型标识 + 安全区上沿推导；无灵动岛设备（刘海屏/iPad）返回 null。
  static IslandMetrics? resolve({required String? machine, required double padTop}) {
    // 无安全区上沿 = 无岛 (刘海屏也有上沿, 故另加机型白名单兜底)
    if (padTop <= 0) return null;
    final width = widthFor(machine);
    if (width == null) return null;
    final bottom = padTop - gapBelowIsland;
    final top = bottom - islandHeight;
    if (top < 0) return null;
    return IslandMetrics(width: width, height: islandHeight, top: top);
  }

  /// 机型标识 → 岛宽。null = 该机型无灵动岛 (或未知且安全区不像带岛机型)。
  static double? widthFor(String? machine) {
    if (machine == null || machine.isEmpty) {
      // 未知机型: 调用方用安全区门槛判定 (>=55pt 视为带岛机型, 取大岛宽)
      return null;
    }
    // iPhone 18 Pro (19,2) / 18 Pro Max (19,3 / 19,7) / Duo (19,4): 小岛
    if (machine.startsWith('iPhone19,')) return smallIslandWidth;
    // iPhone 14 Pro 起 (14,2 / 14,3) 至 18 系 (18,1~18,5): 标准岛
    if (machine.startsWith('iPhone14,') ||
        machine.startsWith('iPhone15,') ||
        machine.startsWith('iPhone16,') ||
        machine.startsWith('iPhone17,') ||
        machine.startsWith('iPhone18,')) {
      return wideIslandWidth;
    }
    return null;
  }
}

/// 灵动岛机型缓存 — main() 启动时取一次机型标识，头部同步读取。
///
/// 不用 FutureProvider: ChatFloatingHeader 的 preferredSize 是同步的，
/// 而机型在一次运行内不变，静态缓存是合适通道。
class IslandMetricsService {
  IslandMetricsService._();

  static String? _machine;
  static bool _loaded = false;

  /// 当前机型标识 (如 "iPhone19,3"); 未初始化/非 iOS 时为 null
  static String? get machine => _machine;
  static bool get loaded => _loaded;

  /// main() 启动时调用一次 (失败静默 — 头部会回退到安全区启发式)。
  static Future<void> init() async {
    try {
      final info = await DeviceInfoPlugin().iosInfo;
      _machine = info.utsname.machine;
      _loaded = true;
      appLog.i('[Island] 机型=${_machine}');
    } catch (e) {
      // 非 iOS 或插件不可用: 保持 null, 由安全区启发式兜底
      _loaded = true;
      appLog.w('[Island] 机型获取失败: $e');
    }
  }

  /// 测试注入用 (不改动生产路径)
  static void debugSetMachine(String? machine) {
    _machine = machine;
    _loaded = true;
  }

  /// 由安全区上沿解析灵动岛几何; 无岛返回 null。
  ///
  /// 机型未知但安全区 >= 55pt 时按「标准岛」处理 — 这是 14 Pro 以来所有
  /// 带岛机型的安全区下限, 宁可多画一圈也不要在真机上完全不显示。
  static IslandMetrics? resolve(double padTop) {
    final known = IslandMetrics.resolve(machine: _machine, padTop: padTop);
    if (known != null) return known;
    if (_machine != null || padTop < 55) return known;
    // 机型未知 (如设备信息插件失败) + 安全区像带岛机型 → 标准岛
    return IslandMetrics.resolve(
      machine: '',
      padTop: padTop,
    ) ??
        _fallbackWide(padTop);
  }

  static IslandMetrics? _fallbackWide(double padTop) {
    final bottom = padTop - IslandMetrics.gapBelowIsland;
    final top = bottom - IslandMetrics.islandHeight;
    if (top < 0) return null;
    return IslandMetrics(
      width: IslandMetrics.wideIslandWidth,
      height: IslandMetrics.islandHeight,
      top: top,
    );
  }
}
