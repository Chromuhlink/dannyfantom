import SwiftUI

struct PreferencesView: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("General") {
                    Picker("Temperature unit", selection: $state.settings.useFahrenheit) {
                        Text("Celsius (°C)").tag(false)
                        Text("Fahrenheit (°F)").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Picker("Refresh interval", selection: $state.settings.pollInterval) {
                        Text("1 second").tag(1.0)
                        Text("2 seconds").tag(2.0)
                        Text("3 seconds").tag(3.0)
                        Text("5 seconds").tag(5.0)
                    }
                    Toggle("Launch Danny Fantom at login",
                           isOn: Binding(get: { state.settings.launchAtLogin },
                                         set: { state.setLaunchAtLogin($0) }))
                    if let message = state.settingsMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section("Fan Control") {
                    Toggle("Restore saved fan settings on launch",
                           isOn: $state.settings.restoreOnLaunch)
                    Text("When off, fans always start in automatic mode and saved control modes are cleared at launch.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Toggle("Return fans to automatic when quitting",
                           isOn: $state.settings.resetOnQuit)
                    Text("Recommended. If off, fans keep their last forced speed after quitting.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section("Menu Bar") {
                    Toggle("Show hottest temperature", isOn: $state.settings.menuBarShowTemp)
                    Toggle("Show fan speed", isOn: $state.settings.menuBarShowFans)
                }

                Section("Privileged Helper") {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(state.helperReady ? Color.green
                                  : (state.helperInstalled ? Color.orange : Color.red))
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(state.helperReady ? "Running"
                                 : (state.helperInstalled ? "Installed but not responding" : "Not installed"))
                            if let version = state.helperVersion, state.helperReady {
                                Text("Version \(version) · /var/run/local.dannyfantom.sock")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if state.helperInstalling {
                            ProgressView().controlSize(.small)
                        }
                        Button(state.helperInstalled ? "Reinstall…" : "Install…") {
                            state.installHelper()
                        }
                        .disabled(state.helperInstalling)
                        Button("Uninstall…") {
                            state.uninstallHelper()
                        }
                        .disabled(state.helperInstalling || !state.helperInstalled)
                    }
                    if let message = state.helperMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section("About") {
                    Text("Danny Fantom 1.0.0 — local SMC fan and temperature control for Apple Silicon Macs.\nReads and writes the AppleSMC directly. Not affiliated with CrystalIDEA.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Done") { state.closePreferences() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 560, height: 650)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
