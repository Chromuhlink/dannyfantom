import Foundation
import AppKit
import Combine

/// Central app state: SMC polling, sensor catalog, fan control loop,
/// helper installation / IPC and persistence.
final class AppState: ObservableObject {

    // MARK: Published UI state

    @Published var fans: [FanInfo] = []
    @Published var sensors: [SensorReading] = []

    @Published var configs: [String: FanConfig] = [:] {
        didSet {
            if !loadInProgress && configs != oldValue {
                saveState()
            }
        }
    }

    @Published var settings = AppSettings() {
        didSet {
            guard !loadInProgress, settings != oldValue else { return }
            saveState()
            if settings.pollInterval != oldValue.pollInterval {
                timerInterval = settings.pollInterval
                startTimer()
            }
            onSnapshotUpdate?()
        }
    }

    @Published var helperReady = false
    @Published var helperInstalled = false
    @Published var helperInstalling = false
    @Published var helperVersion: String?
    @Published var helperMessage: String?
    @Published var settingsMessage: String?

    @Published var controlErrors: [Int: String] = [:]
    @Published var mfcRunning = false
    @Published var smcAvailable = true
    @Published var history: [HistorySample] = []
    @Published var hottestTemp: Double?
    @Published var lastUpdated: Date?

    // MARK: Callbacks (wired by AppDelegate)

    var onSnapshotUpdate: (() -> Void)?
    var openPreferencesHandler: (() -> Void)?
    var closePreferencesHandler: (() -> Void)?

    // MARK: Private state

    private static let stateKey = "dannyfantom.state.v1"

    private var smc: SMCClient?
    private var timer: Timer?
    private var timerInterval: Double = 2.0
    private var loadInProgress = true
    private var didChangeStateDuringLoad = false

    private var rawDefs: [SensorDef] = []
    private var rawTempKeys: [String] = []
    private var values: [String: Double] = [:]
    private var lastRequested: [Int: Double] = [:]
    private var pendingWrites: Set<Int> = []
    private var queuedTargets: [Int: Double] = [:]
    private var applyWorkItems: [Int: DispatchWorkItem] = [:]
    private var refreshAfterApplyWorkItem: DispatchWorkItem?

    private let helperQueue = DispatchQueue(label: "local.dannyfantom.helper-queue", qos: .userInitiated)
    private var helperCheckInFlight = false
    private var lastHelperCheck = Date.distantPast

    // MARK: Init

    init() {
        loadState()
        smc = SMCClient()
        if smc == nil {
            smcAvailable = false
        }
        helperInstalled = HelperInstaller.helperBinaryInstalled
        hardwareSubtitle = Self.makeHardwareSubtitle()
        discoverSensors()

        // Reconcile launch-at-login state with the LaunchAgent file on disk.
        let loginEnabled = LoginItem.isEnabled
        if settings.launchAtLogin != loginEnabled {
            settings.launchAtLogin = loginEnabled
        }

        loadInProgress = false
        if didChangeStateDuringLoad {
            saveState()
        }
        startTimer()
        updateMFCRunning()
        refresh()
        checkHelperAsync(force: true)
    }

    private(set) var hardwareSubtitle: String = ""

    private static func makeHardwareSubtitle() -> String {
        let brand = sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let model = sysctlString("hw.model") ?? ""
        return model.isEmpty ? brand : "\(brand) · \(model)"
    }

    // MARK: Persistence

    private func loadState() {
        var data = UserDefaults.standard.data(forKey: Self.stateKey)
        if data == nil,
           let legacy = UserDefaults.standard.persistentDomain(forName: "local.fancontrol"),
           let legacyData = legacy["local.fancontrol.state.v1"] as? Data {
            // One-time migration from the earlier "Fan Control Local" build.
            data = legacyData
            didChangeStateDuringLoad = true
        }
        guard let data = data,
              let decoded = try? JSONDecoder().decode(PersistedState.self, from: data) else {
            return
        }
        var loadedSettings = decoded.settings
        loadedSettings.pollInterval = min(max(loadedSettings.pollInterval, 1.0), 5.0)
        settings = loadedSettings
        configs = decoded.configs
        timerInterval = loadedSettings.pollInterval
        if !loadedSettings.restoreOnLaunch {
            var changed = false
            var resetConfigs = configs
            for (key, var config) in resetConfigs where config.mode != .auto {
                config.mode = .auto
                resetConfigs[key] = config
                changed = true
            }
            if changed {
                configs = resetConfigs
                didChangeStateDuringLoad = true
            }
        }
    }

