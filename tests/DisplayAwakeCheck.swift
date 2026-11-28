import AppKit
import ApplicationServices

// Run with the installed AshKit's home panel open and Accessibility permission.
// swift tests/DisplayAwakeCheck.swift
enum CheckError: Error { case appMissing, controlMissing, pressFailed, pmsetFailed, mismatch }

func attribute(_ element: AXUIElement, _ key: String) -> AnyObject? {
  var value: CFTypeRef?
  guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
  return value
}

func awakeSwitch(in element: AXUIElement) -> AXUIElement? {
  let role = attribute(element, "AXRole") as? String
  if role == "AXCheckBox" || role == "AXSwitch" {
    let labels = ["AXTitle", "AXDescription"].compactMap { attribute(element, $0) as? String }
    if labels.contains("防止屏幕自动熄灭") { return element }
  }
  for child in attribute(element, "AXChildren") as? [AXUIElement] ?? [] {
    if let result = awakeSwitch(in: child) { return result }
  }
  return nil
}

func run() throws {
  guard let pid = NSRunningApplication.runningApplications(
    withBundleIdentifier: "com.ashlikesky.ashmactool").first?.processIdentifier else {
    throw CheckError.appMissing
  }
  let app = AXUIElementCreateApplication(pid)
  func control() throws -> AXUIElement {
    var roots = attribute(app, "AXWindows") as? [AXUIElement] ?? []
    if let extras = attribute(app, "AXExtrasMenuBar") { roots.append(extras as! AXUIElement) }
    for root in roots {
      if let result = awakeSwitch(in: root) { return result }
    }
    throw CheckError.controlMissing
  }
  func assertion() throws -> Bool {
    let task = Process(), pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    task.arguments = ["-g", "assertions"]
    task.standardOutput = pipe
    try task.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw CheckError.pmsetFailed }
    return String(decoding: data, as: UTF8.self).split(separator: "\n").contains {
      $0.contains("pid \(pid)(") && $0.contains("AshKit: keep display awake")
    }
  }
  func press() throws {
    guard AXUIElementPerformAction(try control(), kAXPressAction as CFString) == .success else {
      throw CheckError.pressFailed
    }
  }
  func check(_ expected: Bool) throws {
    for _ in 0..<12 {
      let visual = attribute(try control(), "AXValue") as? NSNumber
      if try visual?.boolValue == expected && assertion() == expected { return }
      Thread.sleep(forTimeInterval: 0.1)
    }
    throw CheckError.mismatch
  }
  let initial = try assertion()
  do {
    try check(initial)
    for desired in [!initial, initial, !initial, initial] {
      try press()
      try check(desired)
    }
  } catch {
    if try assertion() != initial { try press() }
    throw error
  }
  print("Display awake switch and macOS power assertion matched on all four presses.")
}

do { try run() } catch {
  fputs("Display awake check failed: \(error)\n", stderr)
  exit(1)
}
