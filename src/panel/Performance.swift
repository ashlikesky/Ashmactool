import AppKit
import Darwin
import IOKit
import SystemConfiguration

enum PerformanceMetric: String, CaseIterable, Identifiable {
  case cpu, gpu, memory, network
  var id: String { rawValue }
  var name: String {
    switch self {
    case .cpu: "CPU"
    case .gpu: "GPU"
    case .memory: "内存"
    case .network: "网速"
    }
  }
}

struct PerformanceSample {
  var cpu: Double?
  var gpu: Double?
  var used: UInt64?
  var capacity: UInt64?
  var memory: Double? {
    guard let used, let capacity, capacity > 0 else { return nil }
    return Double(used) * 100 / Double(capacity)
  }
  var interface: String?
  var address: InterfaceAddress?
  var upload: Double?
  var download: Double?
}

struct InterfaceAddress: Hashable {
  let full: String
  let masked: String

  init?(_ text: String) {
    var v4 = in_addr()
    if inet_pton(AF_INET, text, &v4) == 1 {
      let prefix = text.split(separator: ".").prefix(2).joined(separator: ".")
      full = text
      masked = prefix + ".•••.•••"
      return
    }
    let host = text.components(separatedBy: "%")[0]
    var v6 = in6_addr()
    guard inet_pton(AF_INET6, host, &v6) == 1 else { return nil }
    full = text
    masked = withUnsafeBytes(of: v6) { bytes in
      String(
        format: "%x:%x:••••:…", Int(bytes[0]) * 256 + Int(bytes[1]),
        Int(bytes[2]) * 256 + Int(bytes[3]))
    }
  }

  @discardableResult
  func copy(to pasteboard: NSPasteboard = .general) -> Bool {
    pasteboard.clearContents()
    return pasteboard.setString(full, forType: .string)
  }
}

struct TrafficCounter {
  let interface: String
  let received: UInt64
  let sent: UInt64
  let time: TimeInterval

  func rate(after previous: Self?) -> (up: Double, down: Double)? {
    guard let previous, interface == previous.interface, time > previous.time,
      time - previous.time < 8, received >= previous.received, sent >= previous.sent
    else { return nil }
    let dt = time - previous.time
    return (Double(sent - previous.sent) / dt, Double(received - previous.received) / dt)
  }
}

final class PerformanceReader {
  private static let host = mach_host_self()
  private var lastCPU: (ticks: [UInt32], time: TimeInterval)?
  private var lastNetwork: TrafficCounter?
  private let store = SCDynamicStoreCreate(nil, "AshKit Metrics" as CFString, nil, nil)

