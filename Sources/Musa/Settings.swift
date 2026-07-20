import SwiftUI
import AppKit
import ApplicationServices

enum TriggerType: String, Codable, CaseIterable {
    case fn, rightOption, rightCommand, rightShift, rightControl, mouseButton3, mouseButton4

    var displayName: String {
        switch self {
        case .fn: return "Fn"
        case .rightOption: return "Right ⌥"
        case .rightCommand: return "Right ⌘"
        case .rightShift: return "Right ⇧"
        case .rightControl: return "Right ⌃"
        case .mouseButton3: return "Mouse Back Button"
        case .mouseButton4: return "Mouse Forward Button"
        }
    }

    /// Right-side modifier keycodes only — CGEventFlags/NSEvent.ModifierFlags don't distinguish left vs. right,
    /// so identifying a specific physical key requires matching on the keycode instead.
    var keyCode: CGKeyCode? {
        switch self {
        case .rightCommand: return 54
        case .rightShift: return 60
        case .rightOption: return 61
        case .rightControl: return 62
        default: return nil
        }
    }

    var modifierMask: CGEventFlags? {
        switch self {
        case .fn: return .maskSecondaryFn
        case .rightCommand: return .maskCommand
        case .rightShift: return .maskShift
        case .rightOption: return .maskAlternate
        case .rightControl: return .maskControl
        default: return nil
        }
    }

    var nsModifierFlag: NSEvent.ModifierFlags? {
        switch self {
        case .fn: return .function
        case .rightCommand: return .command
        case .rightShift: return .shift
        case .rightOption: return .option
        case .rightControl: return .control
        default: return nil
        }
    }

    var mouseButton: Int? {
        switch self {
        case .mouseButton3: return 3
        case .mouseButton4: return 4
        default: return nil
        }
    }
}

@MainActor final class MusaSettings: ObservableObject {
    @Published var trigger: TriggerType { didSet { UserDefaults.standard.set(trigger.rawValue, forKey: "MusaTrigger") } }
    @Published var handsFreeLockEnabled: Bool { didSet { UserDefaults.standard.set(handsFreeLockEnabled, forKey: "MusaHandsFreeLock") } }
    @Published var soundEnabled: Bool { didSet { UserDefaults.standard.set(soundEnabled, forKey: "MusaSoundEnabled") } }

    init() {
        let defaults = UserDefaults.standard
        trigger = TriggerType(rawValue: defaults.string(forKey: "MusaTrigger") ?? "") ?? .fn
        handsFreeLockEnabled = defaults.object(forKey: "MusaHandsFreeLock") as? Bool ?? true
        soundEnabled = defaults.object(forKey: "MusaSoundEnabled") as? Bool ?? true
    }
}

struct TriggerCaptureField: View {
    @ObservedObject var settings: MusaSettings
    @State private var capturing = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            capturing ? stopCapturing() : startCapturing()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: capturing ? "record.circle" : "keyboard")
                    .foregroundStyle(capturing ? .red : .purple)
                Text(capturing ? "Press a key or click a mouse button…" : settings.trigger.displayName)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(capturing ? Color.red.opacity(0.5) : .white.opacity(0.09)))
        }
        .buttonStyle(.plain)
        .onDisappear { stopCapturing() }
    }

    private func startCapturing() {
        capturing = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .otherMouseDown]) { event in
            guard let trigger = Self.resolve(event) else { return event }
            settings.trigger = trigger
            stopCapturing()
            return nil
        }
    }

    private func stopCapturing() {
        capturing = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private static func resolve(_ event: NSEvent) -> TriggerType? {
        switch event.type {
        case .flagsChanged:
            if event.modifierFlags.contains(.function) { return .fn }
            let keyCode = CGKeyCode(event.keyCode)
            return TriggerType.allCases.first { $0.keyCode == keyCode }
        case .otherMouseDown:
            return TriggerType.allCases.first { $0.mouseButton == event.buttonNumber }
        default:
            return nil
        }
    }
}

struct SettingsPanel: View {
    @ObservedObject var settings: MusaSettings
    @ObservedObject var launchAtLogin: LaunchAtLogin

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Settings").font(.system(size: 26, weight: .bold, design: .rounded))

                section("ACTIVATION TRIGGER", subtitle: "Hold this to dictate.") {
                    TriggerCaptureField(settings: settings)
                }
                section("ACTIVATION MODE", subtitle: nil) {
                    Toggle("Hands-free lock (double-tap to keep listening)", isOn: $settings.handsFreeLockEnabled)
                }
                section("SOUND", subtitle: nil) {
                    Toggle("Play sound when done", isOn: $settings.soundEnabled)
                }
                section("GENERAL", subtitle: nil) {
                    Toggle("Launch at login", isOn: Binding(get: { launchAtLogin.enabled }, set: { launchAtLogin.set($0) }))
                }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, subtitle: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 9, weight: .bold)).tracking(1.3).foregroundStyle(.tertiary)
            if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            content().toggleStyle(.switch)
        }
        .padding(16)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.075)))
    }
}
