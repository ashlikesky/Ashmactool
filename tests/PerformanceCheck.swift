import AppKit

@main struct PerformanceCheck {
  static func main() {
    let baseline = TrafficCounter(interface: "en0", received: 500, sent: 300, time: 10)
    let second = TrafficCounter(interface: "en0", received: 1500, sent: 600, time: 12)
    precondition(
      second.rate(after: baseline)?.down == 500 && second.rate(after: baseline)?.up == 150)
    for invalid in [
      TrafficCounter(interface: "en1", received: 1500, sent: 600, time: 12),
      TrafficCounter(interface: "en0", received: 1, sent: 600, time: 12),
      TrafficCounter(interface: "en0", received: 1500, sent: 600, time: 100),
    ] {
      precondition(invalid.rate(after: baseline) == nil)
    }
    precondition(PerformanceFormat.rate(nil) == "—" && PerformanceFormat.rate(0) == "0 B/s")
    precondition(PerformanceFormat.rate(1_500_000) == "1.5 MB/s")
    precondition(PerformanceIndicator.compactRate(nil) == "—")
    precondition(PerformanceIndicator.compactRate(0) == "0B")
    precondition(PerformanceIndicator.compactRate(9_500) == "9.5K")
    precondition(PerformanceIndicator.compactRate(25_100) == "25K")
    precondition(PerformanceIndicator.compactRate(999_999) == "1.0M")
    let ipv4 = InterfaceAddress("192.0.2.17")!
    precondition(ipv4.masked == "192.0.•••.•••")
    for literal in ["2001:db8::17", "::1", "fe80::1%en0", "::ffff:192.0.2.17"] {
      let address = InterfaceAddress(literal)!
      precondition(
        address.full == literal && address.masked.contains("••••")
          && !address.masked.contains(literal))
    }
    precondition(InterfaceAddress("not-an-address") == nil)
    let pasteboard = NSPasteboard.withUniqueName()
    precondition(ipv4.copy(to: pasteboard))
    precondition(pasteboard.string(forType: .string) == "192.0.2.17")
    pasteboard.releaseGlobally()
    let reader = PerformanceReader()
    let all = Set(PerformanceMetric.allCases)
    let first = reader.read(all)
    precondition(first.cpu == nil && first.upload == nil && first.download == nil)
    Thread.sleep(forTimeInterval: 2)
    precondition(first.address == nil)
    let s = reader.read(all, includeAddress: true)
    precondition((0...100).contains(s.cpu ?? -1) && (0...100).contains(s.memory ?? -1))
    if CommandLine.arguments.contains("--this-mac") {
      precondition(
        (0...100).contains(s.gpu ?? -1) && s.upload != nil && s.download != nil
          && s.interface != nil && s.address != nil)
    }
    print(
      "CPU", PerformanceFormat.percent(s.cpu), "GPU", PerformanceFormat.percent(s.gpu),
      "RAM", PerformanceFormat.percent(s.memory), "interface", s.interface ?? "—",
      "up", PerformanceFormat.rate(s.upload), "down", PerformanceFormat.rate(s.download))
  }
}