    private func saveState() {
        guard !loadInProgress else { return }
        let persisted = PersistedState(configs: configs, settings: settings)
        if let data = try? JSONEncoder().encode(persisted) {
            UserDefaults.standard.set(data, forKey: Self.stateKey)
        }
    }

    // MARK: Timer / polling

    private func startTimer() {
        timer?.invalidate()
        let interval = max(1.0, min(timerInterval, 5.0))
        let newTimer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func tick() {
        refresh()
        if Date().timeIntervalSince(lastHelperCheck) > 2.0 {
            checkHelperAsync()
        }
        updateMFCRunning()
    }

    // MARK: Sensor discovery

    private func discoverSensors() {
        guard let smc = smc else {
            rawDefs = []
            rawTempKeys = []
            sensors = SensorCatalog.pseudoDefs.map(Self.reading(from:))
            return
        }
        let keys = smc.listKeys()
        var defs: [SensorDef] = []
        for key in keys where key.hasPrefix("T") {
            guard let raw = smc.read(key), raw.type == "flt", raw.bytes.count == 4 else {
                continue
            }
            if let entry = SensorCatalog.named[key] {
                defs.append(SensorDef(key: key, name: entry.name, category: entry.category,
                                      order: entry.order, curated: true, isPseudo: false))
            } else {
                defs.append(SensorDef(key: key, name: "SMC \(key)", category: .other,
                                      order: 10_000, curated: false, isPseudo: false))
            }
        }
        defs.sort { a, b in
            if a.curated != b.curated { return a.curated && !b.curated }
            if a.curated && b.curated { return a.order < b.order }
            return a.key < b.key
        }
        rawDefs = defs
        rawTempKeys = defs.map { $0.key }
        var rows = SensorCatalog.pseudoDefs.map(Self.reading(from:))
        rows.append(contentsOf: defs.map(Self.reading(from:)))
        sensors = rows
    }

    private static func reading(from def: SensorDef) -> SensorReading {
        SensorReading(key: def.key, name: def.name, category: def.category,
                      order: def.order, curated: def.curated, isPseudo: def.isPseudo, value: nil)
    }

    // MARK: Refresh

    func refresh() {
        guard let smc = smc else { return }

        // Fans
        let storedCount = fans.count
        let count = max(0, min(10, Int(smc.readDouble("FNum") ?? Double(storedCount))))
        var newFans: [FanInfo] = []
        newFans.reserveCapacity(count)
        for i in 0..<count {
            let ac = smc.readDouble("F\(i)Ac") ?? 0
            let mn = smc.readDouble("F\(i)Mn") ?? 0
            let mx = smc.readDouble("F\(i)Mx") ?? 0
            let tg = smc.readDouble("F\(i)Tg") ?? 0
            let md = UInt8(clamping: Int(smc.readDouble("F\(i)Md") ?? 0))
            newFans.append(FanInfo(id: i,
                                   name: Self.fanName(index: i, count: count),
                                   currentRPM: ac,
                                   minRPM: mn,
                                   maxRPM: mx,
                                   targetRPM: tg,
                                   modeByte: md))
        }

        // Temperature sensors (all flt T keys; ~250 reads, well under 15 ms)
        var newValues: [String: Double] = [:]
        newValues.reserveCapacity(rawTempKeys.count + 3)
        for key in rawTempKeys {
            if let value = smc.readDouble(key) {
                newValues[key] = value
            }
        }

        let cpuValues = SensorCatalog.cpuKeys.compactMap { newValues[$0] }
        let gpuValues = SensorCatalog.gpuKeys.compactMap { newValues[$0] }
        if let maxCPU = cpuValues.max() {
            newValues["@cpu_max"] = maxCPU
        }
        if let maxGPU = gpuValues.max() {
            newValues["@gpu_max"] = maxGPU
        }
        let plausible = newValues.filter { key, value in
            key.hasPrefix("T") && !key.hasPrefix("Tz") && value > -20 && value < 150
        }.map { $0.value }
        if let hottest = plausible.max() {
            newValues["@hottest"] = hottest
            hottestTemp = hottest
        } else {
            hottestTemp = nil
        }

        values = newValues
        fans = newFans
        lastUpdated = Date()
        sensors = buildSensorRows(from: newValues)
        ensureConfigs(for: newFans)

        // History (last 6 minutes at 2 s polling)
        var sampleTemps: [String: Double] = [:]
        for (key, value) in newValues where key.hasPrefix("@") || SensorCatalog.named[key] != nil {
            sampleTemps[key] = value
        }
        for (_, config) in configs where config.mode == .sensorBased {
            if let value = newValues[config.sensorKey] {
                sampleTemps[config.sensorKey] = value
            }
        }
        history.append(HistorySample(date: Date(), temps: sampleTemps, fans: newFans.map { $0.currentRPM }))
        if history.count > 180 {
            history.removeFirst(history.count - 180)
        }

        controlTick(fans: newFans)
        onSnapshotUpdate?()
    }

    private func buildSensorRows(from newValues: [String: Double]) -> [SensorReading] {
        var rows: [SensorReading] = []
        rows.reserveCapacity(rawDefs.count + SensorCatalog.pseudoDefs.count)
        for def in SensorCatalog.pseudoDefs {
            var reading = Self.reading(from: def)
            reading.value = newValues[def.key]
            rows.append(reading)
        }
        for def in rawDefs {
            var reading = Self.reading(from: def)
            reading.value = newValues[def.key]
            rows.append(reading)
        }
        return rows
    }

    private static func fanName(index: Int, count: Int) -> String {
        if count == 1 { return "Fan" }
        if count == 2 { return index == 0 ? "Left Fan" : "Right Fan" }
        return "Fan \(index + 1)"
    }

    // MARK: Config helpers

    func config(for fanIndex: Int) -> FanConfig {
        configs[String(fanIndex)] ?? FanConfig()
    }

    private func ensureConfigs(for fanList: [FanInfo]) {
        var updated = configs
        var changed = false
        for fan in fanList where updated[String(fan.id)] == nil {
            let mid = ((fan.minRPM + fan.maxRPM) / 2 / 50).rounded() * 50
            var config = FanConfig()
            config.customRPM = clampValue(mid, fan.minRPM, max(fan.maxRPM, fan.minRPM))
            config.minRPM = fan.minRPM
            config.maxRPM = fan.maxRPM
            updated[String(fan.id)] = config
            changed = true
        }
        if changed {
            configs = updated
        }
    }

    private func normalize(_ config: inout FanConfig, for fanIndex: Int) {
        let fan = fans.first(where: { $0.id == fanIndex })
        let low = fan?.minRPM ?? 0
        let high = max(fan?.maxRPM ?? 6000, low + 100)

        config.minTemp = clampValue(config.minTemp, 30, 110)
        config.maxTemp = clampValue(config.maxTemp, 30, 110)
        if config.maxTemp < config.minTemp + 2 {
            config.maxTemp = min(110, config.minTemp + 2)
            if config.maxTemp < config.minTemp + 2 {
                config.minTemp = config.maxTemp - 2
            }
        }

        config.minRPM = clampValue(config.minRPM, low, high)
        config.maxRPM = clampValue(config.maxRPM, low, high)
        if config.maxRPM < config.minRPM + 50 {
            config.maxRPM = min(high, config.minRPM + 50)
            if config.maxRPM < config.minRPM + 50 {
                config.minRPM = max(low, config.maxRPM - 50)
            }
        }
        config.customRPM = clampValue(config.customRPM, low, high)
        let roundedCustom = ((config.customRPM / 25).rounded() * 25)
        config.customRPM = clampValue(roundedCustom, low, high)
    }

    func updateConfig(_ newConfig: FanConfig, for fanIndex: Int) {
        var config = newConfig
        normalize(&config, for: fanIndex)
        let key = String(fanIndex)
        guard configs[key] != config else { return }
        configs[key] = config
        scheduleApply(fanIndex)
    }

    private func scheduleApply(_ fanIndex: Int) {
        applyWorkItems[fanIndex]?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.applyNow(fanIndex)
        }
        applyWorkItems[fanIndex] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: item)
    }

    // MARK: Control

    func computedTarget(for fanIndex: Int) -> Double? {
        guard let fan = fans.first(where: { $0.id == fanIndex }) else { return nil }
        let config = config(for: fanIndex)
        switch config.mode {
        case .auto:
            return nil
        case .custom:
            return clampValue(config.customRPM, fan.minRPM, max(fan.maxRPM, fan.minRPM))
        case .sensorBased:
            guard let temp = values[config.sensorKey] else { return nil }
            return fanCurveTarget(temp: temp,
                                  minTemp: config.minTemp,
                                  maxTemp: config.maxTemp,
                                  minRPM: config.minRPM,
                                  maxRPM: config.maxRPM,
                                  fanMin: fan.minRPM,
                                  fanMax: fan.maxRPM)
        }
    }

    func sensorValue(for key: String) -> Double? {
        values[key]
    }

    func setMode(_ mode: FanControlMode, for fanIndex: Int) {
        var config = config(for: fanIndex)
        if config.mode == mode {
            if mode == .auto {
                resetToAuto(fanIndex)
            }
            return
        }
        config.mode = mode
        if mode == .custom {
            if let fan = fans.first(where: { $0.id == fanIndex }) {
                let mid = ((fan.minRPM + fan.maxRPM) / 2 / 50).rounded() * 50
                if config.customRPM <= fan.minRPM || config.customRPM > fan.maxRPM {
                    config.customRPM = clampValue(mid, fan.minRPM, max(fan.maxRPM, fan.minRPM))
                }
            }
        }
        updateConfig(config, for: fanIndex)
        if mode == .auto {
            applyWorkItems[fanIndex]?.cancel()
            lastRequested[fanIndex] = nil
            queuedTargets[fanIndex] = nil
            controlErrors[fanIndex] = nil
            applyAuto(fanIndex)
        } else {
            applyNow(fanIndex)
        }
    }

    /// Explicitly return a fan to automatic, even if it is currently forced
    /// by some other controller while our saved mode is already auto.
    func resetToAuto(_ fanIndex: Int) {
        var config = config(for: fanIndex)
        config.mode = .auto
        updateConfig(config, for: fanIndex)
        applyWorkItems[fanIndex]?.cancel()
        lastRequested[fanIndex] = nil
        queuedTargets[fanIndex] = nil
        controlErrors[fanIndex] = nil
        applyAuto(fanIndex)
    }

    func applyNow(_ fanIndex: Int) {
        applyWorkItems[fanIndex]?.cancel()
        guard helperReady else { return }
        let config = config(for: fanIndex)
        guard config.mode != .auto else { return }
        guard let target = computedTarget(for: fanIndex) else { return }
        sendSetFan(fanIndex, target: target)
    }

    private func sendSetFan(_ fanIndex: Int, target: Double) {
        guard helperReady, config(for: fanIndex).mode != .auto else { return }
        if pendingWrites.contains(fanIndex) {
            queuedTargets[fanIndex] = target
            return
        }
        pendingWrites.insert(fanIndex)
        helperQueue.async { [weak self] in
            var applied: Double?
            var failure: String?
            do {
                applied = try HelperClient.setFan(fanIndex, rpm: target)
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.pendingWrites.remove(fanIndex)
                if let applied = applied {
                    self.lastRequested[fanIndex] = applied
                    self.controlErrors[fanIndex] = nil
                    self.scheduleRefreshAfterApply()
                } else {
                    self.controlErrors[fanIndex] = failure ?? "Failed to set fan speed"
                    self.checkHelperAsync()
                }
                if let queued = self.queuedTargets.removeValue(forKey: fanIndex) {
                    self.sendSetFan(fanIndex, target: queued)
                }
            }
        }
    }

    private func applyAuto(_ fanIndex: Int) {
        guard helperReady else {
            scheduleRefreshAfterApply()
            return
        }
        helperQueue.async { [weak self] in
            var failure: String?
            do {
                try HelperClient.autoFan(fanIndex)
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let failure = failure {
                    self.controlErrors[fanIndex] = failure
                    self.checkHelperAsync()
                } else {
                    self.controlErrors[fanIndex] = nil
                    self.scheduleRefreshAfterApply()
                }
            }
        }
    }

    private func controlTick(fans newFans: [FanInfo]) {
        guard helperReady else { return }
        for fan in newFans {
            let config = config(for: fan.id)
            guard config.mode != .auto else { continue }
            guard let target = computedTarget(for: fan.id) else { continue }
            let last = lastRequested[fan.id]
            let modeOK = fan.modeByte == 1
            let targetOK = abs(fan.targetRPM - target) < 5
            let lastOK = last != nil && abs(last! - target) < 5
            if !modeOK || !targetOK || !lastOK {
                sendSetFan(fan.id, target: target)
            }
        }
    }

    private func scheduleRefreshAfterApply() {
        refreshAfterApplyWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.refresh()
        }
        refreshAfterApplyWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    func resetAllToAuto() {
        var updated = configs
        for fan in fans {
            var config = config(for: fan.id)
            config.mode = .auto
            updated[String(fan.id)] = config
            applyWorkItems[fan.id]?.cancel()
            lastRequested[fan.id] = nil
            queuedTargets[fan.id] = nil
            controlErrors[fan.id] = nil
        }
        configs = updated

        guard helperReady, !fans.isEmpty else {
            scheduleRefreshAfterApply()
            return
        }
        let indices = fans.map { $0.id }
        helperQueue.async { [weak self] in
            var failure: String?
            for index in indices {
                do {
                    try HelperClient.autoFan(index)
                } catch {
                    if failure == nil { failure = error.localizedDescription }
                }
            }
            HelperClient.detach()
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let failure = failure {
                    self.helperMessage = failure
                }
                self.refresh()
            }
        }
    }

    func applyQuietPreset() {
        applyFixedPreset(useMaximum: false)
    }

    func applyMaxPreset() {
        applyFixedPreset(useMaximum: true)
    }

    private func applyFixedPreset(useMaximum: Bool) {
        var updated = configs
        for fan in fans {
            var config = config(for: fan.id)
            config.mode = .custom
            config.customRPM = useMaximum ? fan.maxRPM : fan.minRPM
            updated[String(fan.id)] = config
        }
        configs = updated
        for fan in fans {
            applyNow(fan.id)
        }
    }

    // MARK: Helper lifecycle

    func checkHelperAsync(force: Bool = false) {
        if helperCheckInFlight && !force { return }
        helperCheckInFlight = true
        lastHelperCheck = Date()
        helperQueue.async { [weak self] in
            let available = HelperClient.isAvailable()
            let version = available ? HelperClient.version() : nil
            let installed = HelperInstaller.helperBinaryInstalled
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.helperCheckInFlight = false
                let becameReady = !self.helperReady && available
                self.helperReady = available
                self.helperInstalled = installed
                if available {
                    self.helperVersion = version
                }
                if becameReady {
                    self.helperMessage = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                        self?.refresh()
                    }
                }
            }
        }
    }

    func installHelper() {
        guard !helperInstalling else { return }
        helperInstalling = true
        helperMessage = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var failure: String?
            do {
                try HelperInstaller.install()
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.helperInstalling = false
                if let failure = failure {
                    self.helperMessage = failure
                } else {
                    self.helperMessage = nil
                }
                self.checkHelperAsync(force: true)
            }
        }
    }

    func uninstallHelper() {
        let alert = NSAlert()
        alert.messageText = "Uninstall the fan control helper?"
        alert.informativeText = "All fans will be returned to automatic control and the background helper will be removed. Monitoring will continue to work, but fan control will stop."
        alert.addButton(withTitle: "Uninstall Helper")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard !helperInstalling else { return }
        helperInstalling = true
        helperMessage = nil

        let indices = fans.map { $0.id }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if HelperClient.isAvailable() {
                for index in indices {
                    try? HelperClient.autoFan(index)
                }
                HelperClient.detach()
            }
            var failure: String?
            do {
                try HelperInstaller.uninstall()
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.helperInstalling = false
                if let failure = failure {
                    self.helperMessage = failure
                }
                self.checkHelperAsync(force: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    self?.refresh()
                }
            }
        }
    }

    // MARK: Preferences helpers

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.setEnabled(enabled)
            settings.launchAtLogin = enabled
            settingsMessage = nil
        } catch {
            settings.launchAtLogin = LoginItem.isEnabled
            settingsMessage = "Could not update login item: \(error.localizedDescription)"
        }
    }

    func openPreferences() {
        openPreferencesHandler?()
    }

    func closePreferences() {
        closePreferencesHandler?()
    }

    // MARK: External apps

    private func updateMFCRunning() {
        let running = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.crystalidea.macsfancontrol"
        }
        if mfcRunning != running {
            mfcRunning = running
        }
    }

    /// Developer helper used only by the launch-time snapshot test.
    func applySnapshotPreviewConfigs() {
        var updated = configs
        for fan in fans {
            var config = config(for: fan.id)
            if fan.id == fans.first?.id {
                config.mode = .sensorBased
                config.sensorKey = "@cpu_max"
                config.minTemp = 55
                config.maxTemp = 95
                config.minRPM = fan.minRPM
                config.maxRPM = fan.maxRPM
            } else if fan.id == fans.dropFirst().first?.id {
                config.mode = .custom
                config.customRPM = ((fan.minRPM + fan.maxRPM) / 2 / 50).rounded() * 50
            } else {
                continue
            }
            updated[String(fan.id)] = config
        }
        configs = updated
        refresh()
    }

    /// Developer helper used by the end-to-end smoke test.
    func applySmokeConfig(fanIndex: Int) {
        guard let fan = fans.first(where: { $0.id == fanIndex }) else { return }
        var config = config(for: fanIndex)
        config.mode = .custom
        config.customRPM = min(max(fan.minRPM + 200, fan.minRPM), fan.maxRPM)
        updateConfig(config, for: fanIndex)
        applyNow(fanIndex)
    }

    func quitMacsFanControl() {
        for app in NSWorkspace.shared.runningApplications
        where app.bundleIdentifier == "com.crystalidea.macsfancontrol" {
            app.terminate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.updateMFCRunning()
        }
    }

    // MARK: Formatting

    func displayTemp(_ celsius: Double) -> Double {
        settings.useFahrenheit ? celsius * 9.0 / 5.0 + 32.0 : celsius
    }

    func celsius(fromDisplay value: Double) -> Double {
        settings.useFahrenheit ? (value - 32.0) * 5.0 / 9.0 : value
    }

    var temperatureUnitLabel: String {
        settings.useFahrenheit ? "°F" : "°C"
    }

    func formatTemp(_ celsius: Double?, decimals: Int = 1) -> String {
        guard let celsius = celsius else { return "—" }
        let value = displayTemp(celsius)
        return String(format: "%.\(decimals)f%@", value, temperatureUnitLabel)
    }

    func formatRPM(_ rpm: Double) -> String {
        "\(Int(rpm.rounded()))"
    }

    var hottestSensorName: String {
        guard let hottest = hottestTemp else { return "—" }
        for def in rawDefs where !def.key.hasPrefix("Tz") {
            if let value = values[def.key], value == hottest {
                return def.curated ? def.name : def.key
            }
        }
        return "—"
    }

    // MARK: Sensor lists for UI / pickers

    var curatedSensorDefs: [SensorDef] {
        rawDefs.filter { $0.curated }
    }

    var allRawSensorDefs: [SensorDef] {
        rawDefs.filter { !$0.curated }
    }

    func sensorName(for key: String) -> String {
        SensorCatalog.name(for: key)
    }

    func usedByFan(_ key: String) -> [String] {
        var names: [String] = []
        for fan in fans {
            let config = config(for: fan.id)
            if config.mode == .sensorBased && config.sensorKey == key {
                names.append(fan.name)
            }
        }
        return names
    }

    // MARK: Shutdown

    /// Called from applicationWillTerminate. Resets the fans we control to
    /// automatic (default) or leaves them as-is if the user disabled that.
    func shutdown() {
        timer?.invalidate()
        timer = nil
        applyWorkItems.values.forEach { $0.cancel() }
        refreshAfterApplyWorkItem?.cancel()

        guard helperReady else { return }
        var ours = Set<Int>()
        for fan in fans {
            if config(for: fan.id).mode != .auto || lastRequested[fan.id] != nil {
                ours.insert(fan.id)
            }
        }
        if settings.resetOnQuit {
            for index in ours.sorted() {
                try? HelperClient.autoFan(index)
            }
        }
        HelperClient.detach()
    }
}
