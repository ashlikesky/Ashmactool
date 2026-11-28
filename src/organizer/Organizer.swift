import AppKit
import Carbon

private let dragType = NSPasteboard.PasteboardType("com.ashlikesky.ashmactool.menu-rule")
private let hotID = EventHotKeyID(signature: 0x4153_4842, id: 1)
private let work = DispatchQueue(
  label: "com.ashlikesky.ashmactool.menu-controls", qos: .userInitiated)

private func pressedHotKey(
  _ next: EventHandlerCallRef?, _ event: EventRef?, _ context: UnsafeMutableRawPointer?
) -> OSStatus {
  var id = EventHotKeyID()
  guard let event,
    GetEventParameter(
      event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
      nil, MemoryLayout.size(ofValue: id), nil, &id) == noErr,
    id.signature == hotID.signature, id.id == hotID.id
  else { return OSStatus(eventNotHandledErr) }
  DispatchQueue.main.async { Organizer.shared.invoke() }
  return noErr
}

final class Organizer: NSObject, NSTableViewDataSource, NSTableViewDelegate {
  static let shared = Organizer()
  private var state = OrganizerState()
  private var fileError: String?
  private weak var status: NSStatusItem?
  private var arrow: NSStatusItem?
  private var hotKey: EventHotKeyRef?
  private var eventHandler: EventHandlerRef?
  private var keyError: OSStatus = noErr
  private var timer: Timer?
  private var collapseGeneration = 0
  private var busy = false { didSet { ashPanelChanged() } }
  private var catalog: [String: Bool] = [:]
  private var names: [String] = []
  private var window: NSPanel?
  private lazy var table = NSTableView()
  private lazy var message = NSTextField(wrappingLabelWithString: "")
  private lazy var popover = NSPopover()
  private var hidden: [Rule] { state.rules.filter { $0.group == .hidden } }

  var foldedCount: Int { hidden.count }

  override init() {
    super.init()
    do { state = try OrganizerState.load() } catch {
      fileError = "无法读取菜单栏分组：\(error.localizedDescription)"
    }
  }

