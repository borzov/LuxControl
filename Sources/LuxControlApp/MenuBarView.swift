import AppKit
import Combine
import SwiftUI
import LuxControlCore

struct MenuBarView: View {
    let session: MenuSession
    let openSettings: () -> Void

    @State private var presentation = MenuSession.Presentation(
        displays: [],
        selectedStableKey: "",
        pendingStableKey: nil,
        brightnessPercent: 50,
        showsBrightnessPercent: true,
        boostEnabled: false,
        isRefreshing: false,
        lastError: nil,
        brightnessControlEnabled: false,
        boostControlEnabled: false
    )

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if presentation.displays.isEmpty {
                noDisplaysView
            } else {
                boostHero
                brightnessControl
                supportStatus
            }

            if let lastError = presentation.lastError {
                Text(lastError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            footer
        }
        .padding(16)
        .onAppear {
            session.onPresentationChange = { presentation = $0 }
            session.menuAppeared()
            presentation = session.presentation
        }
        .onDisappear {
            session.menuDisappeared()
            session.onPresentationChange = nil
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didChangeScreenParametersNotification
        )) { _ in
            // A display was connected, disconnected, or reconfigured.
            session.displaysChanged()
            presentation = session.presentation
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("LuxControl")
                    .font(.headline)
                    .lineLimit(1)

                Text("Brighter displays")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if !presentation.displays.isEmpty {
                displayPicker
                    .frame(width: 172)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var noDisplaysView: some View {
        VStack(spacing: 10) {
            Image(systemName: "display.trianglebadge.exclamationmark")
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(.secondary)

            Text("No displays detected.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 132)
    }

    private var displayPicker: some View {
        Picker("Display", selection: selectedDisplayBinding) {
            ForEach(presentation.displays) { display in
                Text(display.name)
                    .tag(display.stableKey)
            }
        }
        .labelsHidden()
        .disabled(presentation.displays.isEmpty)
    }

    private var boostHero: some View {
        Button {
            guard displayedDisplay?.supportLevel == .full else {
                return
            }
            session.setBoostEnabled(!presentation.boostEnabled)
            presentation = session.presentation
        } label: {
            VStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: presentation.boostEnabled
                                    ? [
                                        Color(red: 1.0, green: 0.96, blue: 0.62),
                                        Color(red: 1.0, green: 0.72, blue: 0.0),
                                        Color(red: 1.0, green: 0.48, blue: 0.0),
                                    ]
                                    : [
                                        Color(nsColor: .controlBackgroundColor),
                                        Color(nsColor: .separatorColor).opacity(0.55),
                                    ],
                                center: .topLeading,
                                startRadius: 8,
                                endRadius: 72
                            )
                        )
                        .shadow(
                            color: presentation.boostEnabled ? .orange.opacity(0.34) : .clear,
                            radius: 22,
                            x: 0,
                            y: 8
                        )

                    VStack(spacing: 2) {
                        Image(systemName: presentation.boostEnabled ? "sun.max.fill" : "sun.max")
                            .font(.system(size: 26, weight: .semibold))

                        Text(presentation.boostEnabled ? "2x" : "1x")
                            .font(.system(size: 23, weight: .bold, design: .rounded))
                            .monospacedDigit()
                    }
                    .foregroundStyle(presentation.boostEnabled ? .black.opacity(0.78) : .secondary)
                }
                .frame(width: 126, height: 126)
                .contentShape(Circle())

                VStack(spacing: 2) {
                    Text(presentation.boostEnabled ? "Boost active" : "Boost off")
                        .font(.callout.weight(.semibold))

                    Text(boostCaption)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .disabled(!presentation.boostControlEnabled)
    }

    private var brightnessControl: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Brightness", systemImage: "sun.max")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Text(presentation.showsBrightnessPercent ? "\(presentation.brightnessPercent)%" : "--%")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
            }

            HStack(spacing: 8) {
                Image(systemName: "sun.min")
                    .foregroundStyle(.secondary)

                Slider(
                    value: brightnessBinding,
                    in: 0...100,
                    onEditingChanged: { isEditing in
                        session.brightnessEditingChanged(isEditing: isEditing)
                        presentation = session.presentation
                    }
                )
                    .disabled(!presentation.brightnessControlEnabled)
                    .tint(.orange)

                Image(systemName: "sun.max")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var supportStatus: some View {
        Text(supportDescription(for: displayedDisplay))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                session.displaysChanged()
                presentation = session.presentation
            } label: {
                Label("Refresh Displays", systemImage: "arrow.clockwise")
            }
            .disabled(presentation.isRefreshing)

            Spacer()

            Button {
                NSApplication.shared.activate(ignoringOtherApps: true)
                openSettings()
                NSApplication.shared.activate(ignoringOtherApps: true)
            } label: {
                Label("Settings", systemImage: "gearshape")
            }

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Label("Quit", systemImage: "power")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .controlSize(.regular)
    }

    private var selectedDisplayBinding: Binding<String> {
        Binding {
            presentation.pendingStableKey ?? presentation.selectedStableKey
        } set: { stableKey in
            session.select(stableKey: stableKey)
            presentation = session.presentation
        }
    }

    private var brightnessBinding: Binding<Double> {
        Binding {
            Double(presentation.brightnessPercent)
        } set: { value in
            session.setBrightnessLive(value)
            presentation = session.presentation
        }
    }

    private var isChangingSelection: Bool {
        presentation.pendingStableKey != nil
    }

    private var displayedDisplay: Display? {
        presentation.displays.first {
            $0.stableKey == (presentation.pendingStableKey ?? presentation.selectedStableKey)
        }
    }

    private var boostCaption: String {
        switch displayedDisplay?.supportLevel {
        case .full:
            return presentation.boostEnabled ? "Extended brightness enabled" : "Tap to enable extended brightness"
        case .brightnessOnly:
            return "Unavailable for this display"
        case .detectOnly, .unsupported:
            return "Display control unavailable"
        case nil:
            return "No display selected"
        }
    }

    private func supportDescription(for display: Display?) -> String {
        if isChangingSelection {
            return "Updating selected display..."
        }

        guard let display else {
            return "No display selected."
        }

        switch display.supportLevel {
        case .full:
            return "Brightness and boost supported."
        case .brightnessOnly:
            return "Brightness supported. Boost unavailable."
        case .detectOnly:
            return "Display detected. Brightness controls unavailable."
        case .unsupported:
            return "Display control unsupported."
        }
    }
}
