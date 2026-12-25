import SwiftUI

struct FanCard: View {
    @ObservedObject var state: AppState
    let fan: FanInfo

    private var cfg: FanConfig { state.config(for: fan.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            RPMBar(current: fan.currentRPM, minRPM: fan.minRPM, maxRPM: fan.maxRPM, forced: fan.isForced)

            Picker("Fan control mode",
                   selection: Binding(get: { state.config(for: fan.id).mode },
                                      set: { state.setMode($0, for: fan.id) })) {
                ForEach(FanControlMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(!state.smcAvailable)

            switch cfg.mode {
            case .auto:
                autoSection
            case .custom:
                customSection
            case .sensorBased:
                sensorSection
            }

            if let error = state.controlErrors[fan.id] {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if cfg.mode != .auto && !state.helperReady {
                Text(state.helperInstalling
                     ? "Saved — applying once the helper is installed…"
                     : "Saved — install the helper to apply this fan setting.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 300, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "fanblades.fill")
                        .foregroundStyle(fan.isForced ? Color.orange : Color.accentColor)
                    Text(fan.name).font(.headline)
                }
                HStack(spacing: 8) {
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(fan.isForced ? Color.orange : Color.secondary)
                        .lineLimit(1)
                    if cfg.mode != .auto || fan.isForced {
                        Button("Reset to Auto") { state.resetToAuto(fan.id) }
                            .buttonStyle(.plain)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .help("Return this fan to automatic control")
                    }
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(Int(fan.currentRPM.rounded()))")
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("RPM").font(.caption).foregroundStyle(.secondary)
                }
                Text("range \(Int(fan.minRPM.rounded()))–\(Int(fan.maxRPM.rounded()))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statusText: String {
        if fan.isForced {
            let target = "Forced to \(Int(fan.targetRPM.rounded())) RPM"
            return cfg.mode == .auto ? "\(target) (external)" : target
        }
        if cfg.mode == .auto {
            return "Automatic — controlled by macOS"
        }
        if let target = state.computedTarget(for: fan.id) {
            return "Waiting to apply \(Int(target.rounded())) RPM"
        }
        return "Waiting for sensor data"
    }

    // MARK: Sections

    private var autoSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("macOS controls this fan automatically using its own thermal model.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if fan.isForced {
                Label("Another controller currently has this fan forced.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 1)
    }

    private var speedRange: ClosedRange<Double> {
        let low = fan.minRPM
        let high = max(fan.maxRPM, low + 25)
        return low...high
    }

    private var customSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Fixed target speed").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(state.formatRPM(cfg.customRPM)) RPM")
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .monospacedDigit()
            }
            Slider(value: binding(\.customRPM), in: speedRange)
            HStack(spacing: 8) {
                Button("Min") { setCustomRPM(fan.minRPM) }
                    .buttonStyle(.bordered).controlSize(.mini)
                Button("Mid") { setCustomRPM((fan.minRPM + fan.maxRPM) / 2) }
                    .buttonStyle(.bordered).controlSize(.mini)
                Button("Max") { setCustomRPM(fan.maxRPM) }
                    .buttonStyle(.bordered).controlSize(.mini)
                Spacer()
            }
        }
    }

    private var sensorSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("Follow")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)
                Picker("Sensor", selection: binding(\.sensorKey)) {
                    Section("Computed") {
                        ForEach(SensorCatalog.pseudoDefs) { def in
                            Text(def.name).tag(def.key)
                        }
                    }
                    Section("Built-in sensors") {
                        ForEach(state.curatedSensorDefs) { def in
                            Text("\(def.name) (\(def.key))").tag(def.key)
                        }
                    }
                    Section("All SMC temperature sensors") {
                        ForEach(state.allRawSensorDefs) { def in
                            Text(def.key).tag(def.key)
                        }
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                GridRow {
                    tempCell(title: "Min temp", keyPath: \.minTemp)
                    tempCell(title: "Max temp", keyPath: \.maxTemp)
                }
                GridRow {
                    rpmCell(title: "Min RPM", keyPath: \.minRPM)
                    rpmCell(title: "Max RPM", keyPath: \.maxRPM)
                }
            }

            targetSummary
        }
    }

    private func tempCell(title: String, keyPath: WritableKeyPath<FanConfig, Double>) -> some View {
        let range: ClosedRange<Double> = state.settings.useFahrenheit ? 86...230 : 30...110
        let valueBinding = Binding<Double>(
            get: { state.displayTemp(state.config(for: fan.id)[keyPath: keyPath]) },
            set: { newValue in
                var config = state.config(for: fan.id)
                config[keyPath: keyPath] = state.celsius(fromDisplay: newValue.rounded())
                state.updateConfig(config, for: fan.id)
            }
        )
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(title).font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(state.formatTemp(state.config(for: fan.id)[keyPath: keyPath], decimals: 0))
                    .font(.caption2.monospacedDigit())
            }
            Slider(value: valueBinding, in: range)
        }
    }

    private func rpmCell(title: String, keyPath: WritableKeyPath<FanConfig, Double>) -> some View {
        let low = fan.minRPM
        let high = max(fan.maxRPM, low + 50)
        let valueBinding = Binding<Double>(
            get: { state.config(for: fan.id)[keyPath: keyPath] },
            set: { newValue in
                var config = state.config(for: fan.id)
                config[keyPath: keyPath] = (newValue / 25).rounded() * 25
                state.updateConfig(config, for: fan.id)
            }
        )
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(title).font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text("\(state.formatRPM(state.config(for: fan.id)[keyPath: keyPath])) RPM")
                    .font(.caption2.monospacedDigit())
            }
            Slider(value: valueBinding, in: low...high)
        }
    }

    @ViewBuilder
    private var targetSummary: some View {
        if let temp = state.sensorValue(for: cfg.sensorKey),
           let target = state.computedTarget(for: fan.id) {
            HStack(spacing: 6) {
                Image(systemName: "thermometer.medium")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("\(state.sensorName(for: cfg.sensorKey)): \(state.formatTemp(temp))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text("→ \(state.formatRPM(target)) RPM")
                    .font(.system(.caption, design: .rounded).weight(.semibold))
                    .monospacedDigit()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.accentColor.opacity(0.08)))
        } else {
            HStack {
                Text("Sensor unavailable: \(SensorCatalog.name(for: cfg.sensorKey))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    // MARK: Helpers

    private func binding<T>(_ keyPath: WritableKeyPath<FanConfig, T>) -> Binding<T> {
        Binding(
            get: { state.config(for: fan.id)[keyPath: keyPath] },
            set: { newValue in
                var config = state.config(for: fan.id)
                config[keyPath: keyPath] = newValue
                state.updateConfig(config, for: fan.id)
            }
        )
    }

    private func setCustomRPM(_ rpm: Double) {
        var config = state.config(for: fan.id)
        config.customRPM = rpm
        state.updateConfig(config, for: fan.id)
        state.applyNow(fan.id)
    }
}
