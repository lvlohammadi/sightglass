import SightglassEngine
import SwiftUI

/// Rewind (DESIGN 15.2): play, pause and step through the last hour at ×30 or ×120.
/// Drives `RewindPlayhead.shared`, which panels and the Timeline observe.
struct RewindControl: View {
    @Bindable var model: RewindModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                // Playback controls keep their order right to left, as media controls do.
                HStack(spacing: 6) {
                    IconButton(symbol: "backward.frame.fill", label: String(localized: "Step back")) { Task { await model.step(-1) } }
                        .disabled(!canStep)
                    playButton
                    IconButton(symbol: "forward.frame.fill", label: String(localized: "Step forward")) { Task { await model.step(1) } }
                        .disabled(!canStep)
                }
                .environment(\.layoutDirection, .leftToRight)
                timeLabel
                Spacer(minLength: 8)
                Segmented(options: RewindModel.Speed.allCases.map { ($0, $0.label, true) },
                          selection: $model.speed, label: String(localized: "Replay speed"))
            }
            track
            content
        }
        // No card of its own: the panel footer or the Timeline header is its container.
        // Space plays and pauses, the arrow keys step one recorded frame (DESIGN 15.2), while
        // the control has keyboard focus (click it or tab to it).
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.space, .leftArrow, .rightArrow]) { press in
            guard let key = RewindModel.Key(press.key) else { return .ignored }
            Task { await model.handle(key) }
            return .handled
        }
        .onDisappear { model.stop() }
    }

    @FocusState private var focused: Bool

    private var canStep: Bool { model.phase == .paused || model.phase == .playing }

    /// No recorded hour (or it cannot be read): the play button is shown, quiet and disabled.
    private var nothingToPlay: Bool {
        switch model.phase {
        case .noHistory, .unavailable, .loading: true
        default: false
        }
    }

    private var playButton: some View {
        Button {
            focused = true
            if model.phase == .idle || model.phase == .noHistory {
                Task { await model.prepare(); model.play() }
            } else {
                model.togglePlay()
            }
        } label: {
            Image(systemName: model.phase == .playing ? "pause.fill" : "play.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(nothingToPlay ? Tokens.Palette.text3 : Tokens.Palette.onAccent)
                .frame(width: 30, height: 30)
                .background(nothingToPlay ? Tokens.Palette.card2 : Tokens.Palette.accent, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(nothingToPlay)
        .accessibilityLabel(model.phase == .playing ? "Pause" : "Play the last hour")
        .help(model.phase == .playing ? "Pause" : "Play the last hour")
    }

    private var timeLabel: some View {
        let text: String
        if let position = model.position, let end = model.range?.end {
            text = Self.clock.string(from: position) + "  −" + Format.duration(seconds: end.timeIntervalSince(position))
        } else {
            text = String(localized: "Last hour")
        }
        return Text(text)
            .font(Tokens.Typography.smallSemibold).monospacedDigit()
            .foregroundStyle(Tokens.Palette.text2)
            .lineLimit(1)
    }

    private var track: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Tokens.Palette.card2)
                if model.position != nil {
                    Capsule().fill(Tokens.Palette.accent)
                        .frame(width: max(6, geometry.size.width * model.progress))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                let fraction = value.location.x / max(1, geometry.size.width)
                Task { await model.seek(to: fraction) }
            })
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Position in the last hour")
        .accessibilityValue("\(Int((model.progress * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            Task { await model.step(direction == .increment ? 1 : -1) }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .noHistory:
            Text("No history recorded yet").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
        case .unavailable(let reason):
            Text("—").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).help(reason)
        case .loading:
            Text("…").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
        case .idle:
            EmptyView()
        case .paused, .playing:
            if let frame = model.frame { RewindFigures(frame: frame) } else {
                Text("—").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).help("Nothing recorded at this moment")
            }
        }
    }

    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}

/// The machine at the playhead: four figures and the busiest owners.
struct RewindFigures: View {
    let frame: RewindFrame

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                figure(String(localized: "CPU"), .percent(frame.cpu))
                figure(String(localized: "Memory"), .bytes(frame.memoryUsedBytes))
                figure(String(localized: "Power"), .watts(frame.powerWatts))
                figure(String(localized: "Down"), .rate(frame.networkInBytesPerSecond))
            }
            if frame.owners.isEmpty {
                Text("—").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).help("No owners recorded at this moment")
            } else {
                HStack(spacing: 6) {
                    ForEach(frame.owners.prefix(3)) { owner in
                        Chip(text: "\(owner.name) \(Format.percent(owner.cores))%")
                    }
                }
            }
        }
    }

    private func figure(_ label: String, _ shown: Shown) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).capStyle()
            ValueText(shown: shown, font: Tokens.Typography.figure(17), size: 17, tracking: 0)
        }
    }
}
