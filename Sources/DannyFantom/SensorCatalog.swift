import Foundation

/// Sensor key catalog for this machine (Apple M1 Max, MacBookPro18,2).
///
/// The CPU / GPU / memory sensor keys follow the publicly documented
/// Apple Silicon SMC key layout (M1 generation), cross-checked against the
/// keys actually present on this Mac. Everything else is still available
/// under "Show all SMC sensors".
enum SensorCatalog {

    static let cpuKeys: [String] = [
        "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b",
        "Tp09", "Tp0T",
    ]

    static let gpuKeys: [String] = ["Tg05", "Tg0D", "Tg0L", "Tg0T"]

    static let pseudoDefs: [SensorDef] = [
        SensorDef(key: "@hottest", name: "Hottest sensor", category: .computed,
                  order: 0, curated: true, isPseudo: true),
        SensorDef(key: "@cpu_max", name: "CPU (hottest core)", category: .cpu,
                  order: 1, curated: true, isPseudo: true),
        SensorDef(key: "@gpu_max", name: "GPU (hottest core)", category: .gpu,
                  order: 2, curated: true, isPseudo: true),
    ]

    struct Entry {
        let name: String
        let category: SensorCategory
        let order: Int
    }

    static let named: [String: Entry] = [
        // CPU — 8 performance cores, 2 efficiency cores
        "Tp01": Entry(name: "CPU performance core 1", category: .cpu, order: 10),
        "Tp05": Entry(name: "CPU performance core 2", category: .cpu, order: 11),
        "Tp0D": Entry(name: "CPU performance core 3", category: .cpu, order: 12),
        "Tp0H": Entry(name: "CPU performance core 4", category: .cpu, order: 13),
        "Tp0L": Entry(name: "CPU performance core 5", category: .cpu, order: 14),
        "Tp0P": Entry(name: "CPU performance core 6", category: .cpu, order: 15),
        "Tp0X": Entry(name: "CPU performance core 7", category: .cpu, order: 16),
        "Tp0b": Entry(name: "CPU performance core 8", category: .cpu, order: 17),
        "Tp09": Entry(name: "CPU efficiency core 1", category: .cpu, order: 18),
        "Tp0T": Entry(name: "CPU efficiency core 2", category: .cpu, order: 19),

        // GPU
        "Tg05": Entry(name: "GPU 1", category: .gpu, order: 20),
        "Tg0D": Entry(name: "GPU 2", category: .gpu, order: 21),
        "Tg0L": Entry(name: "GPU 3", category: .gpu, order: 22),
        "Tg0T": Entry(name: "GPU 4", category: .gpu, order: 23),

        // Memory
        "Tm02": Entry(name: "Memory 1", category: .memory, order: 24),
        "Tm06": Entry(name: "Memory 2", category: .memory, order: 25),
        "Tm08": Entry(name: "Memory 3", category: .memory, order: 26),
        "Tm09": Entry(name: "Memory 4", category: .memory, order: 27),

        // Airflow
        "TaLP": Entry(name: "Airflow left", category: .airflow, order: 28),
        "TaRF": Entry(name: "Airflow right", category: .airflow, order: 29),

        // Storage
        "TH0x": Entry(name: "NAND (SSD)", category: .storage, order: 30),

        // Battery
        "TB0T": Entry(name: "Battery", category: .battery, order: 31),
        "TB1T": Entry(name: "Battery 1", category: .battery, order: 32),
        "TB2T": Entry(name: "Battery 2", category: .battery, order: 33),

        // Wireless
        "TW0P": Entry(name: "Wi-Fi / Airport", category: .wireless, order: 34),
    ]

    static func name(for key: String) -> String {
        if let pseudo = pseudoDefs.first(where: { $0.key == key }) {
            return pseudo.name
        }
        if let entry = named[key] {
            return entry.name
        }
        return key
    }
}
