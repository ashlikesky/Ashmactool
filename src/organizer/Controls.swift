import AppKit
import ApplicationServices

struct OrganizerError: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
  var result: CFTypeRef?
  guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else {
    return nil
  }
  return result
}

private func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
  guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else {
    return nil
  }
  return (value as! AXUIElement)
}

enum Group: String, Codable, CaseIterable {
  case visible = "常显"
  case hidden = "按需展开"
  case permanent = "长期隐藏"
  func shows(expanded: Bool) -> Bool { self == .visible || (self == .hidden && expanded) }
}

struct Rule: Codable {
  let name: String
  var group: Group
  let original: Bool
  let bundleID: String?
}

struct OrganizerState: Codable {
  var rules: [Rule] = []
  var expanded = false
  var panel = false
  var hover = false
  var delay = 0
  // The desired changes are journaled before the first system switch is touched.
  var pending: [String: Bool] = [:]
  var restoring = false
  var releaseAfterApply: String?

  static var file: URL {
    let home =
      ProcessInfo.processInfo.environment["HOME"].map {
        URL(fileURLWithPath: $0, isDirectory: true)
      } ?? FileManager.default.homeDirectoryForCurrentUser
    return home.appendingPathComponent("Library/Application Support/Ashmactool/menu-bar.plist")
  }
  static func load(from url: URL = file) throws -> Self {
    do {
      let state = try PropertyListDecoder().decode(Self.self, from: Data(contentsOf: url))
      let names = state.rules.map(\.name)
      guard Set(names).count == names.count, !names.contains(""), Set(names).isDisjoint(with: ["AshKit","Ashmactool"]),
        Set(state.pending.keys).isDisjoint(with: ["AshKit","Ashmactool"]), [0, 5, 10, 15, 30].contains(state.delay)
      else {
        throw OrganizerError("分组文件包含无效的应用或收起时间。")
      }
      return state
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return Self() }
  }
  func save(to url: URL = file) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try PropertyListEncoder().encode(self).write(to: url, options: .atomic)
  }
}

struct MenuSwitch {
  let element: AXUIElement
  let name: String

  func read() throws -> Bool {
    guard let value = attribute(element, "AXValue") as? NSNumber, [0, 1].contains(value.intValue)
    else {
      throw OrganizerError("无法读取「\(name)」的系统菜单栏开关。")
    }
    return value.boolValue
  }
  func set(_ desired: Bool) throws {
    if try read() == desired { return }
    guard attribute(element, "AXEnabled") as? Bool == true else {
      throw OrganizerError("「\(name)」的系统开关当前不可用。")
    }
    let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
    // A timeout can be reported after the action reached Settings. Never press twice.
    for _ in 0..<12 {
      if try read() == desired { return }
      Thread.sleep(forTimeInterval: 0.05)
    }
    throw OrganizerError("「\(name)」菜单栏开关回读不符（AX \(result.rawValue)）。")
  }
}

