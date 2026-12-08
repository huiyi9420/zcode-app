import ActivityKit
import Flutter
import Foundation
import UIKit

/// Flutter ↔ ActivityKit 桥: Dart 侧经 "app/live_activity" 通道
/// start/update/stop 实时活动; 灵动岛点击的 zcode:// 深链也经此回传 Dart。
class LiveActivityBridge: NSObject, FlutterPlugin {
  static var channel: FlutterMethodChannel?

  static func register(with registrar: FlutterPluginRegistrar) {
    let ch = FlutterMethodChannel(name: "app/live_activity", binaryMessenger: registrar.messenger())
    let instance = LiveActivityBridge()
    registrar.addMethodCallDelegate(instance, channel: ch)
    channel = ch
  }

  /// 灵动岛/锁屏 Live Activity 被点击 → 通知 Dart 路由到完整用量页
  static func forwardOpenURL(_ url: URL) {
    channel?.invokeMethod("openURL", arguments: ["url": url.absoluteString])
  }

  /// 现存活动查询: 进程内静态标志在重启后丢失, 而 ActivityKit 的活动是
  /// 系统持久的 — 必须用 Activity.activities 查询, 否则重启后重复 request
  /// 会堆出多个活动 (锁屏叠卡片/岛降级 minimal 的根因)。
  private func currentActivity() -> Activity<ZcodeUsageAttributes>? {
    return Activity<ZcodeUsageAttributes>.activities.first
  }

  private func state(from arguments: Any?) -> ZcodeUsageAttributes.ContentState? {
    guard let map = arguments as? [String: Any] else { return nil }
    return ZcodeUsageAttributes.ContentState(
      taskName: (map["taskName"] as? String) ?? "",
      progressText: (map["progressText"] as? String) ?? "",
      isRunning: (map["isRunning"] as? NSNumber)?.boolValue ?? false,
      deepLink: (map["deepLink"] as? String) ?? "",
      contextRatio: (map["contextRatio"] as? NSNumber)?.doubleValue ?? 0,
      contextText: (map["contextText"] as? String) ?? "",
      fiveHourPct: (map["fiveHourPct"] as? NSNumber)?.doubleValue ?? 0,
      weeklyPct: (map["weeklyPct"] as? NSNumber)?.doubleValue ?? 0
    )
  }

  /// 结束本 App 的全部实时活动 (保证单实例; 也用于 App 启动清理残留)
  private func endAllExceptNone() async {
    for a in Activity<ZcodeUsageAttributes>.activities {
      // iOS 16.1 API: end(using:) — 16.2 起更名 end(_:), 旧名仍可用
      await a.end(using: nil, dismissalPolicy: .immediate)
    }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard #available(iOS 16.1, *) else {
      result(FlutterMethodNotImplemented)
      return
    }
    switch call.method {
    case "isAvailable":
      result(ActivityAuthorizationInfo().areActivitiesEnabled)
    case "clearAll":
      // App 启动时调用: 清掉上次进程遗留的活动, 防止跨启动堆叠
      Task {
        await self.endAllExceptNone()
        result(true)
      }
    case "start":
      guard ActivityAuthorizationInfo().areActivitiesEnabled,
            let state = state(from: call.arguments)
      else {
        result(false)
        return
      }
      // 先清理残留 (只允许一条活动存在), 再复用或新建
      Task {
        await self.endAllExceptNone()
        if let existing = self.currentActivity() {
          await existing.update(using: state)
          result(true)
          return
        }
        do {
          // iOS 16.1 API (contentState 直传; 16.2 的 ActivityContent 包装式为
          // update(_:)/request(attributes:content:) — 老式 API 全版本可用)
          _ = try Activity.request(
            attributes: ZcodeUsageAttributes(),
            contentState: state
          )
          result(true)
        } catch {
          NSLog("[LiveActivity] request 失败: \(error)")
          result(false)
        }
      }
    case "update":
      guard let state = state(from: call.arguments) else {
        result(false)
        return
      }
      Task {
        await self.currentActivity()?.update(using: state)
      }
      result(true)
    case "stop":
      Task {
        await self.endAllExceptNone()
        result(true)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
