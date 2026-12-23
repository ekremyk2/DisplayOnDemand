// DisplayOnDemand: USB-C monitors start as power only; a popup or the menu bar turns the picture on.
import AppKit
import IOKit
import ServiceManagement

// MARK: - Private macOS display calls (public API cannot turn a single display off)

private typealias SetEnabledFn = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError
private typealias ListFn = @convention(c) (UInt32, UnsafeMutablePointer<UInt32>, UnsafeMutablePointer<UInt32>) -> CGError

private let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
private let setEnabledFn = dlsym(skyLight, "SLSConfigureDisplayEnabled").map { unsafeBitCast($0, to: SetEnabledFn.self) }
private let listFn = dlsym(skyLight, "SLSGetDisplayList").map { unsafeBitCast($0, to: ListFn.self) }

func onlineDisplays() -> [CGDirectDisplayID] {
    var ids = [CGDirectDisplayID](repeating: 0, count: 32), count: UInt32 = 0
    guard CGGetOnlineDisplayList(32, &ids, &count) == .success else { return [] }
    return Array(ids.prefix(Int(count)))
}

/// Unlike the public list, this still includes displays that were turned off.
func allDisplays() -> [CGDirectDisplayID] {
    var ids = [CGDirectDisplayID](repeating: 0, count: 32), count: UInt32 = 0
    guard let listFn, listFn(32, &ids, &count) == .success else { return [] }
    return Array(ids.prefix(Int(count)))
}

@discardableResult
func setDisplay(_ id: CGDirectDisplayID, on: Bool) -> Bool {
    var config: CGDisplayConfigRef?
    guard let setEnabledFn, CGBeginDisplayConfiguration(&config) == .success else { return false }
    guard setEnabledFn(config, id, on) == .success else {
        CGCancelDisplayConfiguration(config)
        return false
    }
    return CGCompleteDisplayConfiguration(config, .forSession) == .success
}

// MARK: - USB-C monitors, read from the hardware registry (stays visible while the picture is off)

struct Monitor {
    let key: String  // unique per cable plug-in, so a replug counts as new
    let name: String
    let displayID: CGDirectDisplayID?
}

func services(_ className: String) -> [[String: Any]] {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS
    else { return [] }
    defer { IOObjectRelease(iterator) }
    var result: [[String: Any]] = []
    while case let service = IOIteratorNext(iterator), service != 0 {
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        if IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
           let dict = props?.takeRetainedValue() as? [String: Any] { result.append(dict) }
    }
    return result
}

let usbCPortType = 2

/// Port number -> ID of the current cable connection.
func usbCConnections() -> [Int: String] {
    var result: [Int: String] = [:]
    for port in services("IOPort")
    where port["PortType"] as? Int == usbCPortType && port["ConnectionActive"] as? Bool == true {
        if let number = port["PortNumber"] as? Int { result[number] = port["ConnectionUUID"] as? String ?? "port\(number)" }
    }
    return result
}

func usbCMonitors(_ connections: [Int: String]) -> [Monitor] {
    // ponytail: matched by model + serial; two identical monitors that report no serial could be
    // swapped if one is on HDMI. Match on the framebuffer path if that ever happens.
    // Online ones first: the full list may keep a stale entry for a monitor that was replugged.
    let online = onlineDisplays()
    var pool = online + allDisplays().filter { !online.contains($0) }
    pool.removeAll { CGDisplayIsBuiltin($0) != 0 }
    return services("IOPortTransportStateDisplayPort").compactMap { link in
        guard link["ParentBuiltInPortType"] as? Int == usbCPortType,
              link["Active"] as? Bool == true,
              let port = link["ParentBuiltInPortNumber"] as? Int, let connection = connections[port],
              let product = link["ProductID"] as? Int else { return nil }
        let serial = link["SerialNumber"] as? Int ?? 0
        let index = pool.firstIndex { Int(CGDisplayModelNumber($0)) == product && Int(CGDisplaySerialNumber($0)) == serial }
        return Monitor(key: "\(connection)/\(product)/\(serial)",
                       name: link["ProductName"] as? String ?? "USB-C Monitor",
                       displayID: index.map { pool.remove(at: $0) })
    }
}

