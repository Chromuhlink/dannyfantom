import SwiftUI
import Charts

struct HistoryChartsView: View {
    @ObservedObject var state: AppState
    let focusKey: String

    private struct Series: Identifiable {
        let id: String
        let name: String
        let color: Color
    }

    private var temperatureSeries: [Series] {
        var series: [Series] = [
            Series(id: "@hottest", name: "Hottest", color: .red),
            Series(id: "@cpu_max", name: "CPU max", color: .orange),
            Series(id: "@gpu_max", name: "GPU max", color: .purple),
        ]
        if !["@hottest", "@cpu_max", "@gpu_max"].contains(focusKey) {
            let name = SensorCatalog.name(for: focusKey)
            series.append(Series(id: focusKey, name: name == focusKey ? focusKey : name, color: .teal))
        }
        return series
    }

    private let fanColors: [Color] = [.blue, .teal, .indigo, .cyan]

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            chartCard(title: "Temperature history", subtitle: state.temperatureUnitLabel) {
                temperatureChart
            }
            chartCard(title: "Fan speed history", subtitle: "RPM") {
                fanChart
            }
            .frame(width: 400)
        }
    }

    private func chartCard<Content: View>(title: String, subtitle: String,
                                          @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle).font(.caption2).foregroundStyle(.secondary)
                Spacer()
            }
            content().frame(height: 132)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.primary.opacity(0.04))
            .overlay(Text("Collecting samples…").font(.caption).foregroundStyle(.secondary))
    }

    @ViewBuilder
    private var temperatureChart: some View {
        if state.history.isEmpty {
            placeholder
        } else {
            let series = temperatureSeries
            let names = series.map { $0.name }
            let colors = series.map { $0.color }
            Chart {
                ForEach(state.history) { sample in
                    ForEach(series) { item in
                        if let celsius = sample.temps[item.id] {
                            LineMark(x: .value("Time", sample.date),
                                     y: .value("Temperature", state.displayTemp(celsius)))
                                .foregroundStyle(by: .value("Series", item.name))
                                .lineStyle(StrokeStyle(lineWidth: item.id == focusKey ? 2.2 : 1.5))
                                .interpolationMethod(.linear)
                        }
                    }
                }
            }
            .chartForegroundStyleScale(domain: names, range: colors)
            .chartLegend(position: .bottom, alignment: .leading, spacing: 4)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4))
            }
        }
    }

    @ViewBuilder
    private var fanChart: some View {
        if state.history.isEmpty || state.fans.isEmpty {
            placeholder
        } else {
            let fans = state.fans
            let names = fans.map { $0.name }
            let colors = fanColorsFor(count: fans.count)
            Chart {
                ForEach(state.history) { sample in
                    ForEach(Array(fans.enumerated()), id: \.element.id) { index, fan in
                        if index < sample.fans.count {
                            LineMark(x: .value("Time", sample.date),
                                     y: .value("RPM", sample.fans[index]))
                                .foregroundStyle(by: .value("Fan", fan.name))
                                .interpolationMethod(.linear)
                        }
                    }
                }
            }
            .chartForegroundStyleScale(domain: names, range: colors)
            .chartLegend(position: .bottom, alignment: .leading, spacing: 4)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4))
            }
        }
    }

    private func fanColorsFor(count: Int) -> [Color] {
        var colors: [Color] = []
        for index in 0..<max(count, 1) {
            colors.append(fanColors[index % fanColors.count])
        }
        return colors
    }
}
