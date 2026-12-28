//
//  AppDelegate.swift
//  Squish
//

import Cocoa
import SwiftUI
import Darwin
import Carbon
import UserNotifications
import ServiceManagement

class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var activationObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        requestNotificationPermission()
        installHotKeyHandler()
        refreshHotKey()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refreshHotKey() }
        if UserDefaults.standard.object(forKey: "launchAtLogin") as? Bool ?? true { registerLoginItem() }
        _ = ArchivePressure.shared
        _ = ProgressPanelController.shared
        // Open settings on a direct launch, not when launched as a login item.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let isLogin = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if !isLogin { showSettings() }
    }

    // MARK: - Auto-launch at Login

    private func registerLoginItem() {
        if #available(macOS 13.0, *) {
            do {
                try SMAppService.mainApp.register()
            } catch {}
        } else {
            registerLaunchAgentLegacy()
        }
    }

    private func registerLaunchAgentLegacy() {
        guard let bundleID = Bundle.main.bundleIdentifier,
              let execPath = Bundle.main.executablePath else { return }

        let launchAgentsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents")
        let plistPath = launchAgentsDir.appendingPathComponent("\(bundleID).plist")

        guard !FileManager.default.fileExists(atPath: plistPath.path) else { return }

        let plist: [String: Any] = [
            "Label": bundleID,
            "ProgramArguments": [execPath],
            "RunAtLoad": true,
            "KeepAlive": false
        ]

        try? FileManager.default.createDirectory(at: launchAgentsDir, withIntermediateDirectories: true)
        try? (plist as NSDictionary).write(to: plistPath)
    }

    // MARK: - Global Hotkey (Cmd+L)

    private func installHotKeyHandler() {

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

        InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, event, userData) -> OSStatus in
                guard let userData = userData else { return OSStatus(eventNotHandledErr) }
                var hkID = EventHotKeyID()
                GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                if hkID.id == 1 {
                    let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
                    DispatchQueue.main.async { delegate.compressSelected() }
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )

    }

    private func refreshHotKey() {
        let finder = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
        if !finder {
            if let ref = hotKeyRef { UnregisterEventHotKey(ref); hotKeyRef = nil }
            return
        }
        guard hotKeyRef == nil else { return }
        var id = EventHotKeyID()
        id.signature = fourCharCode("SqHK")
        id.id = 1
        let status = RegisterEventHotKey(37, UInt32(cmdKey), id, GetApplicationEventTarget(), 0, &hotKeyRef)
        if status != noErr {
            hotKeyRef = nil
            NSLog("Squish could not register Finder shortcut: %d", status)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let active = ProgressPanelManager.shared.tasks.filter { !$0.isFinished }
        guard !active.isEmpty else { return .terminateNow }
        for task in active { task.cancel() }
        jobs.async { DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: true) } }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let ref = hotKeyRef { UnregisterEventHotKey(ref) }
        if let ref = eventHandlerRef { RemoveEventHandler(ref) }
        if let observer = activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    // MARK: - Archive coordinator

    private let jobs = DispatchQueue(label: "com.squish.archive", qos: .userInitiated)
    private var reserved = Set<String>()
    private var settingsWindow: NSWindow?

    private func reserveName(dir: URL, base: String) -> URL {
        var i = 1
        while true {
            let name = i == 1 ? "\(base).zip" : "\(base) \(i).zip"
            let u = dir.appendingPathComponent(name)
            if !reserved.contains(u.path) && !FileManager.default.fileExists(atPath: u.path) {
                reserved.insert(u.path); return u
            }
            i += 1
        }
    }

    @objc func compressSelected() {
        // Carbon events are global; don't accidentally compress a stale Finder
        // selection while Cmd+L is used in another app.
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else { return }
        let filePaths = getFinderSelection()
        guard !filePaths.isEmpty else { return }
        let archiveExtensions: Set<String> = ["zip","gz","tar","rar","7z","bz2","xz","tgz"]
        guard !filePaths.allSatisfy({ archiveExtensions.contains(URL(fileURLWithPath:$0).pathExtension.lowercased()) }) else { return }
        let first = URL(fileURLWithPath: filePaths[0])
        let dir = first.deletingLastPathComponent()
        let base = filePaths.count == 1 ? first.deletingPathExtension().lastPathComponent : "Archive"
        let target = reserveName(dir: dir, base: base)
        let tmp = dir.appendingPathComponent(".Squish-\(UUID().uuidString).tmp")
        let task = CompressionTask(archiveName:target.lastPathComponent)
        ProgressPanelManager.shared.addTask(task)
        let workers = Int32(UserDefaults.standard.integer(forKey: "workerCount"))
        let fast = UserDefaults.standard.object(forKey: "fastCompression") as? Bool ?? true
        jobs.async {
            let finish: (String, Bool, String) -> Void = { status, success, name in
                DispatchQueue.main.async {
                    self.reserved.remove(target.path)
                    task.statusText = status
                    task.isCompleted = success
                    task.isFinished = true
                    if success {
                        task.progress = 1
                        self.notify(title: "Squish ✓", body: name)
                    } else if !task.isCancelled {
                        self.notify(title: "Squish", body: status)
                    }
                    ProgressPanelManager.shared.removeTask(task, after: success ? 2 : 3)
                }
            }
            guard task.shouldContinue else { finish("Cancelled", false, ""); return }
            // Keep C strings alive until all native workers are joined.
            let strings = filePaths.map { strdup($0) }
            defer { strings.forEach { free($0) } }
            guard strings.allSatisfy({ $0 != nil }) else { finish("Out of memory", false, ""); return }
            let paths = strings.map { UnsafePointer<CChar>($0) }
            let observer = EngineObserver(task)
            let ctx = Unmanaged.passUnretained(observer).toOpaque()
            var error = [CChar](repeating: 0, count: 1024)
            let result = paths.withUnsafeBufferPointer { list in
                tmp.path.withCString { out in
                    sq_archive_adaptive(out, list.baseAddress, Int32(list.count), workers, fast ? 1 : 0,
                        { data, processed, total in
                            guard let data = data else { return 0 }
                            return Unmanaged<EngineObserver>.fromOpaque(data).takeUnretainedValue().update(processed,total)
                        }, { _ in ArchivePressure.shared.level }, ctx, nil, &error, error.count)
                }
            }
            guard result == 0 else {
                finish(result == 1 ? "Cancelled" : String(cString: error), false, ""); return
            }
            defer { try? FileManager.default.removeItem(at: tmp) }
            do {
                var final = target
                let published = try task.publish {
                    // Atomic no-clobber rename: no broken or partial ZIP appears.
                    var i = 2
                    while true {
                        let rc = tmp.path.withCString { from in final.path.withCString { to in renamex_np(from, to, UInt32(RENAME_EXCL)) } }
                        if rc == 0 { break }
                        let code = errno
                        guard code == EEXIST else {
                            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
                        }
                        final = dir.appendingPathComponent("\(base) \(i).zip"); i += 1
                    }
                }
                finish(published ? "Done!" : "Cancelled", published, final.lastPathComponent)
            } catch {
                finish("Could not save ZIP: \(error.localizedDescription)", false, "")
            }
        }
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsPane()))
            window.title = "Squish Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: - Finder Selection

    private func getFinderSelection() -> [String] {
        let source = """
        tell application "Finder"
            set sel to selection as alias list
            if (count of sel) is 0 then return {}
            set paths to {}
            repeat with f in sel
                set end of paths to POSIX path of f
            end repeat
            return paths
        end tell
        """
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return [] }
        let result = script.executeAndReturnError(&error)
        guard error == nil, result.numberOfItems > 0 else { return [] }

        var paths: [String] = []
        for i in 1...result.numberOfItems {
            if let path = result.atIndex(i)?.stringValue { paths.append(path) }
        }
        return paths
    }

    // MARK: - Notifications

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body  = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler handler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        handler([.banner, .sound])
    }

    // MARK: - FourCharCode

    private func fourCharCode(_ s: String) -> FourCharCode {
        var result: FourCharCode = 0
        for c in s.utf16.prefix(4) { result = (result << 8) + FourCharCode(c) }
        return result
    }
}