  func attach(_ item: NSStatusItem) {
    status = item
    if #available(macOS 27, *) {
      updateArrow()
      scheduleCollapse()
    }
  }

  private func updateArrow() {
    let needed = !hidden.isEmpty || !state.pending.isEmpty
    if needed && arrow == nil {
      let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
      item.autosaveName = "AshOrganizerToggle"
      item.isVisible = true
      if let button = item.button {
        button.target = self
        button.action = #selector(invoke)
        button.addTrackingArea(
          NSTrackingArea(
            rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
            owner: self, userInfo: nil))
      }
      arrow = item
      var spec = EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      keyError = InstallEventHandler(
        GetApplicationEventTarget(), pressedHotKey, 1, &spec, nil, &eventHandler)
      if keyError == noErr {
        keyError = RegisterEventHotKey(
          UInt32(kVK_ANSI_B), UInt32(optionKey | cmdKey), hotID,
          GetApplicationEventTarget(), 0, &hotKey)
      }
    } else if !needed, let item = arrow {
      popover.close()
      NSStatusBar.system.removeStatusItem(item)
      arrow = nil
      if let key = hotKey {
        UnregisterEventHotKey(key)
        hotKey = nil
      }
      if let handler = eventHandler {
        RemoveEventHandler(handler)
        eventHandler = nil
      }
      keyError = noErr
    }
    let label = state.panel ? "打开收纳面板" : (state.expanded ? "收起菜单栏图标" : "展开菜单栏图标")
    arrow?.button?.image = NSImage(
      systemSymbolName: state.expanded && !state.panel ? "chevron.right" : "chevron.left",
      accessibilityDescription: label)
    arrow?.button?.setAccessibilityLabel(label)
    arrow?.button?.toolTip = keyError == noErr ? label + "（⌥⌘B）" : label
  }

  @objc func mouseEntered(_ event: NSEvent) {
    guard state.hover, !busy, !popover.isShown, state.panel || !state.expanded else { return }
    invoke()
  }
  @objc func mouseExited(_ event: NSEvent) {}
  private func item(_ menu: NSMenu, _ title: String, _ action: Selector?, _ checked: Bool = false)
    -> NSMenuItem
  {
    let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
    i.target = self
    i.state = checked ? .on : .off
    i.isEnabled = action != nil && !busy
    menu.addItem(i)
    return i
  }
  func addMenu(to parent: NSMenu) {
    let m = NSMenu(title: "菜单栏整理")
    m.autoenablesItems = false
    let root = NSMenuItem(title: m.title, action: nil, keyEquivalent: "")
    root.submenu = m
    parent.addItem(root)
    guard #available(macOS 27, *) else {
      _ = item(m, "应用分组需要 macOS 27", nil)
      return
    }
    _ = item(m, "管理应用分组…", #selector(manage))
    if !state.pending.isEmpty { _ = item(m, "继续上次未完成的更改", #selector(retry)) }
    if !state.rules.isEmpty { _ = item(m, "清理失效分组…", #selector(forgetMissing)) }
    guard !hidden.isEmpty else { return }
    let title = state.expanded ? "在菜单栏收起" : "在菜单栏展开"
    _ = item(m, title, #selector(toggleInline))
    _ = item(m, "打开收纳面板", #selector(showPanel))
    m.addItem(.separator())
    _ = item(m, "箭头使用收纳面板", #selector(changeMode), state.panel)
    _ = item(m, "悬停时展开", #selector(changeHover), state.hover)
    let time = NSMenu(title: "展开后自动收起")
    time.autoenablesItems = false
    let owner = NSMenuItem(title: time.title, action: nil, keyEquivalent: "")
    owner.submenu = time
    m.addItem(owner)
    for sec in [0, 5, 10, 15, 30] {
      item(time, sec == 0 ? "关闭" : "\(sec) 秒", #selector(changeDelay(_:)), state.delay == sec).tag =
        sec
    }
    _ = item(m, keyError == noErr ? "快捷键  ⌥⌘B" : "⌥⌘B 不可用（\(keyError)）", nil)
  }

  private func note(_ s: String, alert: Bool = false) {
    message.stringValue = s
    if alert, window?.isVisible != true {
      let a = NSAlert()
      a.messageText = "菜单栏整理"
      a.informativeText = s
      a.runModal()
    }
  }
  @discardableResult private func save(_ next: OrganizerState) -> Bool {
    if let error = fileError {
      note(error, alert: true)
      return false
    }
    do {
      try next.save()
      state = next
      updateArrow()
      return true
    } catch {
      note("无法保存菜单栏分组：\(error.localizedDescription)", alert: true)
      return false
    }
  }
  @objc private func changeMode() {
    guard ready() else { return }
    var next = state
    next.panel.toggle()
    if next.panel && next.expanded {
      next.expanded = false
      change(next, values: Dictionary(uniqueKeysWithValues: hidden.map { ($0.name, false) }))
    } else {
      _ = save(next)
    }
  }
  @objc private func changeHover() {
    var next = state
    next.hover.toggle()
    _ = save(next)
  }
  @objc private func changeDelay(_ sender: NSMenuItem) {
    var next = state
    next.delay = sender.tag
    if save(next) { scheduleCollapse() }
  }
  private func scheduleCollapse() {
    timer?.invalidate()
    timer = nil
    collapseGeneration += 1
    let generation = collapseGeneration
    guard state.expanded, state.delay > 0, !hidden.isEmpty else { return }
    timer = Timer.scheduledTimer(withTimeInterval: Double(state.delay), repeats: false) {
      [weak self] _ in
      guard let self, self.state.expanded else { return }
      let point = NSEvent.mouseLocation
      // Leave the menu available during interaction, including menus owned by other apps.
      let atBar = NSScreen.screens.contains { s in
        s.frame.contains(point) && point.y >= s.frame.maxY - max(30, NSStatusBar.system.thickness)
      }
      if atBar || self.busy || self.popover.isShown || NSApp.currentEvent?.type == .leftMouseDragged
      {
        self.scheduleCollapse()
        return
      }
      let rules = self.hidden
      work.async {
        let menuOpen = rules.contains { rule in
          guard let items = try? extraItems(for: rule) else { return false }
          return items.contains { item in
            (attribute(item, "AXSelected") as? Bool == true)
              || ((attribute(item, "AXChildren") as? [AXUIElement]) ?? []).contains {
                attribute($0, "AXRole") as? String == "AXMenu"
              }
          }
        }
        DispatchQueue.main.async {
          guard self.collapseGeneration == generation, self.state.expanded, self.state.delay > 0,
            !self.busy
          else { return }
          if menuOpen { self.scheduleCollapse() } else { self.setExpanded(false) }
        }
      }
    }
  }

  // Journal the requested end state. On partial failure, retry reads every switch
  // first, skips completed changes and never toggles a switch blindly.
  private func change(_ next: OrganizerState, values: [String: Bool]) {
    guard !busy else { return }
    var next = next
    next.pending = values
    guard save(next) else { return }
    perform()
  }
  @objc private func retry() { perform() }
  private func perform() {
    guard !busy, fileError == nil else { return }
    busy = true
    table.isEnabled = false
    let updates = state.pending
    note(updates.isEmpty ? "正在读取系统菜单栏开关…" : "正在应用分组…")
    work.async {
      let result = Result { () -> [String: Bool] in
        let controls = try SystemControls.resolve()
        try SystemControls.apply(updates, to: controls)
        return try controls.mapValues { try $0.read() }
      }
      DispatchQueue.main.async {
        self.busy = false
        self.table.isEnabled = true
        switch result {
        case .success(let values):
          self.catalog = values
          var next = self.state
          next.pending = [:]
          if let name = next.releaseAfterApply {
            next.rules.removeAll { $0.name == name }
            next.releaseAfterApply = nil
          }
          if next.restoring {
            next.rules = []
            next.restoring = false
            next.expanded = false
          }
          if !updates.isEmpty && !self.save(next) { return }
          self.rebuildRows()
          self.note(self.keyError == noErr ? "" : "快捷键 ⌥⌘B 已被占用，可点击箭头操作。")
          self.scheduleCollapse()
        case .failure(let e):
          self.note(e.localizedDescription, alert: self.window?.isVisible != true)
        }
      }
    }
  }
  private func ready() -> Bool {
    guard !busy else { return false }
    if !state.pending.isEmpty {
      perform()
      return false
    }
    return true
  }
  private func setExpanded(_ expanded: Bool) {
    guard ready() else { return }
    var next = state
    next.expanded = expanded
    change(next, values: Dictionary(uniqueKeysWithValues: hidden.map { ($0.name, expanded) }))
  }
  @objc private func toggleInline() { setExpanded(!state.expanded) }
  @objc func invoke() {
    guard ready() else { return }
    arrow?.isVisible = true
    if state.panel { showPanel() } else { toggleInline() }
  }

  @objc private func manage() {
    if window == nil { makeWindow() }
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    if let error = fileError {
      note(error)
      return
    }
    if !AXIsProcessTrusted() {
      _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
    perform()
  }
  private func makeWindow() {
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 460, height: 440),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    panel.title = "菜单栏整理"
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.minSize = NSSize(width: 400, height: 300)
    panel.center()
    let col = NSTableColumn(identifier: .init("name"))
    col.title = "应用"
    col.width = 205
    let mode = NSTableColumn(identifier: .init("group"))
    mode.title = "分组"
    mode.width = 155
    table.addTableColumn(col)
    table.addTableColumn(mode)
    table.delegate = self
    table.dataSource = self
    table.rowHeight = 28
    table.registerForDraggedTypes([dragType])
    table.setDraggingSourceOperationMask(.move, forLocal: true)
    table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.documentView = table
    scroll.borderType = .bezelBorder
    let refresh = NSButton(title: "刷新", target: self, action: #selector(retry))
    let reset = NSButton(title: "恢复接管前的设置", target: self, action: #selector(restore))
    let buttons = NSStackView(views: [refresh, reset])
    buttons.spacing = 10
    let stack = NSStackView(views: [scroll, message, buttons])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    message.textColor = .secondaryLabelColor
    let content = panel.contentView!
    stack.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
      stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
      stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
      scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
      message.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])
    window = panel
  }
  private func rebuildRows() {
    names =
      state.rules.map(\.name)
      + catalog.keys.filter { name in !state.rules.contains { $0.name == name } }
      .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    table.reloadData()
  }
  func numberOfRows(in tableView: NSTableView) -> Int { names.count }
  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    let name = names[row]
    if column?.identifier.rawValue == "name" { return NSTextField(labelWithString: name) }
    let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    popup.addItems(withTitles: ["跟随系统"] + Group.allCases.map(\.rawValue))
    if let rule = state.rules.first(where: { $0.name == name }) {
      popup.selectItem(withTitle: rule.group.rawValue)
    }
    popup.target = self
    popup.action = #selector(assign(_:))
    popup.tag = row
    popup.setAccessibilityLabel("\(name)的分组")
    return popup
  }
  @objc private func assign(_ sender: NSPopUpButton) {
    guard ready(), names.indices.contains(sender.tag) else {
      rebuildRows()
      return
    }
    let name = names[sender.tag]
    let group = Group(rawValue: sender.titleOfSelectedItem ?? "")
    if let rule = state.rules.first(where: { $0.name == name }) {
      assign(name, to: group, original: rule.original)
      return
    }
    guard let group else { return }
    // The user may have changed the system switch since the window opened.
    busy = true
    table.isEnabled = false
    work.async {
      let original = Result { () -> Bool in
        guard let control = try SystemControls.resolve()[name] else {
          throw OrganizerError("系统中找不到「\(name)」的菜单栏开关。")
        }
        return try control.read()
      }
      DispatchQueue.main.async {
        self.busy = false
        self.table.isEnabled = true
        switch original {
        case .success(let value): self.assign(name, to: group, original: value)
        case .failure(let error):
          self.rebuildRows()
          self.note(error.localizedDescription)
        }
      }
    }
  }
  private func assign(_ name: String, to group: Group?, original: Bool) {
    var next = state
    if let group {
      if let i = next.rules.firstIndex(where: { $0.name == name }) {
        next.rules[i].group = group
      } else {
        next.rules.append(
          Rule(
            name: name, group: group, original: original,
            bundleID: runningApp(named: name)?.bundleIdentifier))
      }
    } else {
      next.releaseAfterApply = name
    }
    change(next, values: [name: group?.shows(expanded: next.expanded) ?? original])
  }
  @objc private func restore() {
    guard !busy, !state.rules.isEmpty else { return }
    var next = state
    next.restoring = true
    next.releaseAfterApply = nil
    change(
      next, values: Dictionary(uniqueKeysWithValues: state.rules.map { ($0.name, $0.original) }))
  }
  @objc private func forgetMissing() {
    guard !busy else { return }
    busy = true
    work.async {
      let available = Result { try Set(SystemControls.resolve().keys) }
      DispatchQueue.main.async {
        self.busy = false
        do {
          let names = try available.get()
          let missing = Set(self.state.rules.map(\.name)).subtracting(names)
          let dialog = NSAlert()
          if missing.isEmpty {
            dialog.messageText = "所有分组应用都在系统列表中"
            dialog.runModal()
            return
          }
          dialog.messageText = "移除系统列表中找不到的分组？"
          dialog.informativeText =
            missing.sorted().joined(separator: "、") + "。如应用已更名，请在系统设置中核对它的显示开关。"
          dialog.addButton(withTitle: "移除分组")
          dialog.addButton(withTitle: "取消")
          guard dialog.runModal() == .alertFirstButtonReturn else { return }
          var next = self.state
          next.rules.removeAll { missing.contains($0.name) }
          next.pending = next.pending.filter { !missing.contains($0.key) }
          if let name = next.releaseAfterApply, missing.contains(name) {
            next.releaseAfterApply = nil
          }
          if next.pending.isEmpty { next.restoring = false }
          if self.save(next) { self.perform() }
        } catch { self.note(error.localizedDescription, alert: true) }
      }
    }
  }
  func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting?
  {
    guard row < state.rules.count else { return nil }
    let item = NSPasteboardItem()
    item.setString(names[row], forType: dragType)
    return item
  }
  func tableView(
    _ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
    proposedDropOperation operation: NSTableView.DropOperation
  ) -> NSDragOperation {
    guard info.draggingSource as? NSTableView === table, !busy, row >= 0, row <= state.rules.count
    else { return [] }
    table.setDropRow(row, dropOperation: .above)
    return .move
  }
  func tableView(
    _ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
    dropOperation: NSTableView.DropOperation
  ) -> Bool {
    guard ready(), let name = info.draggingPasteboard.string(forType: dragType),
      let old = state.rules.firstIndex(where: { $0.name == name }),
      (0...state.rules.count).contains(row)
    else { return false }
    var next = state
    let r = next.rules.remove(at: old)
    next.rules.insert(r, at: row > old ? row - 1 : row)
    guard save(next) else { return false }
    rebuildRows()
    return true
  }

  @objc private func showPanel() {
    guard ready(), let button = arrow?.button ?? status?.button else { return }
    if popover.isShown {
      popover.close()
      return
    }
    let rules = hidden
    let vc = NSViewController()
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = rules.count > 8
    let width: CGFloat = 232
    let rowHeight: CGFloat = 34
    let list = NSStackView()
    list.orientation = .vertical
    list.alignment = .leading
    list.spacing = 2
    list.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
    for rule in rules {
      let b = NSButton(title: rule.name, target: self, action: #selector(openItem(_:)))
      b.identifier = .init(rule.name)
      b.alignment = .left
      b.bezelStyle = .accessoryBarAction
      let app =
        rule.bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        ?? runningApp(named: rule.name)?.bundleURL
      if let app {
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        icon.size = NSSize(width: 18, height: 18)
        b.image = icon
        b.imagePosition = .imageLeading
      }
      b.widthAnchor.constraint(equalToConstant: width - 28).isActive = true
      b.heightAnchor.constraint(equalToConstant: rowHeight - 2).isActive = true
      list.addArrangedSubview(b)
    }
    list.frame = NSRect(x: 0, y: 0, width: width, height: CGFloat(rules.count) * rowHeight + 12)
    scroll.documentView = list
    vc.view = scroll
    vc.preferredContentSize = NSSize(
      width: width, height: min(list.frame.height, 8 * rowHeight + 12))
    popover.contentViewController = vc
    popover.contentSize = vc.preferredContentSize
    popover.behavior = .transient
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
  }
  @objc private func openItem(_ sender: NSButton) {
    guard let rule = hidden.first(where: { $0.name == sender.identifier?.rawValue }) else { return }
    popover.close()
    work.async {
      do {
        let items = try extraItems(for: rule)
        if items.count == 1 {
          try self.press(items[0], name: rule.name)
          return
        }
        DispatchQueue.main.async {
          guard let button = self.arrow?.button else { return }
          let menu = NSMenu()
          for (i, entry) in items.enumerated() {
            let label = attribute(entry, "AXDescription") as? String
            let item = self.item(
              menu, label.flatMap { $0.isEmpty ? nil : $0 } ?? "\(rule.name) · 图标 \(i+1)",
              #selector(self.pressChosen(_:)))
            item.representedObject = entry
          }
          menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY - 2), in: button)
        }
      } catch { DispatchQueue.main.async { self.note(error.localizedDescription, alert: true) } }
    }
  }
  @objc private func pressChosen(_ sender: NSMenuItem) {
    guard let object = sender.representedObject,
      CFGetTypeID(object as CFTypeRef) == AXUIElementGetTypeID()
    else { return }
    let element = object as! AXUIElement
    let title = sender.title
    work.async {
      do { try self.press(element, name: title) } catch {
        DispatchQueue.main.async { self.note(error.localizedDescription, alert: true) }
      }
    }
  }
  private func press(_ element: AXUIElement, name: String) throws {
    let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
    guard result == .success else {
      throw OrganizerError("「\(name)」未确认打开菜单（AX \(result.rawValue)）。可从整理菜单选择「在菜单栏展开」。")
    }
  }
}

@_cdecl("ash_organizer_attach") public func organizerAttach(_ pointer: UnsafeRawPointer) {
  Organizer.shared.attach(Unmanaged<NSStatusItem>.fromOpaque(pointer).takeUnretainedValue())
}
@_cdecl("ash_organizer_menu") public func organizerMenu(_ pointer: UnsafeRawPointer) {
  Organizer.shared.addMenu(to: Unmanaged<NSMenu>.fromOpaque(pointer).takeUnretainedValue())
}
