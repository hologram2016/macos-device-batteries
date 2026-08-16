import AppKit
import Foundation
import GameController
import IOBluetooth

private let bundleID = "com.devicebatteries.app"
private let updateInterval: TimeInterval = 15

enum Kind {
    case airPods
    case playStation
    case other
}

struct Accessory {
    var id: String
    var name: String
    var kind: Kind
    var connected: Bool
    var left: Int?
    var right: Int?
    var casePct: Int?
    var single: Int?
    var charging: Bool?

    var glancePercent: Int? {
        let buds = [left, right].compactMap { $0 }
        if !buds.isEmpty { return buds.min() }
        return single
    }

    var detailLines: [String] {
        var lines: [String] = []
        if let left { lines.append("Left          \(left)%") }
        if let right { lines.append("Right         \(right)%") }
        if let casePct { lines.append("Case          \(casePct)%") }
        if lines.isEmpty, let single {
            var s = "Battery       \(single)%"
            if charging == true { s += "  charging" }
            lines.append(s)
        } else if charging == true {
            lines.append("Charging")
        }
        if lines.isEmpty {
            lines.append(connected ? "Connected     no %" : "Not connected")
        }
        return lines
    }
}

func parsePercent(_ value: Any?) -> Int? {
    guard let value else { return nil }
    if let n = value as? Int { return clampPercent(n) }
    if let n = value as? Double {
        if n <= 1.0 { return clampPercent(Int((n * 100).rounded())) }
        return clampPercent(Int(n.rounded()))
    }
    if let n = value as? NSNumber {
        let d = n.doubleValue
        if d <= 1.0 && d >= 0 { return clampPercent(Int((d * 100).rounded())) }
        return clampPercent(n.intValue)
    }
    if let s = value as? String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "%", with: "")
        if let n = Int(t) { return clampPercent(n) }
        if let d = Double(t) { return clampPercent(Int(d.rounded())) }
    }
    return nil
}

func clampPercent(_ n: Int) -> Int { min(100, max(0, n)) }

func shortName(_ raw: String, kind: Kind) -> String {
    let l = raw.lowercased()
    if l.contains("airpods pro") { return "AirPods Pro" }
    if l.contains("airpods") { return "AirPods" }
    if l.contains("dualsense") { return "DualSense" }
    if l.contains("dualshock") { return "DualShock" }
    if l.contains("wireless controller") { return kind == .playStation ? "PlayStation" : raw }
    if kind == .playStation { return "PlayStation" }
    if kind == .airPods { return "AirPods" }
    return raw
}

func kindFor(name: String, vendor: String?, product: String?, minor: String?, isController: Bool) -> Kind {
    let blob = [name, vendor, product, minor].compactMap { $0 }.joined(separator: " ").lowercased()
    if isController
        || blob.contains("dualsense") || blob.contains("dualshock")
        || blob.contains("sony interactive") || blob.contains("wireless controller") {
        return .playStation
    }
    if blob.contains("airpods") || blob.contains("beats") {
        return .airPods
    }
    if (minor ?? "").lowercased().contains("headphone") && (vendor ?? "").lowercased().contains("4c") {
        return .airPods
    }
    return .other
}

func normalizeAddress(_ raw: String) -> String {
    raw.lowercased().replacingOccurrences(of: "-", with: ":")
}

