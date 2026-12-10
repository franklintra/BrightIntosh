//
//  PaneSettings.swift
//  BrightIntosh
//
//  Settings window of the free build: a toolbar with four panes (General,
//  Automations, Shortcuts, About), 510 points wide.
//

#if !STORE
import KeyboardShortcuts
import ServiceManagement
import SwiftUI

let paneSettingsWidth: CGFloat = 510

@MainActor
func makePaneSettingsTabViewController() -> NSTabViewController {
    let tabs = NSTabViewController()
    tabs.tabStyle = .toolbar
    tabs.transitionOptions = []

    func pane<V: View>(_ title: String, _ symbol: String, _ view: V) -> NSTabViewItem {
        let host = NSHostingController(rootView: view.frame(width: paneSettingsWidth))
        host.sizingOptions = [.preferredContentSize]
        let item = NSTabViewItem(viewController: host)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }

    tabs.addTabViewItem(pane(String(localized: "General"), "gearshape", GeneralPane()))
    tabs.addTabViewItem(pane(String(localized: "Automations"), "bolt.circle", AutomationsPane()))
    tabs.addTabViewItem(pane(String(localized: "Shortcuts"), "keyboard", ShortcutsPane()))
    tabs.addTabViewItem(pane(String(localized: "About"), "info.circle", AboutPane()))
    return tabs
}

private struct GeneralPane: View {
    @ObservedObject var viewModel = BasicSettingsViewModel()

    @State private var enableOnLaunch = BrightIntoshSettings.shared.enableOnLaunch
    @State private var showInDock = BrightIntoshSettings.shared.showInDock
    @State private var hideMenuBarItem = BrightIntoshSettings.shared.hideMenuBarItem
    @State private var brightIntoshOnlyOnBuiltIn = BrightIntoshSettings.shared.brightIntoshOnlyOnBuiltIn
    @State private var fineGrainedBrightnessControl = BrightIntoshSettings.shared.fineGrainedBrightnessControl
    @State private var eclipseLevel = Double(BrightIntoshSettings.shared.eclipseLevel)
    @State private var showIncompatibleAppsNotice = BrightIntoshSettings.shared.showIncompatibleAppsNotice
    @State private var showAdvancedSettingsSheet = false
    @State private var showSupportReportSheet = false

