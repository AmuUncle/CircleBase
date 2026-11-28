import Foundation
import CoreBluetooth
import UIKit

/// CoreBluetooth link to the CarDash round screen.
///
/// Faithful lean port of the proven New-MotoNav BleLink flow (the reference
/// project this whole app mirrors), stripped of its media/bulk-map features:
/// 1. connect(): retrieveConnectedPeripherals → saved identifier → scan
///    filtered by the NUS service UUID (the firmware advertises it, like
///    MotoNav's adv->addServiceUUID).
/// 2. TX notify subscribed → link ready → state lines are written to RX.
///    The RX characteristic is WRITE_ENC|WRITE_AUTHEN on the board, so the
///    first write triggers the iOS system pairing dialog (6-digit code shown
///    on the round screen — the same ESP_IO_CAP_OUT flow as MotoNav v6.5).
/// 3. Board replies "U,1" once authenticated (MotoNav's onAuthenticationComplete
///    behaviour); only then is the link marked verified and the clock synced.
/// 4. Clock: "T,<epoch>,<tz minutes>" right after verification, then every ~55 s
///    and on significant time changes (MotoNav's PhoneClockSync cadence).
final class BleLink: NSObject, ObservableObject {
    static let shared = BleLink()

    private let serviceUUID = CBUUID(string: Config.nusService)
    private let rxUUID = CBUUID(string: Config.nusRX)
    private let txUUID = CBUUID(string: Config.nusTX)

    @Published var status: String = "未连接"
    @Published var isReady = false        // connected + TX notify on
    @Published var discovered: [CBPeripheral] = []
    @Published var seenCount = 0
    @Published var battery: Int?
    @Published var charging = false
    @Published private(set) var verified = false   // "U,1" received
    @Published var lastSent: String = ""
    @Published var sentCount = 0

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var rxChar: CBCharacteristic?
    private var txChar: CBCharacteristic?
    private var txNotifyReady = false
    private var wantConnected = true
    private var connectionRetries = 0
    private var retryAfter: Double = 0
    private var heartbeat: Timer?
    private var lastClockAt = Date.distantPast

    // Outgoing queue: coalesced state lines + raw raster frames.
    private var queue: [Data] = []
    private var sending = false
    private var lastState: [String: String] = [:]
    private var stateOrder: [String] = []

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionRestoreIdentifierKey: "cardash.central"])
        NotificationCenter.default.addObserver(forName: UIApplication.significantTimeChangeNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.syncClock(force: true)
        }
        heartbeat = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.heartbeatTick()
        }
    }

    private func heartbeatTick() {
        syncClock()
        // Auto (re)connect while the user hasn't disconnected (MotoNav behaviour:
        // the screen boots advertising and the phone connects by itself).
        if wantConnected, !isReady, central.state == .poweredOn,
           peripheral == nil || peripheral?.state == .disconnected {
            connect()
        }
    }

    // MARK: - connection (MotoNav flow)

    /// Manual entry point from the connect screen; identical to auto-connect.
    func startScan() {
        connect()
    }

    func connect() {
        wantConnected = true
        connectionRetries = 0
        retryAfter = 0
        guard central.state == .poweredOn else {
            status = "蓝牙没打开"
            return
        }
        if let p = peripheral, p.state == .connected {
            if !isReady { discover(p) }
            return
        }
        if let p = peripheral, p.state == .connecting { return }
        // 1. Already connected system-wide (e.g. app relaunch).
        let known = central.retrieveConnectedPeripherals(withServices: [serviceUUID])
        if let p = known.first { attach(p); return }
        // 2. Bonded previously: direct connect, no scan needed.
        if let idStr = UserDefaults.standard.string(forKey: "ble_peripheral"),
           let id = UUID(uuidString: idStr),
           let p = central.retrievePeripherals(withIdentifiers: [id]).first {
            attach(p)
            return
        }
        // 3. Fresh discovery, filtered by the NUS UUID (board advertises it).
        status = "正在搜索圆屏…"
        central.scanForPeripherals(withServices: [serviceUUID], options: nil)
    }

    func disconnect() {
        wantConnected = false
        central.stopScan()
        if let p = peripheral { central.cancelPeripheralConnection(p) }
    }

    private func attach(_ p: CBPeripheral) {
        isReady = false
        txNotifyReady = false
        verified = false
        peripheral = p
        p.delegate = self
        rxChar = nil
        txChar = nil
        if p.state == .connected { discover(p); return }
        status = "正在连接…"
        central.connect(p, options: nil)
    }

    private func discover(_ p: CBPeripheral) {
        guard p === peripheral else { return }
        status = "已连接，正在读取圆屏服务…"
        p.discoverServices([serviceUUID])
    }

    private func retryConnection(_ p: CBPeripheral) {
        let delay = max(0, retryAfter - ProcessInfo.processInfo.systemUptime)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.wantConnected,
                  self.central.state == .poweredOn,
                  self.peripheral === p, p.state == .disconnected else { return }
            self.attach(p)
        }
    }

    private func onLinkReady() {
        guard !isReady, txNotifyReady, rxChar != nil else { return }
        isReady = true
        connectionRetries = 0
        status = "已连接 CarDash"
        // State writes hit the encrypted RX characteristic → iOS shows the
        // system pairing dialog with the 6-digit code from the round screen.
        resendAll()
    }

    // MARK: - clock sync (PhoneClockSync cadence)

    func syncClock(force: Bool = false) {
        guard isReady, verified else { return }
        let now = Date()
        guard force || now.timeIntervalSince(lastClockAt) >= 55 else { return }
        lastClockAt = now
        let epoch = Int64(now.timeIntervalSince1970)
        let tzMin = TimeZone.current.secondsFromGMT(for: now) / 60
        send("T,\(epoch),\(tzMin)", tag: "T")
    }

    // MARK: - outgoing data

    /// Send a text line, coalescing by tag (e.g. "V,"). Re-sent after reconnect.
    func send(_ line: String, tag: String? = nil) {
        let key = tag ?? String(line.prefix(2))
        lastState[key] = line
        if !stateOrder.contains(key) { stateOrder.append(key) }
        enqueue(line)
    }

    /// Raw lines without coalescing (raster map frames: every G/P/D must go).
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

    func sendRaw(_ lines: [String]) {
        for line in lines { sendRaw(line) }
    }

    func resendAll() {
        for key in stateOrder {
            if let line = lastState[key] { enqueue(line) }
        }
    }

    private func enqueue(_ line: String) {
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

    private func pump() {
        guard !sending, let p = peripheral, let rx = rxChar, isReady else { return }
        guard !queue.isEmpty else { return }
        sending = true
        let chunk = queue.removeFirst()
        p.writeValue(chunk, for: rx, type: .withoutResponse)
        sentCount += 1
        if let s = String(data: chunk, encoding: .utf8) { lastSent = s.trimmingCharacters(in: .newlines) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.012) { [weak self] in
            self?.sending = false
            self?.pump()
        }
    }
}