func collectProfilerDevices() -> [Accessory] {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
    proc.arguments = ["SPBluetoothDataType", "-xml"]
    let out = Pipe()
    proc.standardOutput = out
    proc.standardError = Pipe()
    do { try proc.run() } catch { return [] }
    proc.waitUntilExit()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    guard let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
        return []
    }
    var found: [Accessory] = []

    func consider(_ dict: [String: Any], defaultName: String?, connectedHint: Bool?) {
        let name = (dict["device_name"] as? String)
            ?? (dict["_name"] as? String)
            ?? defaultName
        let hasDeviceBits = dict.keys.contains(where: { $0.hasPrefix("device_") || $0.lowercased().contains("battery") })
        guard hasDeviceBits || name != nil else { return }
        let display = name ?? defaultName ?? "Device"
        var connected = connectedHint ?? false
        if let c = dict["device_connected"] {
            if let s = c as? String { connected = s.lowercased() == "yes" || s == "1" }
            if let b = c as? Bool { connected = b }
            if let n = c as? NSNumber { connected = n.boolValue }
        }
        let vendor = dict["device_vendorID"] as? String
        let product = dict["device_productID"] as? String
        let minor = dict["device_minorType"] as? String
        let addr = (dict["device_address"] as? String).map(normalizeAddress)
        let kind = kindFor(name: display, vendor: vendor, product: product, minor: minor, isController: false)
        let left = parsePercent(dict["device_batteryLevelLeft"] ?? dict["device_batteryPercentLeft"])
        let right = parsePercent(dict["device_batteryLevelRight"] ?? dict["device_batteryPercentRight"])
        let casePct = parsePercent(dict["device_batteryLevelCase"] ?? dict["device_batteryPercentCase"])
        let single = parsePercent(
            dict["device_batteryLevel"]
                ?? dict["device_batteryLevelSingle"]
                ?? dict["device_batteryPercent"]
                ?? dict["device_batteryPercentSingle"]
        )
        if kind == .other && left == nil && right == nil && casePct == nil && single == nil {
            return
        }
        found.append(Accessory(
            id: addr ?? display,
            name: shortName(display, kind: kind),
            kind: kind,
            connected: connected,
            left: left,
            right: right,
            casePct: casePct,
            single: single,
            charging: nil
        ))
    }

    func walk(_ any: Any, parentKey: String?, itemName: String?) {
        if let dict = any as? [String: Any] {
            let connectedHint: Bool? = {
                if parentKey == "device_connected" { return true }
                if parentKey == "device_not_connected" { return false }
                return nil
            }()
            consider(dict, defaultName: itemName, connectedHint: connectedHint)
            for (k, v) in dict {
                if let nested = v as? [String: Any], k != "_properties" {
                    // Name-keyed device dictionaries: { "AirPods Pro": { device_* } }
                    let looksLikeDevice = nested.keys.contains(where: { $0.hasPrefix("device_") })
                    if looksLikeDevice {
                        consider(nested, defaultName: k, connectedHint: connectedHint)
                    }
                }
                walk(v, parentKey: k, itemName: itemName)
            }
        } else if let arr = any as? [Any] {
            for item in arr {
                if let dict = item as? [String: Any], dict.keys.contains(where: { $0.hasPrefix("device_") }) {
                    walk(dict, parentKey: parentKey, itemName: itemName)
                } else if let dict = item as? [String: Any] {
                    for (k, v) in dict {
                        walk(v, parentKey: parentKey, itemName: k)
                    }
                } else {
                    walk(item, parentKey: parentKey, itemName: itemName)
                }
            }
        }
    }

    walk(root, parentKey: nil, itemName: nil)

    // Merge duplicates by id.
    var byID: [String: Accessory] = [:]
    for a in found {
        if var existing = byID[a.id] {
            existing.connected = existing.connected || a.connected
            existing.left = existing.left ?? a.left
            existing.right = existing.right ?? a.right
            existing.casePct = existing.casePct ?? a.casePct
            existing.single = existing.single ?? a.single
            byID[a.id] = existing
        } else {
            byID[a.id] = a
        }
    }
    return Array(byID.values)
}

func pairedHeadphones() -> [Accessory] {
    guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return [] }
    return paired.compactMap { d in
        let name = d.name ?? "Headphones"
        let kind = kindFor(name: name, vendor: nil, product: nil, minor: nil, isController: false)
        guard kind == .airPods else { return nil }
        let addr = (d.addressString as String?).map(normalizeAddress) ?? name
        return Accessory(
            id: addr,
            name: shortName(name, kind: .airPods),
            kind: .airPods,
            connected: d.isConnected(),
            left: nil, right: nil, casePct: nil, single: nil, charging: nil
        )
    }
}

func controllers() -> [Accessory] {
    GCController.controllers().enumerated().compactMap { idx, c in
        let raw = [c.vendorName, c.productCategory].compactMap { $0 }.joined(separator: " ")
        let kind = kindFor(name: raw, vendor: c.vendorName, product: c.productCategory, minor: nil, isController: true)
        guard kind == .playStation || c.extendedGamepad != nil else { return nil }
        var single: Int?
        var charging: Bool?
        if let bat = c.battery {
            if bat.batteryLevel >= 0 {
                single = clampPercent(Int((Double(bat.batteryLevel) * 100).rounded()))
            }
            charging = (bat.batteryState == .charging)
        }
        let name = shortName(c.vendorName ?? "Controller", kind: .playStation)
        return Accessory(
            id: "gc-\(c.vendorName ?? "")-\(idx)",
            name: name,
            kind: .playStation,
            connected: true,
            left: nil, right: nil, casePct: nil,
            single: single,
            charging: charging
        )
    }
}