  func read(_ metrics: Set<PerformanceMetric>, includeAddress: Bool = false) -> PerformanceSample {
    var result = PerformanceSample()
    let now = ProcessInfo.processInfo.systemUptime
    if metrics.contains(.cpu), let ticks = Self.cpuTicks() {
      if let previous = lastCPU, now - previous.time < 8 {
        let delta = zip(ticks, previous.ticks).map { UInt64($0 &- $1) }
        let total = delta.reduce(0, +)
        if total > 0 {
          result.cpu = 100 * Double(total - delta[Int(CPU_STATE_IDLE)]) / Double(total)
        }
      }
      lastCPU = (ticks, now)
    } else {
      lastCPU = nil
    }
    if metrics.contains(.gpu) { result.gpu = Self.gpuLoad() }
    if metrics.contains(.memory), let bytes = Self.memoryBytes() {
      result.used = bytes.used
      result.capacity = bytes.total
    }
    if metrics.contains(.network), let name = primaryInterface() {
      result.interface = name
      if includeAddress { result.address = localAddress(on: name) }
      if let c = Self.traffic(name, now) {
        if let rate = c.rate(after: lastNetwork) {
          result.upload = rate.up
          result.download = rate.down
        }
        lastNetwork = c
      } else {
        lastNetwork = nil
      }
    } else {
      lastNetwork = nil
    }
    return result
  }
  private static func cpuTicks() -> [UInt32]? {
    var info = host_cpu_load_info()
    var count = mach_msg_type_number_t(
      MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &info) { ptr in
      ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
      }
    }
    guard status == KERN_SUCCESS else { return nil }
    let (u, s, i, n) = info.cpu_ticks
    return [u, s, i, n]
  }
  private static func memoryBytes() -> (used: UInt64, total: UInt64)? {
    var vm = vm_statistics64()
    var count = mach_msg_type_number_t(
      MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &vm) { ptr in
      ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics64(host, HOST_VM_INFO64, $0, &count)
      }
    }
    guard status == KERN_SUCCESS, vm.internal_page_count >= vm.purgeable_count else { return nil }
    let pages =
      UInt64(vm.internal_page_count - vm.purgeable_count) + UInt64(vm.wire_count)
      + UInt64(vm.compressor_page_count)
    let used = pages * UInt64(vm_kernel_page_size)
    let total = ProcessInfo.processInfo.physicalMemory
    return used <= total && total > 0 ? (used, total) : nil
  }
  private static func gpuLoad() -> Double? {
    var it: io_iterator_t = 0
    guard
      IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it)
        == KERN_SUCCESS
    else { return nil }
    defer { IOObjectRelease(it) }
    var busiest: Double?
    while case let device = IOIteratorNext(it), device != 0 {
      defer { IOObjectRelease(device) }
      guard
        let stats = IORegistryEntryCreateCFProperty(
          device, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
          as? [String: Any],
        let load = (stats["Device Utilization %"] as? NSNumber)?.doubleValue,
        (0...100).contains(load)
      else { continue }
      busiest = max(busiest ?? load, load)
    }
    return busiest
  }
  private func primaryInterface() -> String? {
    guard let store else { return nil }
    for family in ["IPv4", "IPv6"] {
      if let value = SCDynamicStoreCopyValue(store, "State:/Network/Global/\(family)" as CFString)
        as? [String: Any],
        let name = value[kSCDynamicStorePropNetPrimaryInterface as String] as? String
      {
        return name
      }
    }
    return nil
  }
  private func localAddress(on interface: String) -> InterfaceAddress? {
    guard let store else { return nil }
    for family in ["IPv4", "IPv6"] {
      let key = "State:/Network/Interface/\(interface)/\(family)" as CFString
      guard let state = SCDynamicStoreCopyValue(store, key) as? [String: Any],
        let addresses = state["Addresses"] as? [String]
      else { continue }
      if let address = addresses.lazy.compactMap(InterfaceAddress.init).first { return address }
    }
    return nil
  }
  private static func traffic(_ name: String, _ now: TimeInterval) -> TrafficCounter? {
    let index = if_nametoindex(name)
    guard index != 0 else { return nil }
    var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, Int32(index)]
    var length = 0
    guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return nil }
    var data = Data(count: length)
    let ok = data.withUnsafeMutableBytes { p in sysctl(&mib, 6, p.baseAddress, &length, nil, 0) == 0
    }
    guard ok, length <= data.count else { return nil }
    return data.withUnsafeBytes { buf -> TrafficCounter? in
      var offset = 0
      while offset + 4 <= length {
        let size = Int(buf.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
        guard size >= 4, offset + size <= length else { return nil }
        if buf[offset + 3] == UInt8(RTM_IFINFO2), size >= MemoryLayout<if_msghdr2>.size {
          let m = buf.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
          if UInt32(m.ifm_index) == index {
            return TrafficCounter(
              interface: name, received: m.ifm_data.ifi_ibytes, sent: m.ifm_data.ifi_obytes,
              time: now)
          }
        }
        offset += size
      }
      return nil
    }
  }
}

enum PerformanceFormat {
  static func percent(_ n: Double?) -> String { n.map { String(format: "%.0f%%", $0) } ?? "—" }
  static func rate(_ bps: Double?) -> String {
    guard let bps, bps.isFinite, bps >= 0 else { return "—" }
    if bps < 1000 { return String(format: "%.0f B/s", bps) }
    if bps < 1_000_000 { return String(format: "%.1f KB/s", bps / 1000) }
    if bps < 1_000_000_000 { return String(format: "%.1f MB/s", bps / 1_000_000) }
    return String(format: "%.1f GB/s", bps / 1_000_000_000)
  }
}

