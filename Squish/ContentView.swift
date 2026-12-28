import SwiftUI
import ServiceManagement

struct SettingsPane: View {
    @AppStorage("workerCount") private var workers = 0
    @AppStorage("fastCompression") private var fast = true
    @AppStorage("launchAtLogin") private var login = true
    @State private var loginError: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Squish").font(.title2.bold())
                    Text("Version " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.3"))
                        .font(.subheadline).foregroundColor(.secondary)
                }
                Spacer()
            }
            Divider()
            Form {
                Picker("Compression:", selection: $fast) {
                    Text("Fast").tag(true)
                    Text("Balanced").tag(false)
                }
                Picker("CPU workers:", selection: $workers) {
                    Text("Auto").tag(0)
                    ForEach([1, 2, 4, 6, 8], id: \.self) { Text("\($0)").tag($0) }
                }
                Toggle("Launch at login", isOn: $login)
                    .disabled(!canManageLogin)
                    .onChange(of: login) { enabled in
                        if #available(macOS 13.0, *) {
                            do {
                                if enabled { try SMAppService.mainApp.register() }
                                else { try SMAppService.mainApp.unregister() }
                                loginError = nil
                            } catch { loginError = error.localizedDescription }
                        }
                    }
                HStack { Text("Shortcut:"); Text("⌘ L").font(.system(.body, design: .monospaced)).foregroundColor(.secondary) }
            }
            if let loginError = loginError { Text(loginError).font(.caption).foregroundColor(.secondary) }
            Text("Select items in Finder, then press ⌘L. Squish creates a ZIP alongside them. Auto balances CPU, file complexity and memory. Manual mode sets the maximum number of workers.")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Quit Squish") { NSApp.terminate(nil) } }
        }
        .padding(22)
        .frame(width: 400)
    }

    private var canManageLogin: Bool { if #available(macOS 13.0, *) { return true }; return false }
}
