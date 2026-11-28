import AppKit

// Compile with Controls.swift. The optional live check only acts on the dedicated fixture.
@main struct MenuOrganizerCheck {
  static func main() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let url = folder.appendingPathComponent("state.plist")
    defer { try? FileManager.default.removeItem(at: folder) }
    var state = try OrganizerState.load(from: url)
    precondition(state.rules.isEmpty)
    for expanded in [false, true] {
      precondition(Group.visible.shows(expanded: expanded))
      precondition(!Group.permanent.shows(expanded: expanded))
      precondition(Group.hidden.shows(expanded: expanded) == expanded)
    }
    state.rules = [Rule(name: "Fixture", group: .hidden, original: true, bundleID: nil)]
    state.pending = ["Fixture": false]
    try state.save(to: url)
    let saved = try OrganizerState.load(from: url)
    precondition(saved.pending == state.pending && saved.rules.first?.original == true)
    try Data("bad plist".utf8).write(to: url)
    do {
      _ = try OrganizerState.load(from: url)
      fatalError("accepted corrupt settings")
    } catch { print("group states, recovery journal and corrupt settings: passed") }
    guard CommandLine.arguments.contains("--live-fixture") else { return }
    let name = "AshmactoolLayoutFixture"
    let id = "org.ashmactool.layoutfixture"
    guard runningApp(named: name)?.bundleIdentifier == id else {
      throw OrganizerError("Dedicated fixture unavailable")
    }
    DispatchQueue.global().async {
      do {
        let controls = try SystemControls.resolve()
        guard controls["Ashmactool"] == nil, let control = controls[name] else {
          throw OrganizerError("Missing fixture switch")
        }
        let original = try control.read()
        do {
          try SystemControls.apply([name: false], to: controls)
          try SystemControls.apply([name: false], to: controls)
          let retained = try extraItems(
            for: Rule(name: name, group: .hidden, original: original, bundleID: id))
          guard retained.count == 3,
            AXUIElementPerformAction(retained[0], kAXPressAction as CFString) == .success
          else {
            throw OrganizerError("Hidden fixture action unavailable")
          }
          do {
            try SystemControls.apply([name: true, "Missing fixture": false], to: controls)
            fatalError("accepted an absent switch")
          } catch {
            let value = try control.read()
            precondition(!value)
          }
          try SystemControls.apply([name: true], to: controls)
          let enabled = try control.read()
          precondition(enabled)
        } catch {
          try control.set(original)
          throw error
        }
        try control.set(original)
        print("system switch hide / idempotent retry / hidden AX action / show / restore: passed")
        exit(0)
      } catch {
        fputs("\(error.localizedDescription)\n", stderr)
        exit(1)
      }
    }
    RunLoop.main.run()
  }
}
