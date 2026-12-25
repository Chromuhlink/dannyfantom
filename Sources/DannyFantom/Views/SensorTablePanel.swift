import SwiftUI

struct SensorTablePanel: View {
    @ObservedObject var state: AppState
    @Binding var searchText: String
    @Binding var selectedSensorKey: String?

    private var filteredRows: [SensorReading] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return state.sensors.filter { row in
            let used = !state.usedByFan(row.key).isEmpty
            let visible = row.curated || row.isPseudo || used || state.settings.showAllSensors
            guard visible else { return false }
            if query.isEmpty { return true }
            return row.name.lowercased().contains(query) ||
                row.key.lowercased().contains(query) ||
                row.category.rawValue.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Table(filteredRows, selection: $selectedSensorKey) {
                TableColumn("Sensor") { row in
                    sensorCell(row)
                }
                TableColumn("Key") { row in
                    Text(row.key)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .width(min: 52, ideal: 60, max: 72)

                TableColumn("Value") { row in
                    Text(state.formatTemp(row.value))
                        .font(.system(.callout, design: .monospaced))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 78, ideal: 92, max: 110)

                TableColumn("Used by") { row in
                    Text(state.usedByFan(row.key).joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .width(min: 70, ideal: 110, max: 160)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "thermometer.medium").foregroundStyle(.secondary)
            Text("Temperature Sensors").font(.headline)
            Text("\(filteredRows.count) shown · \(state.sensors.count) total")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Toggle("Show all SMC sensors", isOn: $state.settings.showAllSensors)
                .toggleStyle(.checkbox)
                .font(.caption)
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search sensors", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.caption)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.06)))
            .frame(width: 200)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
    }

    private func sensorCell(_ row: SensorReading) -> some View {
        HStack(spacing: 6) {
            Image(systemName: row.category.iconName)
                .font(.caption)
                .foregroundStyle(row.category.tint)
                .frame(width: 15)
            Text(row.name)
                .lineLimit(1)
            if row.isPseudo {
                Text("computed")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
            }
        }
    }
}
