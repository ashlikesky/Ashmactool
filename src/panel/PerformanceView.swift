import AppKit
import SwiftUI

private struct LoadTrace: View {
  let values: [Double?]
  let maximum: Double
  let color: Color
  var body: some View {
    Canvas { context, size in
      let step = size.width / 29
      var path = Path()
      var hasPoint = false
      for (i, value) in values.enumerated() {
        guard let value, maximum > 0 else {
          hasPoint = false
          continue
        }
        let p = CGPoint(
          x: size.width - CGFloat(values.count - 1 - i) * step,
          y: 2 + (size.height - 4) * (1 - min(1, max(0, value / maximum))))
        if hasPoint { path.addLine(to: p) } else { path.move(to: p) }
        hasPoint = true
      }
      context.stroke(
        path, with: .color(color),
        style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
    }.frame(width: 76, height: 22).accessibilityHidden(true)
  }
}

private struct LocalAddressRow: View {
  let address: InterfaceAddress?
  @State private var revealed = false
  @State private var copySucceeded = false
  @State private var copiedAt: Date?

  var body: some View {
    HStack(spacing: 7) {
      Text("本机 IP").foregroundStyle(.secondary)
      Spacer(minLength: 4)
      if let address {
        Text(verbatim: revealed ? address.full : address.masked)
          .monospacedDigit().multilineTextAlignment(.trailing)
          .fixedSize(horizontal: false, vertical: true)
        Button {
          revealed.toggle()
        } label: {
          Image(systemName: revealed ? "eye.slash" : "eye").frame(width: 21, height: 22)
        }
        .help(revealed ? "隐藏 IP 地址" : "显示完整 IP 地址")
        .accessibilityLabel(revealed ? "隐藏 IP 地址" : "显示完整 IP 地址")
        Button {
          copySucceeded = address.copy()
          copiedAt = Date()
        } label: {
          Image(
            systemName: copiedAt == nil
              ? "doc.on.doc" : (copySucceeded ? "checkmark" : "exclamationmark.circle")
          )
          .frame(width: 21, height: 22)
        }
        .help(copiedAt == nil ? "复制完整 IP 地址" : (copySucceeded ? "已复制" : "复制失败，请重试"))
        .accessibilityLabel("复制完整 IP 地址")
        .accessibilityValue(copiedAt == nil ? "" : (copySucceeded ? "已复制" : "复制失败"))
      } else {
        Text("—").foregroundStyle(.secondary).accessibilityLabel("暂无本机 IP 地址")
      }
    }
    .font(.callout).buttonStyle(.plain).frame(minHeight: 24)
    .task(id: copiedAt) {
      guard copiedAt != nil else { return }
      do {
        try await Task.sleep(for: .seconds(1.5))
        copiedAt = nil
      } catch {}
    }
  }
}

struct PerformanceView: View {
  @ObservedObject var monitor: PerformanceMonitor
  private func amount(_ n: UInt64?) -> String {
    n.map { String(format: "%.1f GB", Double($0) / 1_000_000_000) } ?? "—"
  }
  private func line(
    _ name: String, _ value: String, _ values: [Double?], _ maximum: Double, _ color: Color
  ) -> some View {
    HStack(spacing: 8) {
      Text(name).frame(maxWidth: .infinity, alignment: .leading)
      LoadTrace(values: values, maximum: maximum, color: color)
      Text(value).font(.system(.body, design: .rounded).weight(.medium)).monospacedDigit()
        .lineLimit(1)
        .frame(minWidth: 80, alignment: .trailing)
    }.frame(minHeight: 26).accessibilityElement(children: .combine)
  }
  private func pc(_ value: Double?) -> String {
    value == nil && monitor.history.count > 1 ? "不可用" : PerformanceFormat.percent(value)
  }
  var body: some View {
    let s = monitor.sample
    let h = monitor.history
    let rates = h.flatMap { [$0.upload, $0.download] }.compactMap { $0 }
    let peak = max(1, rates.max() ?? 1)
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text("使用率").font(.caption.weight(.semibold))
        Spacer()
        Text("每 2 秒更新").font(.caption)
      }
      .foregroundStyle(.secondary)
      line("CPU", pc(s.cpu), h.map(\.cpu), 100, .blue)
      line("GPU", pc(s.gpu), h.map(\.gpu), 100, .purple)
      line("内存", pc(s.memory), h.map(\.memory), 100, .teal)
      if s.used != nil {
        Text("已用 " + amount(s.used) + " / 共 " + amount(s.capacity)).font(.caption).foregroundStyle(
          .secondary)
      }
      Divider().padding(.vertical, 4)
      HStack {
        Text("网络速率").font(.caption.weight(.semibold))
        Spacer()
        Text(s.interface ?? "无活动接口").font(.caption)
      }.foregroundStyle(.secondary)
      line("↑ 上传", PerformanceFormat.rate(s.upload), h.map(\.upload), peak, .orange)
      line("↓ 下载", PerformanceFormat.rate(s.download), h.map(\.download), peak, .blue)
      LocalAddressRow(address: s.address)
        .id(s.address)
        .id(s.interface)
      Divider().padding(.vertical, 4)
      Text("在菜单栏显示").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
      HStack {
        ForEach(PerformanceMetric.allCases) { metric in
          Toggle(
            metric.name,
            isOn: Binding(
              get: { monitor.pins.contains(metric) }, set: { monitor.setPin(metric, $0) })
          )
          .toggleStyle(.checkbox).controlSize(.small)
          if metric != .network { Spacer(minLength: 4) }
        }
      }.padding(.vertical, 3)
    }.padding(.horizontal, 16).padding(.bottom, 5)
  }
}
