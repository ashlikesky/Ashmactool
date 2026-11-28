import AppKit
import Combine
import CoreLocation
import CoreWLAN
import Security

enum NetworkSecurity: String, Hashable {
  case open, enhanced, personal, enterprise, unsupported

  init(_ security: CWSecurity) {
    switch security {
    case .none: self = .open
    case .OWE, .oweTransition: self = .enhanced
    case .WEP, .wpaPersonal, .wpaPersonalMixed, .wpa2Personal, .personal, .wpa3Personal,
      .wpa3Transition:
      self = .personal
    case .dynamicWEP, .wpaEnterprise, .wpaEnterpriseMixed, .wpa2Enterprise, .enterprise,
      .wpa3Enterprise:
      self = .enterprise
    default: self = .unsupported
    }
  }
  static func kind(of network: CWNetwork) -> Self {
    let types: [CWSecurity] = [
      .wpa3Enterprise, .wpa2Enterprise, .wpaEnterprise, .enterprise, .dynamicWEP,
      .wpa3Personal, .wpa3Transition, .wpa2Personal, .wpaPersonal, .personal, .WEP,
      .OWE, .oweTransition, .none,
    ]
    return types.first(where: network.supportsSecurity).map(Self.init) ?? .unsupported
  }
}
struct NetworkKey: Hashable {
  let ssid: Data
  let security: NetworkSecurity
}
struct NearbyNetwork: Identifiable {
  let id: NetworkKey
  let name: String
  let radio: CWNetwork
  let known: Bool
}
private enum WirelessError: LocalizedError {
  case noRadio, off, redacted, unconfirmed
  case savedPassword(OSStatus)
  var errorDescription: String? {
    switch self {
    case .noRadio: return "没有可用的 Wi-Fi 接口。"
    case .off: return "Wi-Fi 已关闭。请在 Wi-Fi 设置中打开后重试。"
    case .redacted: return "系统未提供网络名称。请检查定位权限，然后刷新。"
    case .unconfirmed: return "系统尚未确认连接到所选网络。请刷新后查看当前连接。"
    case .savedPassword(let code): return "未能使用已存密码（\(code)）。请在此输入网络密码。"
    }
  }
}
final class Wireless: NSObject, ObservableObject, CLLocationManagerDelegate {
  @Published private(set) var networks: [NearbyNetwork] = []
  @Published private(set) var current: NetworkKey?
  @Published private(set) var working = false
  @Published private(set) var joining: NetworkKey?
  @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
  @Published private(set) var message = ""
  @Published private(set) var scanned = false
  @Published var editing: NetworkKey?
  private var location: CLLocationManager?
  private let worker = DispatchQueue(label: "com.ashlikesky.ashmactool.wifi", qos: .userInitiated)
  private var showing = false
  var allowed: Bool { authorization == .authorizedAlways }

