import CoreWLAN
import Foundation

@main struct WirelessCheck {
  static func main() {
    let name = Data("Fixture".utf8)
    let personal = NetworkKey(ssid: name, security: .personal)
    let open = NetworkKey(ssid: name, security: .open)
    precondition(personal != open)
    precondition(NetworkSecurity(.wpa3Transition) == .personal)
    precondition(NetworkSecurity(.wpa3Enterprise) == .enterprise)
    precondition(NetworkSecurity(.OWE) == .enhanced)
    precondition(NetworkSecurity(.unknown) == .unsupported)
    let controller = Wireless()
    controller.scan()
    precondition(!controller.working && controller.networks.isEmpty)
    print(
      "same-name security separation, security families and pre-authorization scan gate: passed")
  }
}
