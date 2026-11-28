import Foundation
import CoreBluetooth

/// CoreBluetooth link to the CarDash round screen.
/// - RX: phone writes text lines to NUS RX characteristic, chunked to ATT MTU
/// - TX: board notifies "R,..." acknowledgements / battery / memory
/// Same-class state lines are coalesced: only the newest is kept, and all are
/// re-sent after reconnect.
final class BleLink: NSObject, ObservableObject {
    static let shared = BleLink()

    @Published var status: String = "未连接"
    @Published var isReady = false        // connected + TX subscribed
    @Published var discovered: [CBPeripheral] = []
    @Published var battery: Int?
    @Published var charging = false
    @Published var lastSent: String = ""
    @Published var sentCount = 0
    @Published var pairingRequested = false   // board asked for 6-digit code
    @Published var pairingCodeInput = ""

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var rxChar: CBCharacteristic?
    private var txChar: CBCharacteristic?
    private var queue: [Data] = []
    private var sending = false
    private var lastState: [String: String] = [:]
    private var stateOrder: [String] = []
    private var reconnect = true

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionRestoreIdentifierKey: "cardash.central"])
    }

    // MARK: - public API

    func startScan() {
        guard central.state == .poweredOn else { return }
        discovered = []
        central.scanForPeripherals(withServices: [CBUUID(string: Config.nusService)],
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        status = "扫描中…"
    }

    func stopScan() { central.stopScan() }

    func connect(_ p: CBPeripheral) {
        stopScan()
        peripheral = p
        p.delegate = self
        central.connect(p, options: nil)
        status = "连接中…"
    }

    func disconnect() {
        reconnect = false
        if let p = peripheral { central.cancelPeripheralConnection(p) }
    }

    /// Send a text line, coalescing by its leading tag (e.g. "V,").
    func send(_ line: String, tag: String? = nil) {
        let key = tag ?? String(line.prefix(2))
        lastState[key] = line
        if !stateOrder.contains(key) { stateOrder.append(key) }
        enqueue(line)
    }

    /// Send a raw line WITHOUT state coalescing (used by raster map frames —
    /// every G/P/D line must be delivered; only the newest one is not enough).
    func sendRaw(_ line: String) {
        guard let data = (line + "\n").data(using: .utf8) else { return }
        let mtu = max(20, peripheral?.maximumWriteValueLength(for: .withoutResponse) ?? 20)
        var offset = 0
        while offset < data.count {
            let end = min(offset + mtu, data.count)
            queue.append(data.subdata(in: offset..<end))
            offset = end
        }
        pump()
    }

    /// Send a batch of raw lines in order (a complete raster frame).
    func sendRaw(_ lines: [String]) {
        for line in lines { sendRaw(line) }
    }

    /// Resend all remembered states after a reconnect.
    func resendAll() {
        for key in stateOrder {
            if let line = lastState[key] { enqueue(line) }
        }
    }

    /// Submit a 6-digit passkey when the board displays one.
    func submitPairingCode() {
        pairingRequested = false
        pairingCodeInput = ""
    }

    private func enqueue(_ line: String) {
        guard let data = (line + "\n").data(using: .utf8) else { return }
        // Split to the negotiated ATT payload size (default 20, larger after MTU exchange).
        let mtu = max(20, peripheral?.maximumWriteValueLength(for: .withoutResponse) ?? 20)
        var offset = 0
        while offset < data.count {
            let end = min(offset + mtu, data.count)
            queue.append(data.subdata(in: offset..<end))
            offset = end
        }
        pump()
    }

    private func pump() {
        guard !sending, let p = peripheral, let rx = rxChar, isReady else { return }
        guard !queue.isEmpty else { return }
        sending = true
        let chunk = queue.removeFirst()
        p.writeValue(chunk, for: rx, type: .withoutResponse)
        sentCount += 1
        if let s = String(data: chunk, encoding: .utf8) { lastSent = s.trimmingCharacters(in: .newlines) }
        // Without-response writes have no callback; pace them to avoid overflowing the board.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.012) { [weak self] in
            self?.sending = false
            self?.pump()
        }
    }
}

// MARK: - CBCentralManagerDelegate
extension BleLink: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: status = "就绪，等待连接"
        case .poweredOff: status = "蓝牙已关闭"
        default: status = "蓝牙不可用"
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String : Any],
                        rssi RSSI: NSNumber) {
        if !discovered.contains(where: { $0.identifier == peripheral.identifier }) {
            discovered.append(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        status = "已连接，发现服务…"
        peripheral.discoverServices([CBUUID(string: Config.nusService)])
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral, error: Error?) {
        status = "连接失败"
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        isReady = false
        rxChar = nil
        txChar = nil
        status = "已断开"
        if reconnect {
            status = "重连中…"
            central.connect(peripheral, options: nil)
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String : Any]) {
        // State restoration is optional; keep the app deterministic on relaunch.
    }
}

// MARK: - CBPeripheralDelegate
extension BleLink: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let services = peripheral.services else { return }
        for service in services where service.uuid == CBUUID(string: Config.nusService) {
            peripheral.discoverCharacteristics([CBUUID(string: Config.nusRX),
                                                CBUUID(string: Config.nusTX)], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil, let chars = service.characteristics else { return }
        for c in chars {
            if c.uuid == CBUUID(string: Config.nusRX) { rxChar = c }
            if c.uuid == CBUUID(string: Config.nusTX) {
                txChar = c
                peripheral.setNotifyValue(true, for: c)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if error == nil && characteristic.isNotifying {
            isReady = true
            status = "已连接 CarDash"
            resendAll()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let data = characteristic.value,
              let text = String(data: data, encoding: .utf8) else { return }
        let line = text.trimmingCharacters(in: .newlines)
        let parts = line.split(separator: ",", maxSplits: 2).map(String.init)
        guard parts.count >= 2, parts[0] == "R" else { return }
        switch parts[1] {
        case "BATT":
            if parts.count >= 3 { battery = Int(parts[2]) }
            if parts.count >= 4 { charging = parts[3] == "1" }
        case "PAIR":
            pairingRequested = true
        case "ERR":
            status = "设备错误: \(parts.dropFirst(2).joined(separator: ","))"
        default:
            break
        }
    }
}