// The printed numerals are fixed-width within each selected metric. AppKit applies
// the current menu-bar tint to the final template, including its selected state.
enum PerformanceIndicator {
  private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
  private static let condensedFont = NSFont.systemFont(
    ofSize: 10, weight: .semibold, width: .condensed)
  private static let rateFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
  private static let symbols: [PerformanceMetric: NSImage] = {
    func symbol(_ name: String, weight: NSFont.Weight = .semibold) -> NSImage? {
      NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 12, weight: weight))
    }
    return [
      PerformanceMetric.cpu: symbol("cpu", weight: .medium),
      .gpu: symbol("display"),
      .memory: symbol("square.2.layers.3d") ?? symbol("square.stack.3d.up"),
    ].compactMapValues { $0 }
  }()

  static func compactRate(_ bps: Double?) -> String {
    guard var value = bps, value.isFinite, value >= 0 else { return "—" }
    let units = ["B", "K", "M", "G", "T"]
    var index = 0
    while value >= 999.5 && index < units.count - 1 {
      value /= 1000
      index += 1
    }
    let format = index > 0 && value < 9.95 ? "%.1f" : "%.0f"
    return String(format: format, value) + units[index]
  }

  private static func attributes(_ font: NSFont, _ alpha: CGFloat = 1) -> [NSAttributedString.Key:
    Any]
  {
    [.font: font, .foregroundColor: NSColor.black.withAlphaComponent(alpha)]
  }

  private static func drawRate(_ value: String, up: Bool, x: CGFloat) {
    let y: CGFloat = up ? 16.1 : 5.6
    let sign: CGFloat = up ? 1 : -1
    let arrow = NSBezierPath()
    arrow.lineWidth = 1.15
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.move(to: NSPoint(x: x + 3, y: y - 3 * sign))
    arrow.line(to: NSPoint(x: x + 3, y: y + 3 * sign))
    arrow.move(to: NSPoint(x: x + 0.8, y: y + 0.8 * sign))
    arrow.line(to: NSPoint(x: x + 3, y: y + 3 * sign))
    arrow.line(to: NSPoint(x: x + 5.2, y: y + 0.8 * sign))
    NSColor.black.withAlphaComponent(0.85).setStroke()
    arrow.stroke()
    (value as NSString).draw(at: NSPoint(x: x + 8, y: y - 6), withAttributes: attributes(rateFont))
  }

  enum Column: Equatable {
    case usage(PerformanceMetric, String)
    case traffic(String, String)
  }
  static func columns(for pins: Set<PerformanceMetric>, sample: PerformanceSample) -> [Column] {
    PerformanceMetric.allCases.filter(pins.contains).map { metric in
      switch metric {
      case .cpu: .usage(metric, PerformanceFormat.percent(sample.cpu))
      case .gpu: .usage(metric, PerformanceFormat.percent(sample.gpu))
      case .memory: .usage(metric, PerformanceFormat.percent(sample.memory))
      case .network: .traffic(compactRate(sample.upload), compactRate(sample.download))
      }
    }
  }
  private static let usageWidth = ceil(
    max(
      ("99%" as NSString).size(withAttributes: attributes(valueFont)).width,
      ("100%" as NSString).size(withAttributes: attributes(condensedFont)).width))
  private static let normalRateWidth = ("999M" as NSString).size(
    withAttributes: attributes(rateFont)
  ).width

  static func image(for columns: [Column]) -> NSImage {
    let gap: CGFloat = 2.5
    let widths = columns.map { col -> CGFloat in
      switch col {
      case .usage: return usageWidth
      case .traffic(let up, let down):
        let attrs = attributes(rateFont)
        return 8
          + ceil(
            max(
              normalRateWidth, (up as NSString).size(withAttributes: attrs).width,
              (down as NSString).size(withAttributes: attrs).width))
      }
    }
    let width = widths.reduce(0, +) + CGFloat(max(0, columns.count - 1)) * gap
    let image = NSImage(size: NSSize(width: max(1, width), height: 22), flipped: false) { _ in
      func number(_ text: String, centerX: CGFloat) {
        let ns = text as NSString
        let attrs = attributes(text.count >= 4 ? condensedFont : valueFont)
        ns.draw(
          at: NSPoint(x: centerX - ns.size(withAttributes: attrs).width / 2, y: -1.3),
          withAttributes: attrs)
      }
      var x: CGFloat = 0
      for (column, w) in zip(columns, widths) {
        switch column {
        case .traffic(let up, let down):
          drawRate(up, up: true, x: x)
          drawRate(down, up: false, x: x)
        case .usage(let metric, let value):
          let center = x + w / 2
          if let art = symbols[metric] {
            let scale = min(16 / art.size.width, 10.5 / art.size.height)
            let size = NSSize(width: art.size.width * scale, height: art.size.height * scale)
            art.draw(
              in: NSRect(
                x: center - size.width / 2, y: 16.3 - size.height / 2,
                width: size.width, height: size.height), from: .zero, operation: .sourceOver,
              fraction: 0.95)
          }
          number(value, centerX: center)
        }
        x += w + gap
      }
      return true
    }
    image.isTemplate = true
    return image
  }

  static func description(for pins: Set<PerformanceMetric>, sample: PerformanceSample) -> String {
    PerformanceMetric.allCases.filter(pins.contains).map { metric in
      switch metric {
      case .cpu: "CPU " + PerformanceFormat.percent(sample.cpu)
      case .gpu: "GPU " + PerformanceFormat.percent(sample.gpu)
      case .memory: "内存 " + PerformanceFormat.percent(sample.memory)
      case .network:
        "上传 " + PerformanceFormat.rate(sample.upload) + "，下载 "
          + PerformanceFormat.rate(sample.download)
      }
    }.joined(separator: "，")
  }
}

