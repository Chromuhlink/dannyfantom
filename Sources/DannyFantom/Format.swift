import Foundation

func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buffer = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
    return String(cString: buffer)
}

func clampValue(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
    if upper < lower { return lower }
    return min(max(value, lower), upper)
}

/// Linear fan curve used by sensor-based mode (also mirrored in the UI).
func fanCurveTarget(temp: Double, minTemp: Double, maxTemp: Double,
                    minRPM: Double, maxRPM: Double,
                    fanMin: Double, fanMax: Double) -> Double {
    let loRPM = min(minRPM, maxRPM)
    let hiRPM = max(minRPM, maxRPM)
    let t0 = minTemp
    let t1 = max(maxTemp, minTemp + 0.1)
    let raw: Double
    if temp <= t0 {
        raw = loRPM
    } else if temp >= t1 {
        raw = hiRPM
    } else {
        let fraction = (temp - t0) / (t1 - t0)
        raw = loRPM + fraction * (hiRPM - loRPM)
    }
    return clampValue(raw, fanMin, max(fanMax, fanMin))
}
