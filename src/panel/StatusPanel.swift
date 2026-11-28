import AppKit
import SwiftUI

@_silgen_name("ash_panel_snapshot") private func rustSnapshot() -> UnsafeMutableRawPointer

private enum PanelPage: String {
  case home = "AshKit"
  case wifi = "Wi-Fi"
  case bluetooth = "蓝牙"
  case power = "电池"
  case performance = "系统监控"
  case organize = "菜单栏收纳"
  case pointer = "指针样式"
  case cursorOptions = "更多指针选项"
  case settings = "AshKit 设置"
}

private final class PanelModel: NSObject, ObservableObject, NSPopoverDelegate {
  static let shared = PanelModel()
  @Published var page: PanelPage = .home
  @Published var facts: [String: String] = [:]
  @Published private(set) var switches: [Int: Bool] = [:]
  let wifi = Wireless()
  let performance = PerformanceMonitor()
  private var popup: NSPopover?
  private weak var status: NSStatusItem?
  private var menu: NSMenu?
  private var scheduled = false
  var visible: Bool { popup?.isShown == true }

  func install(_ item: NSStatusItem, menu: NSMenu) {
    self.menu = menu
    status = item
    let positionKey = "NSStatusItem Preferred Position AshKitStatus"
    let defaults = UserDefaults.standard
    // Keep the existing position on later launches. On a crowded menu bar
    // a new unpositioned status item can start inside the system overflow.
    if defaults.object(forKey: positionKey) == nil {
      let previous = defaults.object(forKey: "NSStatusItem Preferred Position Item-0") as? NSNumber
      defaults.set(previous?.doubleValue ?? 125, forKey: positionKey)
    }
    item.autosaveName = "AshKitStatus"
    performance.openDetails = { [weak self] button in
      guard let self else { return }
      if self.visible && self.page == .performance {
        self.popup?.performClose(nil)
        return
      }
      if self.visible { self.navigate(.performance) } else { self.show(.performance, at: button) }
    }
    performance.start()
    item.menu = nil
    item.button?.target = self
    item.button?.action = #selector(toggle(_:))
    item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
  }
  @objc private func toggle(_ sender: NSStatusBarButton) {
    if visible {
      popup?.performClose(nil)
      return
    }
    menu?.update()
    if NSApp.currentEvent?.type == .rightMouseUp, let menu {
      menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.minY - 2), in: sender)
      return
    }
    show(.home, at: sender)
  }
  private func show(_ target: PanelPage, at sender: NSStatusBarButton) {
    navigate(target)
    refresh()
    NSApp.activate(ignoringOtherApps: true)
    let popup: NSPopover
    if let existing = self.popup {
      popup = existing
    } else {
      popup = NSPopover()
      popup.behavior = .transient
      popup.delegate = self
      let host = NSHostingController(rootView: StatusPanel(model: self, wifi: wifi))
      host.sizingOptions = [.preferredContentSize]
      popup.contentViewController = host
      self.popup = popup
    }
    popup.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    popup.contentViewController?.view.window?.makeKey()
  }
  func refresh() {
    let object = Unmanaged<NSDictionary>.fromOpaque(rustSnapshot()).takeRetainedValue()
    let next = object as? [String: String] ?? [:]
    if next != facts { facts = next }
    var current: [Int: Bool] = [:]
    for tag in [20, 30, 54] {
      if let entry = item(tag), entry.isEnabled { current[tag] = entry.state == .on }
    }
    if current != switches { switches = current }
    wifi.refreshCurrent()
  }
  func changed() {
    guard visible, !scheduled else { return }
    scheduled = true
    DispatchQueue.main.async {
      self.scheduled = false
      if self.visible { self.refresh() }
    }
  }
  func navigate(_ target: PanelPage) {
    if page == .wifi && target != .wifi { wifi.leave() }
    page = target
    performance.display(target == .performance)
    if target == .wifi { wifi.enter() }
  }
  func back() {
    if page == .home {
      popup?.performClose(nil)
    } else if page == .wifi && wifi.editing != nil {
      wifi.editing = nil
    } else {
      navigate(page == .cursorOptions ? .pointer : .home)
    }
  }
  func popoverDidClose(_ notification: Notification) {
    wifi.leave()
    performance.display(false)
    page = .home
    // Let AppKit finish its close callback before discarding the hosting tree.
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.visible else { return }
      self.popup = nil
    }
  }
  func item(_ tag: Int, parent: Int? = nil) -> NSMenuItem? {
    if let parent { return menu?.item(withTag: parent)?.submenu?.item(withTag: tag) }
    return menu?.item(withTag: tag)
  }
  func run(_ item: NSMenuItem?, dismiss: Bool = false) {
    guard let item, item.isEnabled, let action = item.action else { return }
    if dismiss { popup?.performClose(nil) }
    NSApp.sendAction(action, to: item.target, from: item)
    if visible {
      // Commands also rebuild submenu choices, such as the checked cursor size.
      objectWillChange.send()
      refresh()
    }
  }
  func organizerItems() -> [NSMenuItem] {
    let parent = NSMenu()
    Organizer.shared.addMenu(to: parent)
    return parent.items.first?.submenu?.items ?? []
  }
}

