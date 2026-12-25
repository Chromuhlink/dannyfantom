import Foundation

enum FanControlMode: String, Codable, CaseIterable, Identifiable {
    case auto
    case custom
    case sensorBased

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .custom: return "Custom"
        case .sensorBased: return "Sensor-based"
        }
    }
}

struct FanConfig: Codable, Equatable {
    var mode: FanControlMode = .auto
    var customRPM: Double = 2000
    var sensorKey: String = "@cpu_max"
    var minTemp: Double = 70
    var maxTemp: Double = 100
    var minRPM: Double = 1500
    var maxRPM: Double = 5300
}

struct AppSettings: Codable, Equatable {
    var useFahrenheit: Bool = false
    var pollInterval: Double = 2.0
    var launchAtLogin: Bool = false
    var restoreOnLaunch: Bool = true
    var resetOnQuit: Bool = true
    var menuBarShowTemp: Bool = true
    var menuBarShowFans: Bool = true
    var showAllSensors: Bool = false
}

struct PersistedState: Codable {
    var configs: [String: FanConfig] = [:]
    var settings: AppSettings = AppSettings()
}

struct FanInfo: Identifiable, Equatable {
    let id: Int
    var name: String
    var currentRPM: Double
    var minRPM: Double
    var maxRPM: Double
    var targetRPM: Double
    var modeByte: UInt8

    var isForced: Bool { modeByte != 0 }
}

enum SensorCategory: String, Codable {
    case cpu = "CPU"
    case gpu = "GPU"
    case memory = "Memory"
    case airflow = "Airflow"
    case storage = "Storage"
    case battery = "Battery"
    case wireless = "Wireless"
    case computed = "Computed"
    case other = "Other"
}

struct SensorDef: Identifiable, Equatable {
    var id: String { key }
    let key: String
    let name: String
    let category: SensorCategory
    let order: Int
    let curated: Bool
    let isPseudo: Bool
}

struct SensorReading: Identifiable, Equatable {
    var id: String { key }
    let key: String
    let name: String
    let category: SensorCategory
    let order: Int
    let curated: Bool
    let isPseudo: Bool
    var value: Double?
}

struct HistorySample: Identifiable {
    let id = UUID()
    let date: Date
    let temps: [String: Double]
    let fans: [Double]
}
