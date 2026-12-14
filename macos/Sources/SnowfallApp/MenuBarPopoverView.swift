import SwiftUI
import SnowfallCore

@MainActor
public final class SnowfallViewModel: ObservableObject {
    @Published public var config: SnowfallConfig {
        didSet {
            SnowfallConfigStore.save(config)
            onConfigChanged?(config)
        }
    }
    @Published public var rendererName: String = "Metal GPU"
    @Published public var activeFlakeCount: Int = 0
    @Published public var activeIcicleCount: Int = 0
    @Published public var activeSnowmanCount: Int = 0
    @Published public var isPausedForFullscreen: Bool = false
    @Published public var launchAtLogin: Bool = false
    @Published public var canToggleLaunchAtLogin: Bool = false

    public var onConfigChanged: ((SnowfallConfig) -> Void)?
    public var onSpawnSnowman: (() -> Void)?
    public var onClearSnow: (() -> Void)?
    public var onToggleLaunchAtLogin: ((Bool) -> Void)?
    public var onQuit: (() -> Void)?

    public init(config: SnowfallConfig = SnowfallConfigStore.load()) {
        self.config = config
    }

    public func selectPreset(_ preset: SnowPreset) {
        var next = config
        next.applyPreset(preset)
        config = next
    }

    public func markCustomIfEdited() {
        if config.preset != .custom {
            config.preset = .custom
        }
    }
}

public struct MenuBarPopoverView: View {
    @ObservedObject var viewModel: SnowfallViewModel

    public init(viewModel: SnowfallViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            Divider().opacity(0.35)
            presetAndActionsSection
            Divider().opacity(0.35)
            physicsSlidersSection
            Divider().opacity(0.35)
            togglesSection
            Divider().opacity(0.35)
            footerSection
        }
        .padding(14)
        .frame(width: 332)
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.cyan.opacity(0.35), Color.blue.opacity(0.22)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 34, height: 34)
                Image(systemName: "snowflake")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Snowfall")
                    .font(.system(size: 14, weight: .semibold))
                Text(statusText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Toggle("", isOn: $viewModel.config.isRunning)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
        }
    }

    private var statusText: String {
        if !viewModel.config.isRunning {
            return "Paused"
        }
        if viewModel.isPausedForFullscreen {
            return "Paused (Fullscreen app)"
        }
        return "\(viewModel.config.preset.rawValue) • \(viewModel.activeFlakeCount) flakes"
    }

    private var presetAndActionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach([SnowPreset.lightFlurry, .cozyWinter, .blizzard], id: \.self) { preset in
                    let isSelected = viewModel.config.preset == preset
                    Button {
                        viewModel.selectPreset(preset)
                    } label: {
                        Text(shortPresetLabel(preset))
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(isSelected ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.06))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(isSelected ? Color.accentColor.opacity(0.8) : Color.clear, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                Button {
                    viewModel.onSpawnSnowman?()
                } label: {
                    Label("Roll Snowman", systemImage: "figure.stand")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.bordered)
                .disabled(!viewModel.config.isRunning || !viewModel.config.snowmenEnabled)

                Button {
                    viewModel.onClearSnow?()
                } label: {
                    Label("Clear Snow", systemImage: "snow")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func shortPresetLabel(_ preset: SnowPreset) -> String {
        switch preset {
        case .lightFlurry: return "Flurry"
        case .cozyWinter: return "Cozy"
        case .blizzard: return "Blizzard"
        case .custom: return "Custom"
        }
    }

    private var physicsSlidersSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            sliderRow(
                title: "Intensity",
                valueText: "\(Int((viewModel.config.intensity * 100).rounded()))%",
                value: Binding(
                    get: { Double(viewModel.config.intensity) },
                    set: { viewModel.config.intensity = Float($0); viewModel.markCustomIfEdited() }
                ),
                range: 0.1...1.0
            )
            sliderRow(
                title: "Flake Size",
                valueText: String(format: "%.1fx", viewModel.config.flakeSize),
                value: Binding(
                    get: { Double(viewModel.config.flakeSize) },
                    set: { viewModel.config.flakeSize = Float($0); viewModel.markCustomIfEdited() }
                ),
                range: 0.5...1.8
            )
            sliderRow(
                title: "Fall Speed",
                valueText: String(format: "%.1fx", viewModel.config.fallSpeed),
                value: Binding(
                    get: { Double(viewModel.config.fallSpeed) },
                    set: { viewModel.config.fallSpeed = Float($0); viewModel.markCustomIfEdited() }
                ),
                range: 0.4...2.0
            )
            sliderRow(
                title: "Wind",
                valueText: windLabel(viewModel.config.windStrength),
                value: Binding(
                    get: { Double(viewModel.config.windStrength) },
                    set: { viewModel.config.windStrength = Float($0); viewModel.markCustomIfEdited() }
                ),
                range: -1.0...1.0
            )
            sliderRow(
                title: "Drift Depth",
                valueText: "\(Int(viewModel.config.maxAccumulationHeight.rounded())) pt",
                value: Binding(
                    get: { Double(viewModel.config.maxAccumulationHeight) },
                    set: { viewModel.config.maxAccumulationHeight = Float($0); viewModel.markCustomIfEdited() }
                ),
                range: 8.0...28.0
            )
        }
    }

    private func windLabel(_ w: Float) -> String {
        if abs(w) < 0.05 { return "Calm" }
        let pct = Int((abs(w) * 100).rounded())
        return w < 0 ? "← \(pct)%" : "\(pct)% →"
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11.5))
                .frame(width: 70, alignment: .leading)
            Slider(value: value, in: range)
                .controlSize(.small)
            Text(valueText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 46, alignment: .trailing)
        }
    }

    private var togglesSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 12) {
                toggleItem("Windows", isOn: $viewModel.config.accumulateOnWindows)
                toggleItem("Dock & Floor", isOn: $viewModel.config.accumulateOnDock)
            }
            HStack(spacing: 12) {
                toggleItem("Icicles", isOn: $viewModel.config.iciclesEnabled)
                toggleItem("Snowmen", isOn: $viewModel.config.snowmenEnabled)
            }
            HStack(spacing: 12) {
                toggleItem("Cursor Push", isOn: $viewModel.config.cursorInteractionEnabled)
                toggleItem("Menu Frost", isOn: $viewModel.config.accumulateOnMenuBar)
            }
            HStack(spacing: 12) {
                toggleItem("All Displays", isOn: $viewModel.config.multiMonitorEnabled)
                toggleItem("Fullscreen Pause", isOn: $viewModel.config.pauseOnFullscreen)
            }
            HStack(spacing: 12) {
                toggleItem("Battery Saver", isOn: $viewModel.config.batterySaverEnabled)
                Toggle("Launch at Login", isOn: Binding(
                    get: { viewModel.launchAtLogin },
                    set: { viewModel.onToggleLaunchAtLogin?($0) }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(!viewModel.canToggleLaunchAtLogin)
            }
        }
    }

    private func toggleItem(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .toggleStyle(.checkbox)
            .font(.system(size: 11.5))
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footerSection: some View {
        HStack {
            Text("\(viewModel.rendererName) • \(viewModel.activeIcicleCount) icicles • \(viewModel.activeSnowmanCount) snowmen")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Quit") {
                viewModel.onQuit?()
            }
            .buttonStyle(.link)
            .font(.system(size: 11.5, weight: .medium))
        }
    }
}
