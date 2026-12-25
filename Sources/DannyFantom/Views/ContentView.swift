import SwiftUI

struct ContentView: View {
    @ObservedObject var state: AppState
    @State private var searchText = ""
    @State private var selectedSensorKey: String? = "@hottest"

    var body: some View {
        VStack(spacing: 0) {
            header
            banners
            topPane
            Divider()
            SensorTablePanel(state: state,
                             searchText: $searchText,
                             selectedSensorKey: $selectedSensorKey)
                .frame(maxHeight: .infinity)
        }
        .frame(minWidth: 1020, minHeight: 800)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "fanblades.fill")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Danny Fantom").font(.title2.weight(.semibold))
                Text(state.hardwareSubtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            helperPill
            Button {
                state.openPreferences()
            } label: {
                Image(systemName: "gearshape.fill").font(.system(size: 15))
            }
            .buttonStyle(.borderless)
            .help("Preferences")
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private var helperPill: some View {
        HStack(spacing: 6) {
            if state.helperInstalling {
                ProgressView().controlSize(.small)
            } else {
                Circle()
                    .fill(state.helperReady ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
            }
            Text(helperPillText)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    private var helperPillText: String {
        if state.helperInstalling { return "Installing helper…" }
        if state.helperReady { return "Helper running" }
        return state.helperInstalled ? "Helper offline" : "Helper not installed"
    }

    // MARK: Banners

    @ViewBuilder
    private var banners: some View {
        let hasContent = !state.smcAvailable || state.helperInstalling || !state.helperReady ||
            state.helperMessage != nil || state.mfcRunning
        if hasContent {
            VStack(spacing: 8) {
                if !state.smcAvailable {
                    BannerView(icon: "xmark.octagon.fill", tint: .red,
                               title: "AppleSMC is not available",
                               message: "Danny Fantom could not connect to the AppleSMC service on this Mac.")
                }
                if state.helperInstalling {
                    BannerView(icon: "wrench.and.screwdriver.fill", tint: .blue,
                               title: "Installing helper…",
                               message: "Enter your administrator password in the macOS dialog to allow fan control.",
                               isWorking: true)
                } else if !state.helperReady {
                    BannerView(icon: "wrench.and.screwdriver.fill", tint: .orange,
                               title: state.helperInstalled ? "Fan control helper is not responding" : "Fan control helper not installed yet",
                               message: state.helperMessage ?? (state.helperInstalled
                                   ? "The background helper is installed but not reachable. Try reinstalling it."
                                   : "Monitoring works right now. Install a one-time helper to set fan speeds and curves."),
                               buttonTitle: state.helperInstalled ? "Reinstall Helper…" : "Install Helper…",
                               action: { state.installHelper() })
                } else if let message = state.helperMessage {
                    BannerView(icon: "exclamationmark.triangle.fill", tint: .orange,
                               title: "Helper message", message: message)
                }
                if state.mfcRunning {
                    BannerView(icon: "exclamationmark.triangle.fill", tint: .yellow,
                               title: "Macs Fan Control is also running",
                               message: "Two fan controllers can fight over the same fan. Quit Macs Fan Control if you want this app to be in charge.",
                               buttonTitle: "Quit Macs Fan Control",
                               action: { state.quitMacsFanControl() })
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
        }
    }

    // MARK: Top pane

    private var topPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            fanGrid
            HistoryChartsView(state: state, focusKey: selectedSensorKey ?? "@hottest")
        }
        .padding(.horizontal, 20)
        .padding(.top, 2)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private var fanGrid: some View {
        if state.fans.isEmpty {
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(state.smcAvailable ? "Reading fans…" : "No SMC connection")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 170)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor)))
        } else {
            let columns = [
                GridItem(.flexible(minimum: 400), spacing: 16, alignment: .top),
                GridItem(.flexible(minimum: 400), spacing: 16, alignment: .top),
            ]
            LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                ForEach(state.fans) { fan in
                    FanCard(state: state, fan: fan)
                }
            }
        }
    }
}
