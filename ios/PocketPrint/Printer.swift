import Foundation
import CoreBluetooth
import Combine
import UIKit

final class Printer: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published private(set) var status = "Starting Bluetooth…"
    @Published private(set) var ready = false
    @Published private(set) var printing = false
    @Published private(set) var connecting = false
    @Published private(set) var progress = 0.0
    @Published private(set) var diagnostics: [String] = []
    private var central: CBCentralManager!
    private var printer: CBPeripheral?
    private var writer: CBCharacteristic?
    private let serviceUUID = CBUUID(string: "FF00")
    private let writeUUID = CBUUID(string: "FF02")
    private var packets: [PrintPacket] = []
    private var cursor = 0, sent = 0, total = 0
    private var job = UUID(), connectionAttempt = UUID()
    private var acknowledgement: PrintPacket?
    private var previousIdleTimer = false

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    private func log(_ message: String) {
        diagnostics.append(message)
        if diagnostics.count > 100 { diagnostics.removeFirst(diagnostics.count - 100) }
    }

    func connect() {
        guard central.state == .poweredOn, !connecting, !ready, !printing else { return }
        connectionAttempt = UUID()
        let attempt = connectionAttempt
        connecting = true
        status = "Looking for M02…"
        // The M02's advert may not include its service UUID. Search names, as in the working web test.
        if let stored = UserDefaults.standard.string(forKey: "M02Peripheral"),
           let id = UUID(uuidString: stored),
           let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            beginConnection(known)
        } else {
            scan()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.connecting, self.connectionAttempt == attempt else { return }
            self.central.stopScan()
            if let p = self.printer { self.central.cancelPeripheralConnection(p) }
            UserDefaults.standard.removeObject(forKey: "M02Peripheral")
            self.resetConnection("Connection timed out — try again")
        }
    }

    private func scan() {
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    private func beginConnection(_ peripheral: CBPeripheral) {
        central.stopScan()
        printer = peripheral
        peripheral.delegate = self
        status = "Connecting to \(peripheral.name ?? "M02")…"
        log(status)
        central.connect(peripheral)
    }

    func disconnect() {
        guard !printing else { return }
        central.stopScan()
        if let p = printer { central.cancelPeripheralConnection(p) }
        resetConnection("Disconnected")
    }

    private func resetConnection(_ message: String) {
        if printing { finishJob(message) }
        ready = false; connecting = false; writer = nil; printer = nil
        status = message; log(message)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            if !ready { status = "Ready to connect" }
        } else {
            resetConnection(central.state == .unauthorized ? "Allow Bluetooth in Settings" : "Bluetooth unavailable")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard connecting, printer == nil else { return }
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? "").uppercased()
        guard name == "M02" || name.hasSuffix("_M02") || name.hasSuffix(" M02") else { return }
        beginConnection(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === printer else { return }
        log("GATT connected; discovering FF00")
        peripheral.discoverServices([serviceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === printer else { return }
        UserDefaults.standard.removeObject(forKey: "M02Peripheral")
        resetConnection(error?.localizedDescription ?? "Connection failed")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === printer else { return }
        resetConnection("Printer disconnected" + (error.map { ": " + $0.localizedDescription } ?? ""))
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === printer else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
            central.cancelPeripheralConnection(peripheral)
            resetConnection(error?.localizedDescription ?? "FF00 service not found"); return
        }
        peripheral.discoverCharacteristics([writeUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === printer else { return }
        guard error == nil, let characteristic = service.characteristics?.first(where: { $0.uuid == writeUUID }),
              characteristic.properties.contains(.write), characteristic.properties.contains(.writeWithoutResponse) else {
            central.cancelPeripheralConnection(peripheral)
            resetConnection("FF02 with fast writes not found"); return
        }
        writer = characteristic
        ready = true; connecting = false
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: "M02Peripheral")
        status = "Connected to M02"
        log("FF00 / FF02 ready")
    }

    func printRaster(_ raster: Data) {
        guard ready, !printing, let p = printer, writer != nil else { return }
        let chunk = min(128, p.maximumWriteValueLength(for: .withoutResponse),
                        p.maximumWriteValueLength(for: .withResponse))
        guard chunk >= 8 else { status = "Bluetooth packet size too small"; return }
        let next = M02Protocol.packets(raster: raster, chunkSize: chunk)
        guard !next.isEmpty else { return }
        packets = next; cursor = 0; sent = 0; total = raster.count; progress = 0
        job = UUID(); printing = true; acknowledgement = nil
        previousIdleTimer = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        status = "Sending photo…"
        log("Sending \(raster.count) bytes in packets up to \(chunk)")
        sendNext()
    }

    private func scheduleNext(after delay: TimeInterval) {
        let token = job
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.printing, self.job == token else { return }
            self.sendNext()
        }
    }

    private func sendNext() {
        guard printing, let p = printer, let w = writer, p.state == .connected else {
            if printing { finishJob("Connection lost during print") }
            return
        }
        guard cursor < packets.count else { finishJob("Sent — check paper"); return }
        let packet = packets[cursor]
        if packet.acknowledged {
            // Drain the local no-response queue before the next command.
            guard p.canSendWriteWithoutResponse else { scheduleNext(after: 0.025); return }
            acknowledgement = packet
            p.writeValue(packet.data, for: w, type: .withResponse)
            let token = job, pending = cursor
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, self.job == token, self.printing, self.cursor == pending, self.acknowledgement != nil else { return }
                self.finishJob("Printer did not acknowledge command")
            }
        } else {
            guard p.canSendWriteWithoutResponse else { scheduleNext(after: 0.025); return }
            p.writeValue(packet.data, for: w, type: .withoutResponse)
            sent += packet.rasterBytes
            progress = Double(sent) / Double(total)
            cursor += 1
            scheduleNext(after: packet.delay)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === printer, printing, characteristic.uuid == writeUUID, let packet = acknowledgement else { return }
        acknowledgement = nil
        if let error { finishJob(error.localizedDescription); return }
        cursor += 1
        scheduleNext(after: packet.delay)
    }

    private func finishJob(_ message: String) {
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimer
        printing = false; acknowledgement = nil; packets = []; job = UUID()
        status = message; log(message)
    }
}