    var body: some View {
        Form {
            Section {
                Toggle("Increased brightness", isOn: $viewModel.brightIntoshActiveToggle)
                Picker("At launch:", selection: $enableOnLaunch) {
                    Text("Enable boost").tag(true)
                    Text("Don't enable boost").tag(false)
                }
                .onChange(of: enableOnLaunch) { _, new in
                    BrightIntoshSettings.shared.enableOnLaunch = new
                }
                Toggle("Open at login", isOn: $viewModel.launchAtLoginToggle)
                if viewModel.launchAtLoginStatus == .requiresApproval {
                    Button("Open Login Items Settings") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                    .buttonStyle(.link)
                    .controlSize(.small)
                }
            }
            Section {
                Toggle("Show dock icon", isOn: $showInDock)
                    .onChange(of: showInDock) { _, new in
                        BrightIntoshSettings.shared.showInDock = new
                    }
                Toggle("Hide menu bar icon", isOn: $hideMenuBarItem)
                    .onChange(of: hideMenuBarItem) { _, new in
                        BrightIntoshSettings.shared.hideMenuBarItem = new
                    }
                if isDeviceSupported() {
                    Toggle("Only boost the MacBook display", isOn: $brightIntoshOnlyOnBuiltIn)
                        .onChange(of: brightIntoshOnlyOnBuiltIn) { _, new in
                            BrightIntoshSettings.shared.brightIntoshOnlyOnBuiltIn = new
                        }
                }
            }
            Section {
                Toggle("Fine grained brightness control", isOn: $fineGrainedBrightnessControl)
                    .onChange(of: fineGrainedBrightnessControl) { _, new in
                        BrightIntoshSettings.shared.fineGrainedBrightnessControl = new
                    }
                if fineGrainedBrightnessControl {
                    Slider(value: $viewModel.brightnessSlider, in: 0.0...1.0) {
                        Text("Boost")
                    }
                }
                Slider(value: $eclipseLevel, in: 0.1...0.9) {
                    Text("Eclipse darkness")
                }
                .onChange(of: eclipseLevel) { _, new in
                    BrightIntoshSettings.shared.eclipseLevel = Float(new)
                }
            }
            Section {
                Toggle("Warn when another brightness app may interfere", isOn: $showIncompatibleAppsNotice)
                    .onChange(of: showIncompatibleAppsNotice) { _, new in
                        BrightIntoshSettings.shared.showIncompatibleAppsNotice = new
                    }
                HStack {
                    Button("Diagnostics report…") { showSupportReportSheet = true }
                    Spacer()
                    Button("Advanced…") { showAdvancedSettingsSheet = true }
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(isPresented: $showAdvancedSettingsSheet) {
            AdvancedSettingsSheet()
        }
        .sheet(isPresented: $showSupportReportSheet) {
            SupportReportSheet(isPresented: $showSupportReportSheet)
        }
        .onAppear {
            BrightIntoshSettings.shared.refreshLaunchAtLoginStatus()
        }
    }
}

private struct AutomationsPane: View {
    @ObservedObject var viewModel = BasicSettingsViewModel()

    @State private var batteryAutomation = BrightIntoshSettings.shared.batteryAutomation
    @State private var batteryLevelThreshold = BrightIntoshSettings.shared.batteryAutomationThreshold
    @State private var disableOnLowPowerMode = BrightIntoshSettings.shared.disableOnLowPowerMode
    @State private var disableWhenLidClosed = BrightIntoshSettings.shared.disableWhenLidClosed

    var body: some View {
        Form {
            Section {
                Toggle("Turn off below battery percentage", isOn: $batteryAutomation)
                    .onChange(of: batteryAutomation) { _, new in
                        BrightIntoshSettings.shared.batteryAutomation = new
                    }
                if batteryAutomation {
                    Picker("Battery percentage", selection: $batteryLevelThreshold) {
                        ForEach(Array(stride(from: 5, to: 100, by: 5)), id: \.self) { percent in
                            Text("\(percent) %").tag(percent)
                        }
                    }
                    .onChange(of: batteryLevelThreshold) { _, new in
                        BrightIntoshSettings.shared.batteryAutomationThreshold = new
                    }
                }
                Toggle("Disable on Low Power Mode", isOn: $disableOnLowPowerMode)
                    .onChange(of: disableOnLowPowerMode) { _, new in
                        BrightIntoshSettings.shared.disableOnLowPowerMode = new
                    }
            }
            Section {
                Picker("Turn off after time", selection: $viewModel.timerAutomationTimeout) {
                    Text("Never").tag(0)
                    ForEach(Array(stride(from: 10, to: 51, by: 10)), id: \.self) { minutes in
                        Text("\(minutes) min").tag(minutes)
                    }
                    ForEach(Array(stride(from: 1, to: 5, by: 0.5)), id: \.self) { hours in
                        Text(String(format: "%.1f h", hours)).tag(Int(hours * 60))
                    }
                }
                Toggle("Disable when the MacBook lid is closed", isOn: $disableWhenLidClosed)
                    .onChange(of: disableWhenLidClosed) { _, new in
                        BrightIntoshSettings.shared.disableWhenLidClosed = new
                    }
                Toggle("Disable on battery, enable when plugged in", isOn: $viewModel.powerAdapterAutomationToggle)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ShortcutsPane: View {
    var body: some View {
        Form {
            Section {
                KeyboardShortcuts.Recorder("Toggle Boost:", name: .toggleBrightIntosh)
                KeyboardShortcuts.Recorder("Toggle Eclipse:", name: .toggleEclipse)
            } footer: {
                Text("Eclipse makes your screen darker than the normal minimum, for use at night.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                KeyboardShortcuts.Recorder("Increase boost:", name: .increaseBrightness)
                KeyboardShortcuts.Recorder("Decrease boost:", name: .decreaseBrightness)
                KeyboardShortcuts.Recorder("Open settings:", name: .openSettings)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AboutPane: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
            Text("BrightIntosh \(appVersion)")
                .font(.headline)
            Text("Personal build of BrightIntosh by Niklas Rousset (GPL-3.0). No network access, no telemetry, no updates.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Acknowledgments()
                .frame(height: 140)
        }
        .padding()
    }
}
#endif
