import ActivityKit
import Foundation

/// ZCode 灵动岛实时活动的共享数据模型 (双模: 空闲=用量监视, 运行=任务监视)。
/// 同时编译进 Runner (App 进程 request/update) 与 ZcodeWidgets (渲染)。
struct ZcodeUsageAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable {
    // ── 任务监视 (isRunning 时主角) ──
    /// 会话/任务标题
    var taskName: String
    /// 最新流式输出文本尾部 (多行, 实时更新)
    var progressText: String
    /// 是否有任务运行中 (false → 岛显示用量摘要)
    var isRunning: Bool
    /// 点击直达的深链 (zcode://chat?workspace=...&task=...)
    var deepLink: String

    // ── 用量 (常驻) ──
    /// 上下文占用比 0...1
    var contextRatio: Double
    /// 上下文已用 token 短文本, 如 "12.3k"
    var contextText: String
    /// GLM 5 小时窗口用量百分比 0...100
    var fiveHourPct: Double
    /// GLM 周窗口用量百分比 0...100
    var weeklyPct: Double
  }
}