private struct PanelButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    HoverRow(label: configuration.label, pressed: configuration.isPressed)
  }
  private struct HoverRow<L: View>: View {
    let label: L
    let pressed: Bool
    @State private var hovered = false
    var body: some View {
      label.padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, minHeight: 32)
        .background(
          RoundedRectangle(cornerRadius: 7).fill(
            Color.primary.opacity(pressed ? 0.12 : hovered ? 0.065 : 0))
        )
        .contentShape(Rectangle()).onHover { hovered = $0 }
    }
  }
}
private struct MonitoringHomeRow: View {
  @ObservedObject var monitor: PerformanceMonitor
  let open: () -> Void
  var body: some View {
    HStack(spacing: 3) {
      Button(action: open) {
        HStack(spacing: 10) {
          Image(systemName: "waveform.path.ecg").frame(width: 18).foregroundStyle(.secondary)
          Text("系统监控")
          Spacer()
          Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }
      }
      .buttonStyle(PanelButtonStyle()).disabled(!monitor.enabled)
      Toggle("启用系统监控", isOn: Binding(get: { monitor.enabled }, set: monitor.setEnabled))
        .labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityLabel("启用系统监控")
    }.padding(.leading, 6).padding(.trailing, 15)
  }
}

private struct BluetoothMark: Shape {
  func path(in rect: CGRect) -> Path {
    let x = rect.width
    let y = rect.height
    var p = Path()
    p.move(to: CGPoint(x: 0.19 * x, y: 0.27 * y))
    p.addLine(to: CGPoint(x: 0.79 * x, y: 0.71 * y))
    p.addLine(to: CGPoint(x: 0.46 * x, y: 0.95 * y))
    p.addLine(to: CGPoint(x: 0.46 * x, y: 0.05 * y))
    p.addLine(to: CGPoint(x: 0.79 * x, y: 0.29 * y))
    p.addLine(to: CGPoint(x: 0.19 * x, y: 0.73 * y))
    return p
  }
}