/// What to do with a monitor: true = turn on, false = turn off, nil = leave alone.
/// Never leaves the Mac without a screen.
func change(wantsPicture: Bool, isOnline: Bool, hasOtherScreen: Bool) -> Bool? {
    let shouldBeOn = wantsPicture || !hasOtherScreen
    return shouldBeOn == isOnline ? nil : shouldBeOn
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var monitors: [Monitor] = []
    private var wantsPicture: [String: Bool] = [:]
    private var unanswered: Set<String> = []
    private var lastAttempt: [String: Date] = [:]
    private var turnedOff: Set<CGDirectDisplayID> = []
    private var popup: (key: String, alert: NSAlert)?
    private var timer: Timer?
    private var signals: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard setEnabledFn != nil, listFn != nil else {
            let alert = NSAlert()
            alert.messageText = "DisplayOnDemand does not work on this macOS version"
            alert.informativeText = "macOS no longer offers the call that turns a display off."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return NSApp.terminate(nil)
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Quit normally on kill/Ctrl-C too, so monitors get their picture back.
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }

        // ponytail: 1 s poll of a few registry entries; use IOKit notifications if it ever shows up in power use.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        // Include monitors a force-quit earlier run left off, not only the ones this run turned off.
        turnedOff.union(monitors.compactMap(\.displayID)).subtracting(onlineDisplays()).forEach { setDisplay($0, on: true) }
    }

    private func refresh() {
        let connections = usbCConnections()
        monitors = usbCMonitors(connections)

        // Forget choices only when the cable is gone; the video link alone can drop during sleep or an input change.
        let live = Set(connections.values)
        wantsPicture = wantsPicture.filter { live.contains($0.key.components(separatedBy: "/")[0]) }
        unanswered.formIntersection(wantsPicture.keys)
        lastAttempt = lastAttempt.filter { wantsPicture[$0.key] != nil }

        for monitor in monitors {
            guard let id = monitor.displayID else { continue }
            let online = onlineDisplays()
            let hasOther = online.contains { $0 != id }
            if wantsPicture[monitor.key] == nil {
                // New plug-in: power only. If it is the only screen (lid closed), it has to be the display.
                wantsPicture[monitor.key] = !hasOther
                if hasOther { unanswered.insert(monitor.key) }
            }
            if let on = change(wantsPicture: wantsPicture[monitor.key]!, isOnline: online.contains(id), hasOtherScreen: hasOther),
               Date().timeIntervalSince(lastAttempt[monitor.key] ?? .distantPast) > 3 {
                lastAttempt[monitor.key] = Date()
                if setDisplay(id, on: on) {
                    if on { turnedOff.remove(id) } else { turnedOff.insert(id) }
                }
            }
        }
        updatePopup()
        updateIcon()
    }

    private func updateIcon() {
        let online = onlineDisplays()
        let anyOn = monitors.contains { $0.displayID.map(online.contains) ?? false }
        let (symbol, label) = monitors.isEmpty ? ("cable.connector", "DisplayOnDemand: no USB-C monitor")
            : anyOn ? ("display", "DisplayOnDemand: monitor and power") : ("bolt.fill", "DisplayOnDemand: power only")
        guard statusItem.button?.toolTip != label else { return }
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        statusItem.button?.toolTip = label
    }

    private func choose(_ picture: Bool, for key: String) {
        guard wantsPicture[key] != nil else { return }
        wantsPicture[key] = picture
        unanswered.remove(key)
        lastAttempt[key] = nil
        refresh()
    }

    // MARK: Popup

    private func updatePopup() {
        if let popup, !unanswered.contains(popup.key) || !monitors.contains(where: { $0.key == popup.key }) {
            popup.alert.window.close()
            self.popup = nil
        }
        // Wait until the picture is really off, so the popup opens on a screen that stays.
        let online = onlineDisplays()
        guard popup == nil, let monitor = monitors.first(where: {
            unanswered.contains($0.key) && !($0.displayID.map(online.contains) ?? true)
        }) else { return }

        let alert = NSAlert()
        alert.messageText = "\(monitor.name) connected"
        alert.informativeText = "It is only charging this Mac. Use it as a display too?"
        alert.addButton(withTitle: "Keep Power Only")
        alert.addButton(withTitle: "Use as Display")
        // Shown as a normal window, not modal, so unplugging and the menu keep working.
        for (button, action) in zip(alert.buttons, [#selector(popupPowerOnly), #selector(popupUseDisplay)]) {
            button.target = self
            button.action = action
        }
        alert.layout()
        alert.window.isReleasedWhenClosed = false
        alert.window.level = .floating
        alert.window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        alert.window.center()
        popup = (monitor.key, alert)
        NSApp.activate(ignoringOtherApps: true)
        alert.window.makeKeyAndOrderFront(nil)
    }

    @objc private func popupPowerOnly() { if let popup { choose(false, for: popup.key) } }
    @objc private func popupUseDisplay() { if let popup { choose(true, for: popup.key) } }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        let online = onlineDisplays()
        if monitors.isEmpty {
            menu.addItem(withTitle: "No USB-C monitor connected", action: nil, keyEquivalent: "").isEnabled = false
        }
        for monitor in monitors {
            menu.addItem(.sectionHeader(title: monitor.name))
            let isOn = monitor.displayID.map(online.contains) ?? false
            let hasOther = online.contains { $0 != monitor.displayID }
            for (title, picture) in [("Power Only", false), ("Monitor + Power", true)] {
                let item = menu.addItem(withTitle: title, action: #selector(menuChoice), keyEquivalent: "")
                item.target = self
                item.representedObject = monitor.key
                item.tag = picture ? 1 : 0
                item.state = isOn == picture ? .on : .off
                item.isEnabled = picture || hasOther  // never turn off the only screen
            }
        }
        menu.addItem(.separator())
        let login = menu.addItem(withTitle: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(withTitle: "Quit DisplayOnDemand", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    }

    @objc private func menuChoice(_ item: NSMenuItem) {
        if let key = item.representedObject as? String { choose(item.tag == 1, for: key) }
    }

    @objc private func toggleLogin() {
        do {
            let service = SMAppService.mainApp
            if service.status == .enabled { try service.unregister() } else { try service.register() }
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }
}

if CommandLine.arguments.contains("--self-test") {
    precondition(change(wantsPicture: false, isOnline: true, hasOtherScreen: true) == false)
    precondition(change(wantsPicture: false, isOnline: true, hasOtherScreen: false) == nil)  // only screen stays on
    precondition(change(wantsPicture: false, isOnline: false, hasOtherScreen: false) == true)  // other screen went away
    precondition(change(wantsPicture: true, isOnline: false, hasOtherScreen: true) == true)
    precondition(change(wantsPicture: true, isOnline: true, hasOtherScreen: true) == nil)
    print("ok")
    exit(0)
}

let delegate = App()
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.accessory)
NSApp.run()
