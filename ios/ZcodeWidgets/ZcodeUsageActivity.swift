import SwiftUI
import WidgetKit

/// ZCode 灵动岛 Live Activity — 环绕式用量环 (2026-10-07 用户定稿):
/// - 紧凑态: 左半环 (C 形, 上下文占用) + 右半环 (Ɔ 形, 套餐 5h 余量)
///   分列灵动岛两侧, 合读作一圈「环绕」岛的进度环;
/// - 长按展开/锁屏: 一整只大环 — 上半环 = 上下文, 下半环 = 套餐 (上/下环各显一信息),
///   配 token 数 / 双窗口进度条 / 任务运行中的流式输出尾部;
/// - 点击任意区域经 state.deepLink 进 App 看完整明细; 按住不放 = 系统展开态。
struct ZcodeUsageLiveActivity: Widget {
  private func ctxColor(_ ratio: Double) -> Color {
    if ratio >= 0.9 { return .red }
    if ratio >= 0.7 { return .orange }
    return Color(red: 0.4, green: 0.62, blue: 1)
  }

  private func pctColor(_ pct: Double) -> Color {
    if pct >= 90 { return .red }
    if pct >= 70 { return .orange }
    return .green
  }

  /// 整环 (展开/锁屏态): 上半环 = 上下文进度, 下半环 = 套餐 5h 进度
  private func splitRing(ctxRatio: Double, quotaPct: Double, size: CGFloat, line: CGFloat) -> some View {
    let cr = max(0.015, min(1, ctxRatio))
    let qp = max(0.0, min(1, quotaPct / 100))
    return ZStack {
      Circle()
        .trim(from: 0, to: 0.5)
        .stroke(Color.white.opacity(0.15), style: StrokeStyle(lineWidth: line, lineCap: .round))
      Circle()
        .trim(from: 0, to: 0.5 * cr)
        .stroke(ctxColor(cr), style: StrokeStyle(lineWidth: line, lineCap: .round))
      Circle()
        .trim(from: 0.5, to: 1)
        .stroke(Color.white.opacity(0.15), style: StrokeStyle(lineWidth: line, lineCap: .round))
      Circle()
        .trim(from: 0.5, to: 0.5 + 0.5 * qp)
        .stroke(pctColor(quotaPct), style: StrokeStyle(lineWidth: line, lineCap: .round))
    }
    .rotationEffect(.degrees(-90))
    .frame(width: size, height: size)
  }

  /// 完整圆环仪表 (紧凑态): 轨道 + 随水位绘制的进度弧, 完全含在可视区内
  private func ring(ratio: Double, size: CGFloat, line: CGFloat) -> some View {
    let r = max(0.015, min(1, ratio))
    return ZStack {
      Circle()
        .stroke(Color.white.opacity(0.18), lineWidth: line)
      Circle()
        .trim(from: 0, to: r)
        .stroke(
          ratio > 0.9 ? Color.red : (ratio > 0.7 ? Color.orange : Color(red: 0.4, green: 0.62, blue: 1)),
          style: StrokeStyle(lineWidth: line, lineCap: .round)
        )
        .rotationEffect(.degrees(-90))
    }
    .frame(width: size, height: size)
  }

  /// 运行指示点
  private func runningDot(size: CGFloat) -> some View {
    Circle()
      .fill(Color(red: 0.4, green: 0.62, blue: 1))
      .frame(width: size, height: size)
  }

  var body: some WidgetConfiguration {
    ActivityConfiguration(for: ZcodeUsageAttributes.self) { context in
      // ── 锁屏 / 桌面横幅态 ──
      // 任务实况为主: 任务名 + 最新流式输出尾部 (实时刷新);
      // 余量只留 5h% 一处 (火焰), 上下文以小字随行 — 不再堆环/双条/周窗口
      let s = context.state
      VStack(alignment: .leading, spacing: 7) {
        HStack(spacing: 8) {
          if s.isRunning { runningDot(size: 9) }
          Text(s.taskName.isEmpty ? "ZCode" : s.taskName)
            .font(.system(size: 17, weight: .bold, design: .rounded))
            .foregroundColor(.white)
            .lineLimit(1)
          Spacer()
          Label(
            String(format: "%.0f%%", s.fiveHourPct),
            systemImage: "flame.fill"
          )
          .font(.system(size: 14, weight: .semibold, design: .rounded))
          .foregroundColor(pctColor(s.fiveHourPct))
        }
        if !s.progressText.isEmpty {
          Text(s.progressText)
            .font(.system(size: 13, design: .monospaced))
            .foregroundColor(.white.opacity(0.85))
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if !s.contextText.isEmpty && s.contextText != "--" {
          Text("上下文 \(s.contextText)")
            .font(.system(size: 11))
            .foregroundColor(.white.opacity(0.55))
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .widgetURL(URL(string: s.deepLink.isEmpty ? "zcode://usage" : s.deepLink))
    } dynamicIsland: { context in
      let s = context.state
      return DynamicIsland {
        DynamicIslandExpandedRegion(.center) {
          HStack(spacing: 6) {
            if s.isRunning { runningDot(size: 8) }
            Text(s.taskName.isEmpty ? "ZCode" : s.taskName)
              .font(.system(size: 15, weight: .bold, design: .rounded))
              .foregroundColor(.white)
              .lineLimit(1)
          }
        }
        DynamicIslandExpandedRegion(.trailing) {
          Label(
            String(format: "%.0f%%", s.fiveHourPct),
            systemImage: "flame.fill"
          )
          .font(.system(size: 13, weight: .semibold, design: .rounded))
          .foregroundColor(pctColor(s.fiveHourPct))
        }
        DynamicIslandExpandedRegion(.bottom) {
          VStack(alignment: .leading, spacing: 5) {
            if !s.progressText.isEmpty {
              Text(s.progressText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.85))
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("上下文 \(s.contextText) · 周 \(String(format: "%.0f%%", s.weeklyPct))")
              .font(.system(size: 9))
              .foregroundColor(.white.opacity(0.55))
          }
        }
      } compactLeading: {
        // 上下文: 完整小圆环。⚠️ 不要用 offset 往岛侧硬推 — 紧凑区宽度
        // 固定, 推出边界会被系统裁切 (真机 1.0.13 照片: 环只剩一小段弧)。
        // 系统紧凑区自带的对齐边距是刻意的, 移除 padding 即可。
        ring(ratio: context.state.contextRatio, size: 20, line: 3)
      } compactTrailing: {
        // 套餐 5h 余量: 同上, 完整环居中
        ring(ratio: context.state.fiveHourPct / 100, size: 20, line: 3)
      } minimal: {
        // 多活动并存时的极小态: 运行中蓝点 / 空闲灰点
        (context.state.isRunning
          ? AnyView(runningDot(size: 12))
          : AnyView(
            Circle()
              .fill(Color.white.opacity(0.3))
              .frame(width: 12, height: 12)
          ))
      }
      .widgetURL(
        URL(
          string: context.state.deepLink.isEmpty
            ? "zcode://usage" : context.state.deepLink
        )
      )
    }
  }

  private func bar(label: String, pct: Double) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label)
        .font(.system(size: 9))
        .foregroundColor(.white.opacity(0.55))
      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule().fill(Color.white.opacity(0.15))
          Capsule()
            .fill(pctColor(pct))
            .frame(width: max(3, geo.size.width * min(1, pct / 100)))
        }
      }
      .frame(height: 4)
    }
  }
}