final class PerformanceMonitor: NSObject, ObservableObject {
  private(set) var history: [PerformanceSample] = []
  var sample: PerformanceSample { history.last ?? PerformanceSample() }
  private var rendered: [PerformanceIndicator.Column] = []
  private var accessibilityText = ""
  @Published private(set) var enabled: Bool
  @Published private(set) var pins: Set<PerformanceMetric>
  var openDetails: ((NSStatusBarButton) -> Void)?
  private var displayed = false
  private var timer: Timer?
  private var indicator: NSStatusItem?
  private let queue = DispatchQueue(label: "ashkit.system-metrics", qos: .utility)
  private var generation = 0
  private var measuring = false
  private var reader = PerformanceReader()
  private var collecting: Set<PerformanceMetric> = []
  private static let defaultsKey = "PerformanceMenuBarMetrics"
  private static let enabledKey = "PerformanceMonitoringEnabled"
  override init() {
    enabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
    pins = Set(
      (UserDefaults.standard.stringArray(forKey: Self.defaultsKey) ?? []).compactMap(
        PerformanceMetric.init(rawValue:)))
    super.init()
  }
  func start() {
    updateCollection()
    updateIndicator()
  }
  func display(_ value: Bool) {
    displayed = value
    updateCollection()
  }
  func setEnabled(_ value: Bool) {
    guard enabled != value else { return }
    enabled = value
    UserDefaults.standard.set(value, forKey: Self.enabledKey)
    updateCollection()
    updateIndicator()
  }
  func setPin(_ metric: PerformanceMetric, _ enabled: Bool) {
    if enabled { pins.insert(metric) } else { pins.remove(metric) }
    UserDefaults.standard.set(
      PerformanceMetric.allCases.filter { pins.contains($0) }.map(\.rawValue),
      forKey: Self.defaultsKey)
    updateCollection()
    updateIndicator()
  }
  private func updateCollection() {
    let wanted: Set<PerformanceMetric> =
      enabled ? (displayed ? Set(PerformanceMetric.allCases) : pins) : []
    guard wanted != collecting else { return }
    let wasIdle = collecting.isEmpty
    collecting = wanted
    generation += 1
    measuring = false
    timer?.invalidate()
    timer = nil
    if wanted.isEmpty {
      objectWillChange.send()
      history.removeAll(keepingCapacity: false)
      return
    }
    if wasIdle { reader = PerformanceReader() }
    sampleNow()
    let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.sampleNow() }
    t.tolerance = 0.25
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }
  private func sampleNow() {
    guard !measuring, !collecting.isEmpty else { return }
    measuring = true
    let token = generation
    let reader = self.reader
    let metrics = collecting
    let includeAddress = displayed
    queue.async {
      let result = reader.read(metrics, includeAddress: includeAddress)
      DispatchQueue.main.async {
        guard self.generation == token else { return }
        self.measuring = false
        if self.displayed { self.objectWillChange.send() }
        if self.history.count == 30 { self.history.removeFirst() }
        self.history.append(result)
        self.updateIndicator()
      }
    }
  }
  @objc private func clicked(_ sender: NSStatusBarButton) { openDetails?(sender) }
  private func updateIndicator() {
    guard enabled, !pins.isEmpty else {
      if let indicator {
        NSStatusBar.system.removeStatusItem(indicator)
        self.indicator = nil
        rendered = []
        accessibilityText = ""
      }
      return
    }
    if indicator == nil {
      let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
      let defaults = UserDefaults.standard
      let position = "NSStatusItem Preferred Position AshKitPerformance"
      if defaults.object(forKey: position) == nil {
        defaults.set(
          defaults.double(forKey: "NSStatusItem Preferred Position AshKitStatus") + 65,
          forKey: position)
      }
      item.autosaveName = "AshKitPerformance"
      item.button?.target = self
      item.button?.action = #selector(clicked(_:))
      indicator = item
    }
    guard let button = indicator?.button else { return }
    let columns = PerformanceIndicator.columns(for: pins, sample: sample)
    if columns != rendered {
      button.image = PerformanceIndicator.image(for: columns)
      rendered = columns
    }
    let description = PerformanceIndicator.description(for: pins, sample: sample)
    guard description != accessibilityText else { return }
    accessibilityText = description
    button.setAccessibilityLabel("系统监控，" + description)
    button.toolTip = description
  }
}
