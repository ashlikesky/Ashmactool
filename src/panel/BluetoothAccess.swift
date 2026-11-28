import CoreBluetooth

@_silgen_name("ash_bluetooth_access_changed") private func accessChanged()

// IOBluetooth synchronously waits for CoreBluetooth during its first controller
// lookup. Let the UI run while the system presents the initial permission sheet.
private final class BluetoothAccess: NSObject, CBCentralManagerDelegate {
  static let shared = BluetoothAccess()
  private var request: CBCentralManager?

  func requestIfNeeded() {
    guard CBManager.authorization == .notDetermined, request == nil else { return }
    request = CBCentralManager(delegate: self, queue: .main,
      options: [CBCentralManagerOptionShowPowerAlertKey: false])
  }
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    guard CBManager.authorization != .notDetermined else { return }
    DispatchQueue.main.async { [weak self] in
      self?.request = nil
      accessChanged()
    }
  }
}

@_cdecl("ash_bluetooth_allowed") func bluetoothAllowed() -> Bool {
  CBManager.authorization == .allowedAlways
}
@_cdecl("ash_bluetooth_prepare") func bluetoothPrepare() {
  DispatchQueue.main.async { BluetoothAccess.shared.requestIfNeeded() }
}
