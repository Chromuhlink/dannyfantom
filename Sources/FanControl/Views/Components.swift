import SwiftUI

struct RPMBar: View {
    let current: Double
    let minRPM: Double
    let maxRPM: Double
    let forced: Bool

    private var color: Color { forced ? .orange : .accentColor }

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { geo in
                let span = max(maxRPM - minRPM, 1)
                let fraction = min(max((current - minRPM) / span, 0), 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(LinearGradient(colors: [color.opacity(0.55), color],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, geo.size.width * fraction))
                }
            }
            .frame(height: 9)
            HStack {
                Text("\(Int(minRPM.rounded()))")
                Spacer()
                Text("\(Int(maxRPM.rounded()))")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

struct BannerView: View {
    let icon: String
    let tint: Color
    let title: String
    let message: String
    var buttonTitle: String? = nil
    var isWorking: Bool = false
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if isWorking {
                ProgressView().controlSize(.small)
            }
            if let buttonTitle = buttonTitle, let action = action {
                Button(buttonTitle, action: action)
                    .controlSize(.small)
                    .disabled(isWorking)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(tint.opacity(0.25), lineWidth: 1))
    }
}

extension SensorCategory {
    var iconName: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "cube.fill"
        case .memory: return "memorychip"
        case .airflow: return "wind"
        case .storage: return "internaldrive"
        case .battery: return "battery.100"
        case .wireless: return "wifi"
        case .computed: return "flame.fill"
        case .other: return "thermometer.medium"
        }
    }

    var tint: Color {
        switch self {
        case .cpu: return .orange
        case .gpu: return .purple
        case .memory: return .blue
        case .airflow: return .teal
        case .storage: return .indigo
        case .battery: return .green
        case .wireless: return .blue
        case .computed: return .red
        case .other: return .secondary
        }
    }
}