  func enter() {
    showing = true
    if location == nil {
      let manager = CLLocationManager()
      location = manager
      manager.delegate = self
    }
    authorization = location!.authorizationStatus
    if allowed { scan() }
  }
  func leave() {
    showing = false
    editing = nil
  }
  func authorize() {
    NSApp.activate(ignoringOtherApps: true)
    if authorization == .notDetermined {
      location?.requestWhenInUseAuthorization()
    } else {
      NSWorkspace.shared.open(
        URL(
          string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices"
        )!)
    }
  }
  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    let previous = allowed
    authorization = manager.authorizationStatus
    if !allowed {
      networks = []
      current = nil
      scanned = false
      editing = nil
    } else if !previous && showing {
      scan()
    }
  }
  private static func interface() throws -> CWInterface {
    guard let radio = CWWiFiClient.shared().interface() else { throw WirelessError.noRadio }
    guard radio.powerOn() else { throw WirelessError.off }
    return radio
  }
  static func connected(_ interface: CWInterface) -> NetworkKey? {
    interface.ssidData().map {
      NetworkKey(ssid: $0, security: NetworkSecurity(interface.security()))
    }
  }
  func refreshCurrent() {
    guard showing, allowed, !working, let interface = CWWiFiClient.shared().interface() else {
      return
    }
    let value = Self.connected(interface)
    if current != value { current = value }
  }
  func scan() {
    guard allowed, !working else { return }
    working = true
    message = ""
    editing = nil
    worker.async {
      let read = Result { () -> ([NearbyNetwork], NetworkKey?) in
        let radio = try Self.interface()
        let found = try radio.scanForNetworks(withSSID: nil)
        let profiles = radio.configuration()?.networkProfiles.array as? [CWNetworkProfile] ?? []
        let known = Set(
          profiles.compactMap { profile in
            profile.ssidData.map {
              NetworkKey(ssid: $0, security: NetworkSecurity(profile.security))
            }
          })
        var accessPoints: [NetworkKey: NearbyNetwork] = [:]
        for ap in found {
          guard let ssid = ap.ssidData, let name = ap.ssid, !name.isEmpty else { continue }
          let key = NetworkKey(ssid: ssid, security: NetworkSecurity.kind(of: ap))
          if let existing = accessPoints[key], existing.radio.rssiValue >= ap.rssiValue { continue }
          accessPoints[key] = NearbyNetwork(
            id: key, name: name, radio: ap, known: known.contains(key))
        }
        if !found.isEmpty && accessPoints.isEmpty { throw WirelessError.redacted }
        let active = Self.connected(radio)
        let sorted = accessPoints.values.sorted {
          if ($0.id == active) != ($1.id == active) { return $0.id == active }
          if $0.known != $1.known { return $0.known }
          if $0.radio.rssiValue != $1.radio.rssiValue {
            return $0.radio.rssiValue > $1.radio.rssiValue
          }
          return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return (sorted, active)
      }
      DispatchQueue.main.async {
        self.working = false
        guard self.allowed else { return }
        switch read {
        case .success(let (list, active)):
          self.networks = list
          self.current = active
          self.scanned = true
        case .failure(let error):
          self.networks = []
          self.current = nil
          self.scanned = false
          self.message = error.localizedDescription
        }
      }
    }
  }
  func select(_ n: NearbyNetwork) {
    guard allowed, !working, n.id != current else { return }
    message = ""
    switch n.id.security {
    case .personal where !n.known, .enterprise: editing = n.id
    case .unsupported: message = "该网络的认证方式需要在系统 Wi-Fi 设置中完成。"
    default: join(n, user: "", password: nil)
    }
  }
  func join(_ n: NearbyNetwork, user: String, password: String?) {
    guard allowed, !working, networks.contains(where: { $0.id == n.id }) else { return }
    working = true
    joining = n.id
    editing = nil
    message = ""
    worker.async {
      let result = Result { () -> Void in
        let radio = try Self.interface()
        switch n.id.security {
        case .personal:
          var secret = password
          if secret == nil {
            var saved: NSString?
            var status = CWKeychainFindWiFiPassword(.user, n.id.ssid, &saved)
            if status == errSecItemNotFound {
              status = CWKeychainFindWiFiPassword(.system, n.id.ssid, &saved)
            }
            guard status == errSecSuccess, let saved else {
              throw WirelessError.savedPassword(status)
            }
            secret = saved as String
          }
          try radio.associate(to: n.radio, password: secret)
        case .enterprise:
          try radio.associate(
            toEnterpriseNetwork: n.radio, identity: nil, username: user, password: password)
        case .open, .enhanced: try radio.associate(to: n.radio, password: nil)
        case .unsupported: throw OrganizerError("此认证方式需要系统 Wi-Fi 设置。")
        }
        for _ in 0..<16 {
          if Self.connected(radio) == n.id { return }
          Thread.sleep(forTimeInterval: 0.25)
        }
        throw WirelessError.unconfirmed
      }
      let active = CWWiFiClient.shared().interface().flatMap(Self.connected)
      DispatchQueue.main.async {
        self.working = false
        self.joining = nil
        guard self.allowed else { return }
        self.current = active
        switch result {
        case .success:
          self.message =
            active == n.id ? "已连接到所选网络。" : WirelessError.unconfirmed.localizedDescription
        case .failure(let err):
          self.message = err.localizedDescription
          if self.showing && active != n.id && [.personal, .enterprise].contains(n.id.security) {
            self.editing = n.id
          }
        }
      }
    }
  }
}