func mergeAccessories() -> [Accessory] {
    var list = collectProfilerDevices()
    for p in pairedHeadphones() {
        if let i = list.firstIndex(where: { $0.id == p.id || $0.name == p.name }) {
            list[i].connected = list[i].connected || p.connected
        } else {
            list.append(p)
        }
    }
    list.append(contentsOf: controllers())
    // Prefer AirPods + PlayStation in the menu; drop unknown empties.
    list = list.filter { $0.kind != .other }
    list.sort { a, b in
        if a.connected != b.connected { return a.connected && !b.connected }
        if a.kind != b.kind { return a.kind == .airPods }
        return a.name < b.name
    }
    return list
}

func glanceTitle(_ items: [Accessory]) -> (String, NSColor) {
    let live = items.filter(\.connected)
    if live.isEmpty { return ("—", .secondaryLabelColor) }

    func piece(_ a: Accessory) -> String? {
        let mark = a.kind == .airPods ? "🎧" : "P"
        if let p = a.glancePercent { return "\(mark)\(p)" }
        return a.connected ? mark : nil
    }

    let air = live.first(where: { $0.kind == .airPods }).flatMap(piece)
    let pad = live.first(where: { $0.kind == .playStation }).flatMap(piece)
    let parts = [air, pad].compactMap { $0 }
    let title = parts.isEmpty ? "—" : parts.joined(separator: " ")

    let worst = live.compactMap(\.glancePercent).min() ?? 100
    let color: NSColor
    if worst < 20 { color = .systemRed }
    else if worst < 35 { color = .systemOrange }
    else { color = .labelColor }
    return (title, color)
}

func printOnce() {
    let items = mergeAccessories()
    if items.isEmpty {
        print("none")
    } else {
        for a in items {
            let pct = a.glancePercent.map { "\($0)%" } ?? "—"
            let state = a.connected ? "connected" : "paired"
            print("\(a.name)\t\(state)\t\(pct)")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private var readyTimer: Timer?
    private var items: [Accessory] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        if !others.isEmpty {
            NSApp.terminate(nil)
            return
        }
        NotificationCenter.default.addObserver(
            forName: .GCControllerDidConnect, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh() }
        NotificationCenter.default.addObserver(
            forName: .GCControllerDidDisconnect, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh() }
        GCController.startWirelessControllerDiscovery(completionHandler: nil)
        startWhenMenuBarReady()
    }

    private func dockIsUp() -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.apple.dock"
        }
    }

    private func startWhenMenuBarReady() {
        if dockIsUp() {
            setupItem()
            return
        }
        let deadline = Date().addingTimeInterval(45)
        readyTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            if self.dockIsUp() || Date() > deadline {
                t.invalidate()
                self.readyTimer = nil
                self.setupItem()
            }
        }
        if let readyTimer { RunLoop.main.add(readyTimer, forMode: .common) }
    }

    private func setupItem() {
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            statusItem = item
        }
        if timer == nil {
            let t = Timer(timeInterval: updateInterval, repeats: true) { [weak self] _ in
                self?.refresh()
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        refresh()
    }

    @objc private func refresh() {
        items = mergeAccessories()
        apply()
    }

    private func apply() {
        guard let button = statusItem?.button else { return }
        let (title, color) = glanceTitle(items)
        button.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular),
            .foregroundColor: color,
        ])
        let live = items.filter(\.connected)
        if live.isEmpty {
            button.toolTip = "No AirPods or PlayStation controller connected"
        } else {
            button.toolTip = live.map { a in
                if let p = a.glancePercent { return "\(a.name) \(p)%" }
                return a.name
            }.joined(separator: " · ")
        }
        statusItem?.menu = buildMenu()
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        func info(_ text: String) {
            let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        func action(_ text: String, _ sel: Selector) {
            let item = NSMenuItem(title: text, action: sel, keyEquivalent: "")
            item.target = self
            item.isEnabled = true
            menu.addItem(item)
        }

        if items.isEmpty {
            info("No AirPods or DualSense seen")
        } else {
            for (i, a) in items.enumerated() {
                if i > 0 { menu.addItem(.separator()) }
                let head = a.connected ? a.name : "\(a.name)  ·  not connected"
                info(head)
                if a.connected {
                    for line in a.detailLines { info(line) }
                }
            }
        }

        menu.addItem(.separator())
        info("AirPods % from Bluetooth; pad % from Game Controller")
        menu.addItem(.separator())
        action("Refresh", #selector(refresh))
        action("Quit Device Batteries", #selector(quit))
        return menu
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

if CommandLine.arguments.contains("--once") {
    printOnce()
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