// MARK: - CBCentralManagerDelegate
extension BleLink: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn {
            isReady = false
            txNotifyReady = false
            verified = false
        }
        switch central.state {
        case .poweredOn: if wantConnected { connect() }
        case .unauthorized: status = "没有蓝牙权限：到 设置 → CarDash 里打开蓝牙"
        case .poweredOff: status = "蓝牙没打开"
        default: status = "蓝牙不可用"
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover p: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        seenCount += 1
        guard wantConnected else { return }
        if let current = peripheral, current.state == .connected || current.state == .connecting { return }
        discovered = [p]
        central.stopScan()
        attach(p)
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        guard p === peripheral else { return }
        UserDefaults.standard.set(p.identifier.uuidString, forKey: "ble_peripheral")
        status = "已连接，正在读取圆屏服务…"
        discover(p)
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect p: CBPeripheral, error: Error?) {
        guard p === peripheral else { return }
        isReady = false
        txNotifyReady = false
        verified = false
        connectionRetries += 1
        retryAfter = ProcessInfo.processInfo.systemUptime + (connectionRetries >= 3 ? 30 : 2)
        status = connectionRetries >= 3 ? "圆屏暂不可用，稍后自动重试" : "连接失败，重试中…"
        if wantConnected { retryConnection(p) }
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p === peripheral else { return }
        isReady = false
        txNotifyReady = false
        verified = false
        rxChar = nil
        txChar = nil
        connectionRetries += 1
        retryAfter = ProcessInfo.processInfo.systemUptime + (connectionRetries >= 3 ? 30 : 2)
        status = wantConnected ? "断开了，等圆屏回来自动重连…" : "未连接"
        if wantConnected { retryConnection(p) }
    }
}

// MARK: - CBPeripheralDelegate
extension BleLink: CBPeripheralDelegate {
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard p === peripheral, error == nil else { return }
        guard let s = p.services?.first(where: { $0.uuid == serviceUUID }) else {
            status = "找不到圆屏的服务"
            return
        }
        p.discoverCharacteristics([rxUUID, txUUID], for: s)
    }

    func peripheral(_ p: CBPeripheral,
                    didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard p === peripheral, error == nil else { return }
        for c in s.characteristics ?? [] {
            if c.uuid == rxUUID { rxChar = c }
            if c.uuid == txUUID {
                txChar = c
                txNotifyReady = c.isNotifying
                if !c.isNotifying { p.setNotifyValue(true, for: c) }
            }
        }
        if rxChar != nil {
            if txNotifyReady { onLinkReady() } else { status = "正在打开圆屏通知通道…" }
        } else {
            status = "找不到圆屏的收件通道"
        }
    }

    func peripheral(_ p: CBPeripheral,
                    didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        guard p === peripheral, ch === txChar else { return }
        txNotifyReady = error == nil && ch.isNotifying
        guard txNotifyReady else {
            isReady = false
            status = "圆屏通知通道未就绪，请重新连接"
            return
        }
        if rxChar != nil { onLinkReady() }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard p === peripheral, ch === txChar, error == nil,
              let data = ch.value, let text = String(data: data, encoding: .utf8) else { return }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Board confirms an authenticated link (MotoNav's "U,1"): from here the
        // app is verified, states are re-sent (any lost during pairing) and the
        // clock sync starts.
        if line == "U,1" {
            guard !verified else { return }
            verified = true
            status = "已配对"
            resendAll()
            syncClock(force: true)
            return
        }
        let parts = line.split(separator: ",", maxSplits: 2).map(String.init)
        guard parts.count >= 2, parts[0] == "R" else { return }
        switch parts[1] {
        case "BATT":
            if parts.count >= 3 { battery = Int(parts[2]) }
            if parts.count >= 4 { charging = parts[3] == "1" }
        case "ERR":
            status = "设备错误: \(parts.dropFirst(2).joined(separator: ","))"
        default:
            break
        }
    }
}