private struct StatusPanel: View {
  @ObservedObject var model: PanelModel
  @ObservedObject var wifi: Wireless
  @State private var details = false
  @State private var password = ""
  @State private var username = ""
  @FocusState private var focusPassword: Bool
  private var battery: String { model.facts["battery"] ?? "状态暂不可用" }
  private var batteryState: String {
    battery.components(separatedBy: " · ").dropFirst().joined(separator: " · ")
  }
  private var batteryIcon: String { model.facts["batteryIcon"] ?? "battery.75percent" }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if model.page == .home {
        home
      } else {
        HStack(spacing: 6) {
          Button {
            model.back()
          } label: {
            Image(systemName: "chevron.left").frame(width: 22, height: 24)
          }.buttonStyle(.plain).accessibilityLabel("返回")
          Text(model.page == .power && model.facts["percent"] == "" ? "电源" : model.page.rawValue)
            .font(.headline)
          Spacer()
          if model.page == .wifi && wifi.allowed {
            Button {
              wifi.scan()
            } label: {
              Image(systemName: "arrow.clockwise").frame(width: 24, height: 24)
            }.buttonStyle(.plain).accessibilityLabel("刷新附近网络").disabled(wifi.working)
          }
        }.padding(.horizontal, 11).padding(.vertical, 8)
        switch model.page {
        case .performance: PerformanceView(monitor: model.performance)
        case .wifi: wifiPage
        case .bluetooth:
          metric("连接状态", model.facts["bluetooth"] ?? "暂不可用")
          line
          command("蓝牙设置…", "gearshape", 53, external: true)
        case .power:
          if let p = model.facts["percent"], !p.isEmpty { metric("剩余电量", p) }
          metric("电源状态", batteryState.isEmpty ? battery : batteryState)
          if let estimate = model.item(71, parent: 41)?.title, estimate.hasPrefix("预计") {
            Text(estimate).font(.callout).padding(.horizontal, 15)
          }
          line
          if model.facts["percent"] != "" { switchRow("在菜单栏显示百分比", "percent", 54) }
          command(
            model.item(51, parent: 41)?.title ?? "电池设置…", "gearshape", 51, parent: 41,
            external: true)
        case .settings:
          switchRow("登录时打开", "rectangle.portrait.and.arrow.right", 30)
          command("系统菜单栏设置…", "menubar.rectangle", 52, external: true)
        case .pointer: cursorPage
        case .cursorOptions: cursorOptions
        case .organize: organizerPage
        case .home: EmptyView()
        }
      }
    }.padding(.bottom, 7).frame(width: 340).fixedSize(horizontal: false, vertical: true)
      .onExitCommand { model.back() }
      .onChange(of: model.page) { _, new in
        if new != .wifi {
          clearFields()
          details = false
        }
      }
      .onChange(of: wifi.editing) { _, key in
        clearFields()
        focusPassword = key != nil
      }
  }
  private var line: some View { Divider().padding(.horizontal, 13).padding(.vertical, 4) }
  private func clearFields() {
    password = ""
    username = ""
  }
  private func metric(_ name: String, _ val: String) -> some View {
    HStack {
      Text(name).foregroundStyle(.secondary)
      Spacer()
      Text(val).monospacedDigit().textSelection(.enabled)
    }
    .font(.callout).padding(.horizontal, 16).padding(.vertical, 3)
  }
  private func row(
    _ title: String, _ icon: String, _ value: String = "", _ arrow: String? = "chevron.right",
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 10) {
        Image(systemName: icon).frame(width: 18).foregroundStyle(.secondary)
        Text(title).lineLimit(1)
        Spacer(minLength: 4)
        if !value.isEmpty { Text(value).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        if let arrow { Image(systemName: arrow).font(.caption).foregroundStyle(.secondary) }
      }
    }.buttonStyle(PanelButtonStyle()).padding(.horizontal, 6)
  }
  private func command(
    _ name: String, _ icon: String, _ tag: Int, parent: Int? = nil, external: Bool = false
  ) -> some View {
    let item = model.item(tag, parent: parent)
    return row(name, icon, "", external ? "arrow.up.right" : nil) {
      model.run(item, dismiss: external)
    }.disabled(item?.isEnabled != true)
  }
  private func switchRow(_ name: String, _ icon: String, _ tag: Int) -> some View {
    Toggle(isOn: Binding(
      get: { model.switches[tag] ?? false },
      set: { desired in
        guard let current = model.item(tag), (current.state == .on) != desired else { return }
        model.run(current)
      }
    )) {
      HStack(spacing: 10) {
        Image(systemName: icon).frame(width: 18).foregroundStyle(.secondary)
        Text(name)
        Spacer()
      }
    }.toggleStyle(.switch).controlSize(.small).font(.body).padding(.horizontal, 15).frame(
      minHeight: 34
    )
    .accessibilityLabel(name).disabled(model.switches[tag] == nil)
  }
  private func tile(
    _ title: String, _ subtitle: String, _ icon: String, _ tint: Color, _ page: PanelPage
  ) -> some View {
    Button {
      model.navigate(page)
    } label: {
      VStack(spacing: 3) {
        SwiftUI.Group {
          if page == .bluetooth {
            BluetoothMark().stroke(
              style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
            ).frame(width: 16, height: 17)
          } else {
            Image(systemName: icon).font(.system(size: 17, weight: .medium))
          }
        }.foregroundStyle(tint)
        Text(title).font(.system(size: 13, weight: .semibold))
        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(
          .middle)
      }.padding(.horizontal, 3).frame(maxWidth: .infinity, minHeight: 61).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityLabel(title + "，" + subtitle)
  }
  private var home: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 7) {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 26, height: 26)
        Text("AshKit").font(.system(size: 15, weight: .semibold))
        Spacer()
        Button {
          model.navigate(.settings)
        } label: {
          Image(systemName: "slider.horizontal.3").frame(width: 26, height: 26)
        }
        .buttonStyle(.plain).help("AshKit 设置").accessibilityLabel("AshKit 设置")
      }.padding(.horizontal, 14).padding(.vertical, 9)
      HStack(spacing: 0) {
        tile(
          "Wi-Fi",
          (model.facts["ssid"]?.isEmpty == false ? model.facts["ssid"] : model.facts["wifi"])
            ?? "未知", "wifi", .accentColor, .wifi)
        Divider().frame(height: 29)
        tile(
          "蓝牙", model.facts["bluetooth"] == "有设备连接" ? "设备已连接" : model.facts["bluetooth"] ?? "暂不可用",
          "antenna.radiowaves.left.and.right", .accentColor, .bluetooth)
        Divider().frame(height: 29)
        tile(
          model.facts["percent"].flatMap { $0.isEmpty ? nil : $0 } ?? "电源",
          batteryState.isEmpty ? battery : batteryState, batteryIcon,
          batteryIcon.contains("bolt") ? .green : batteryIcon.contains("25") ? .orange : .primary,
          .power)
      }.padding(.vertical, 3).background(
        .quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 10)
      ).padding(.horizontal, 12).padding(.bottom, 6)
      line
      MonitoringHomeRow(monitor: model.performance) { model.navigate(.performance) }
      row(
        "菜单栏收纳", "menubar.rectangle",
        Organizer.shared.foldedCount == 0 ? "" : "\(Organizer.shared.foldedCount) 个按需展开"
      ) { model.navigate(.organize) }
      row(
        "指针样式", "cursorarrow", model.facts["style"]?.replacingOccurrences(of: "主题", with: "") ?? ""
      ) { model.navigate(.pointer) }
      switchRow("防止屏幕自动熄灭", "sun.max", 20)
      line
      HStack {
        Button("关于 AshKit") { model.run(model.item(31), dismiss: true) }
        Spacer()
        Button("退出") { model.run(model.item(32), dismiss: true) }
      }
      .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16)
      .frame(minHeight: 26)
    }
  }
  private var cursorPage: some View {
    VStack(spacing: 0) {
      ForEach([7, 1, 2, 3], id: \.self) { tag in
        let item = model.item(tag, parent: 10)
        let labels = [7: "系统默认", 1: "柔光", 2: "黑色", 3: "白色"]
        row(labels[tag]!, "cursorarrow", "", item?.state == .on ? "checkmark" : nil) {
          model.run(item)
        }
      }
      line
      row("更多指针选项…", "slider.horizontal.3") { model.navigate(.cursorOptions) }
    }
  }
  private var cursorOptions: some View {
    VStack(spacing: 0) {
      if let sizes = model.item(6, parent: 10)?.submenu?.items {
        HStack {
          Text("指针大小")
          Spacer()
          Picker(
            "指针大小",
            selection: Binding(
              get: { sizes.first(where: { $0.state == .on })?.tag ?? -1 },
              set: { v in model.run(sizes.first(where: { $0.tag == v })) })
          ) {
            ForEach(sizes, id: \.tag) { Text($0.title).tag($0.tag) }
          }.labelsHidden().fixedSize().disabled(sizes.allSatisfy { !$0.isEnabled })
        }.padding(.horizontal, 16).frame(minHeight: 34)
      }
      command("导入图片或主题…", "folder", 4, parent: 10, external: true)
      command("调整点击位置…", "scope", 5, parent: 10, external: true)
      command("重新应用", "arrow.clockwise", 8, parent: 10)
    }
  }
  private var organizerPage: some View {
    VStack(spacing: 0) {
      let items = model.organizerItems()
      ForEach(Array(items.enumerated()), id: \.offset) { _, item in
        if item.isSeparatorItem {
          line
        } else if let sub = item.submenu {
          HStack {
            Text(item.title)
            Spacer()
            Picker(
              item.title,
              selection: Binding(
                get: { sub.items.first(where: { $0.state == .on })?.tag ?? 0 },
                set: { tag in model.run(sub.item(withTag: tag)) })
            ) {
              ForEach(sub.items, id: \.tag) { Text($0.title).tag($0.tag) }
            }.labelsHidden().fixedSize()
          }.padding(.horizontal, 16).frame(minHeight: 32)
        } else if item.action == nil {
          Text(item.title).font(.caption).foregroundStyle(.secondary).padding(5)
        } else {
          row(
            item.title, item.title.contains("分组") ? "square.grid.2x2" : "menubar.rectangle", "",
            item.state == .on ? "checkmark" : nil
          ) {
            model.run(
              item,
              dismiss: item.title.contains("分组")
                || item.title.contains("面板") && !item.title.contains("使用"))
          }.disabled(!item.isEnabled)
        }
      }
    }
  }
  private var wifiPage: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !wifi.allowed {
        Text("查看附近网络").font(.headline).padding(.bottom, 3)
          .padding(.horizontal, 15)
        Text("macOS 需要定位权限才能显示 Wi-Fi 名称。").font(.callout).foregroundStyle(.secondary).padding(
          .horizontal, 15)
        row(
          wifi.authorization == .notDetermined ? "允许查看附近网络…" : "打开定位设置…", "location", "",
          "arrow.up.right"
        ) { wifi.authorize() }
      } else {
        HStack {
          Text("选择网络").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
          Spacer()
          if wifi.working {
            ProgressView().controlSize(.small)
            Text(wifi.joining == nil ? "正在扫描…" : "正在连接…").font(.caption)
          }
        }.padding(.horizontal, 15).frame(minHeight: 24)
        if wifi.networks.isEmpty && wifi.scanned && !wifi.working {
          Text("没有发现可用网络").font(.callout).padding(.horizontal, 15).padding(.vertical, 5)
        }
        if !wifi.networks.isEmpty {
          ScrollView {
            VStack(spacing: 0) {
              ForEach(wifi.networks) { n in
                let selected = wifi.current == n.id
                let subtitle =
                  selected
                  ? "已连接"
                  : wifi.joining == n.id
                    ? "正在连接…"
                    : n.id.security == .enterprise
                      ? "企业网络" : n.known ? "已知网络" : n.id.security == .open ? "开放网络" : ""
                row(
                  n.name, "wifi", subtitle,
                  selected ? "checkmark" : n.id.security == .open ? nil : "lock.fill"
                ) { wifi.select(n) }
                .disabled(wifi.working).help(n.name)
                if wifi.editing == n.id { credentialForm(n) }
              }
            }
          }.frame(
            height: min(CGFloat(wifi.networks.count * 33 + (wifi.editing == nil ? 0 : 145)), 246))
        }
        if !wifi.message.isEmpty {
          Text(wifi.message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            .padding(.horizontal, 15).padding(.vertical, 5)
        }
      }
      line
      row("连接详情", "waveform.path.ecg", "", details ? "chevron.up" : "chevron.down") {
        details.toggle()
      }
      if details {
        metric("连接速率", model.facts["rate"] ?? "—")
        metric("信号强度", model.facts["rssi"] ?? "—")
        metric("噪声", model.facts["noise"] ?? "—")
        metric("信道", model.facts["channel"] ?? "—")
      }
      line
      command("Wi-Fi 设置…", "gearshape", 50, parent: 40, external: true)
    }
  }
  private func credentialForm(_ network: NearbyNetwork) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      if network.id.security == .enterprise {
        TextField("用户名", text: $username).accessibilityLabel("网络用户名")
      }
      SecureField("网络密码", text: $password).focused($focusPassword).onSubmit { submit(network) }
      HStack {
        Spacer()
        Button("取消") { wifi.editing = nil }
        Button("连接") { submit(network) }.buttonStyle(.borderedProminent).disabled(
          password.isEmpty || (network.id.security == .enterprise && username.isEmpty))
      }
    }.textFieldStyle(.roundedBorder).padding(8).background(
      .quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8)
    ).padding(.horizontal, 14)
  }
  private func submit(_ n: NearbyNetwork) {
    guard !password.isEmpty, n.id.security != .enterprise || !username.isEmpty else { return }
    wifi.join(n, user: username, password: password)
    clearFields()
  }
}

@_cdecl("ash_panel_install") func ashPanelInstall(
  _ item: UnsafeRawPointer, _ menu: UnsafeRawPointer
) {
  PanelModel.shared.install(
    Unmanaged<NSStatusItem>.fromOpaque(item).takeUnretainedValue(),
    menu: Unmanaged<NSMenu>.fromOpaque(menu).takeUnretainedValue())
}
@_cdecl("ash_panel_changed") func ashPanelChanged() { PanelModel.shared.changed() }