/// Invoked on the organizer's serial worker. Only the app switches beneath the
/// identified Settings heading are eligible. Unknown UI layouts fail closed.
enum SystemControls {
  static let settingsURL = URL(
    string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!
  private static let sectionTitles: Set<String> = {
    let bundle = Bundle(path: "/System/Library/ExtensionKit/Extensions/ControlCenterSettings.appex")
    let key = "Allow in the Menu Bar"
    let localized = bundle?.localizedString(forKey: key, value: key, table: nil) ?? key
    return [key, localized, "允许在菜单栏显示", "允許在選單列中顯示"]
  }()

  private static func group(in node: AXUIElement, depth: Int = 0) -> AXUIElement? {
    guard depth < 12 else { return nil }
    let children = attribute(node, "AXChildren") as? [AXUIElement] ?? []
    if let heading = children.firstIndex(where: {
      attribute($0, "AXRole") as? String == "AXHeading"
        && sectionTitles.contains(attribute($0, "AXDescription") as? String ?? "")
    }) {
      for child in children.dropFirst(heading + 1) {
        switch attribute(child, "AXRole") as? String {
        case "AXGroup": return child
        case "AXStaticText": continue
        default: return nil
        }
      }
    }
    for child in children {
      let role = attribute(child, "AXRole") as? String
      if ["AXSplitGroup", "AXGroup", "AXScrollArea", "AXTabGroup"].contains(role),
        let result = group(in: child, depth: depth + 1)
      {
        return result
      }
    }
    return nil
  }

  private static func switches() throws -> [String: MenuSwitch]? {
    guard
      let app = NSRunningApplication.runningApplications(
        withBundleIdentifier: "com.apple.systempreferences"
      ).first
    else { return nil }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 1)
    for window in attribute(root, "AXWindows") as? [AXUIElement] ?? [] {
      guard let section = group(in: window),
        let rows = attribute(section, "AXChildren") as? [AXUIElement]
      else { continue }
      var result: [String: MenuSwitch] = [:]
      var ambiguous = Set<String>()
      for row in rows where attribute(row, "AXRole") as? String == "AXCheckBox" {
        guard let title = elementAttribute(row, "AXTitleUIElement"),
          let name = attribute(title, "AXValue") as? String, !name.isEmpty
        else { continue }
        if result[name] != nil { ambiguous.insert(name) }
        result[name] = MenuSwitch(element: row, name: name)
      }
      for name in ambiguous { result.removeValue(forKey: name) }
      result.removeValue(forKey: "Ashmactool")
      result.removeValue(forKey: "AshKit")
      return result
    }
    return nil
  }

  static func resolve() throws -> [String: MenuSwitch] {
    guard AXIsProcessTrusted() else {
      throw OrganizerError("请在系统设置 → 隐私与安全性 → 辅助功能中允许 AshKit，再点刷新。")
    }
    if let controls = try switches() { return controls }
    let front = NSWorkspace.shared.frontmostApplication
    guard DispatchQueue.main.sync(execute: { NSWorkspace.shared.open(settingsURL) }) else {
      throw OrganizerError("无法打开系统的菜单栏设置。")
    }
    defer {
      DispatchQueue.main.async {
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier
          == "com.apple.systempreferences"
        {
          front?.activate(options: [])
        }
      }
    }
    for _ in 0..<20 {
      Thread.sleep(forTimeInterval: 0.15)
      if let controls = try switches() { return controls }
    }
    throw OrganizerError("未找到系统设置中的「允许在菜单栏显示」列表。请确认菜单栏设置已打开，再点刷新。")
  }

  static func apply(_ changes: [String: Bool], to controls: [String: MenuSwitch]) throws {
    for name in changes.keys {
      guard let control = controls[name] else {
        throw OrganizerError("系统菜单栏列表中找不到可唯一识别的「\(name)」。")
      }
      _ = try control.read()
    }
    for (name, value) in changes.sorted(by: { $0.key < $1.key }) {
      try controls[name]!.set(value)
    }
  }
}

func runningApp(named name: String) -> NSRunningApplication? {
  let matches = NSWorkspace.shared.runningApplications.filter { app in
    guard app.bundleIdentifier != Bundle.main.bundleIdentifier else { return false }
    return app.localizedName == name
      || app.bundleURL?.deletingPathExtension().lastPathComponent == name
  }
  return matches.count == 1 ? matches[0] : nil
}

func extraItems(for rule: Rule) throws -> [AXUIElement] {
  guard AXIsProcessTrusted() else { throw OrganizerError("打开应用的菜单栏图标需要辅助功能权限。") }
  let app =
    rule.bundleID.flatMap {
      NSRunningApplication.runningApplications(withBundleIdentifier: $0).first
    }
    ?? runningApp(named: rule.name)
  guard let app else { throw OrganizerError("「\(rule.name)」未运行，或无法唯一识别该应用。") }
  let root = AXUIElementCreateApplication(app.processIdentifier)
  AXUIElementSetMessagingTimeout(root, 1)
  guard let bar = elementAttribute(root, "AXExtrasMenuBar"),
    let items = attribute(bar, "AXChildren") as? [AXUIElement], !items.isEmpty
  else {
    throw OrganizerError("「\(rule.name)」未提供可访问的菜单栏图标，可选择在菜单栏展开。")
  }
  return items
}
