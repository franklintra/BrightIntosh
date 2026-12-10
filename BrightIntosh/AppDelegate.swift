//
//  AppDelegate.swift
//  BrightIntosh
//
//  Created by Niklas Rousset on 12.07.23.
//

import Cocoa
import KeyboardShortcuts
import ServiceManagement
import CoreSpotlight
import SwiftUI
#if STORE
import StoreKit
import WidgetKit
#endif

@MainActor
class BrightIntoshAppDelegate: NSObject {
    
    private lazy var settingsWindowController = SettingsWindowController()
    
    private var statusBarMenu: StatusBarMenu?
    private var brightnessManager: (any BrightnessManaging)?
    private var automationManager: AutomationManager?
    private var incompatibleAppsMonitor: IncompatibleAppsMonitor?
    private var hdrCooldownNoticeMonitor: HDRCooldownNoticeMonitor?
    private var eclipseManager: EclipseManager?
    private var supportedDevice: Bool = false

#if !STORE
    override init() {
        // Register defaults before anything reads BrightIntoshSettings.shared.
        BrightIntoshSettings.registerDefaults()
        super.init()
    }
#endif

    @objc func increaseBrightness() {
        adjustBrightness(by: 0.05)
    }

    @objc func decreaseBrightness() {
        adjustBrightness(by: -0.05)
    }

    private func adjustBrightness(by amount: Float) {
        guard BrightIntoshSettings.shared.fineGrainedBrightnessControl else {
            return
        }
        let brightness = BrightIntoshSettings.shared.brightness + amount
        BrightIntoshSettings.shared.brightness = min(max(brightness, 0), 1)
    }
    
    func addKeyListeners() {
        KeyboardShortcuts.onKeyUp(for: .toggleBrightIntosh) {
            self.toggleBrightIntosh()
        }
#if !STORE
        KeyboardShortcuts.onKeyUp(for: .toggleEclipse) {
            self.toggleEclipse()
        }
#endif
        KeyboardShortcuts.onKeyUp(for: .increaseBrightness) {
            self.increaseBrightness()
        }
        KeyboardShortcuts.onKeyUp(for: .decreaseBrightness) {
            self.decreaseBrightness()
        }
        KeyboardShortcuts.onKeyUp(for: .openSettings, action: {
            self.showSettingsWindow()
        })
    }
    
    @objc func toggleBrightIntosh() {
        Task { @MainActor in
            if !BrightIntoshSettings.shared.brightintoshActive && !checkBatteryAutomationContradiction() {
                return
            }
            
            let active = !BrightIntoshSettings.shared.brightintoshActive
            // Boost and Eclipse pull in opposite directions: one turns the other off.
            if active && BrightIntoshSettings.shared.eclipseActive {
                BrightIntoshSettings.shared.eclipseActive = false
            }
            BrightIntoshSettings.shared.setBrightintoshActive(
                active,
                reason: active ? "enabled by user" : "disabled by user"
            )
            if active && BrightIntoshSettings.shared.brightintoshActive {
                ReviewPrompter.requestReviewIfAppropriate()
            }
        }
    }
    
    @objc func toggleEclipse() {
        let active = !BrightIntoshSettings.shared.eclipseActive
        if active && BrightIntoshSettings.shared.brightintoshActive {
            BrightIntoshSettings.shared.setBrightintoshActive(false, reason: "eclipse enabled by user")
        }
        BrightIntoshSettings.shared.eclipseActive = active
    }

    func welcomeWindow() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let controller = WelcomeWindowController(supportedDevice: supportedDevice)
        NSApp.runModal(for: controller.window!)
        UserDefaults.standard.set(true, forKey: "agreementAccepted")
    }
    
    func showSettingsWindow() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        self.settingsWindowController.showWindow(nil)
    }

    
    func addSettingsToIndex() {
        let attributeSet = CSSearchableItemAttributeSet(contentType: UTType.application)
        attributeSet.title = NSLocalizedString("BrightIntosh Settings", comment: "")
        attributeSet.contentDescription = "Open the settings of BrightIntosh"
        attributeSet.thumbnailData = URL(string: "https://brightintosh.de/brightintosh_sm.png")!.dataRepresentation
        attributeSet.alternateNames = ["BrightIntosh Settings", "BrightIntosh", "Settings", "brightness"]

        let item = CSSearchableItem(uniqueIdentifier: "de.brightintosh.app.settings", domainIdentifier: "de.brightintosh.app", attributeSet: attributeSet)
        
        Task {
            do {
                try await CSSearchableIndex.default().indexSearchableItems([item])
            } catch {
                print("Error indexing settings")
            }
        }
    }
}

extension BrightIntoshAppDelegate: NSApplicationDelegate {

    func applicationProtectedDataWillBecomeUnavailable(_ notification: Notification) {
        brightnessManager?.protectedDataWillBecomeUnavailable()
    }

    func applicationProtectedDataDidBecomeAvailable(_ notification: Notification) {
        brightnessManager?.protectedDataDidBecomeAvailable()
    }
    
    func application(
        _ application: NSApplication,
        continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
    ) -> Bool {
        if userActivity.activityType == CSSearchableItemActionType,
           let uniqueIdentifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
            if uniqueIdentifier == "de.brightintosh.app.settings" {
                self.showSettingsWindow()
                return true
            }
        }
        return false
    }
    
    func applicationDidFinishLaunching(_ aNotification: Notification) {
        self.applyActivationPolicy()
        if cliBase() {
            exit(0);
        }
        
        supportedDevice = isSetupSupported()

        if UserDefaults.standard.object(forKey: "agreementAccepted") == nil || !UserDefaults.standard.bool(forKey: "agreementAccepted") {
            welcomeWindow()
        }
        
        if !supportedDevice {
            BrightIntoshSettings.shared.brightIntoshOnlyOnBuiltIn = false
        }
        
#if !STORE
        // Launch behaviour: turn the boost on at every launch, or start with it off.
        // Low Power Mode and the battery threshold win over the launch setting.
        var activeAtLaunch = BrightIntoshSettings.shared.enableOnLaunch
        if activeAtLaunch && AutomationManager.lowPowerModeBlocksBrightness() {
            activeAtLaunch = false
        }
        if activeAtLaunch, BrightIntoshSettings.shared.batteryAutomation, isPowerAdapterConnected() == false,
           let capacity = getBatteryCapacity(), capacity <= BrightIntoshSettings.shared.batteryAutomationThreshold {
            activeAtLaunch = false
        }
        if BrightIntoshSettings.shared.eclipseActive {
            activeAtLaunch = false
        }
        BrightIntoshSettings.shared.setBrightintoshActive(activeAtLaunch, reason: "launch")

        // Open at login by default, like the app this build replaces. Done once,
        // so turning "Open at login" off in Settings stays off.
        let loginItemKey = "loginItemRegisteredByDefault"
        if !BrightIntoshSettings.defaults.bool(forKey: loginItemKey) {
            BrightIntoshSettings.shared.launchAtLogin = true
            if BrightIntoshSettings.shared.launchAtLoginStatus == .enabled
                || BrightIntoshSettings.shared.launchAtLoginStatus == .requiresApproval {
                BrightIntoshSettings.defaults.set(true, forKey: loginItemKey)
            }
        }
#endif
        brightnessManager = BrightnessManager()
        SupportReportContext.brightnessManager = brightnessManager
        automationManager = AutomationManager()
        incompatibleAppsMonitor = IncompatibleAppsMonitor()
        hdrCooldownNoticeMonitor = HDRCooldownNoticeMonitor()
        eclipseManager = EclipseManager()
        NotificationCenter.default.addObserver(forName: .brightIntoshShowPaywall, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.showSettingsWindow()
            }
        }
        
        statusBarMenu = StatusBarMenu(automationManager: automationManager!, settingsWindowController: settingsWindowController, toggleBrightIntosh: toggleBrightIntosh, toggleEclipse: toggleEclipse)
        
        // Register global hotkeys
        addKeyListeners()
        
        BrightIntoshSettings.shared.addListener(setting: "brightintoshActive") {
#if STORE && swift(>=6.2)
            if #available(macOS 26.0, *) {
                ControlCenter.shared.reloadControls(ofKind: brightintoshActiveControlKind)
            }
#endif
            print("Brightness: \(BrightIntoshSettings.shared.brightintoshActive ? "ON" : "OFF")")
            if BrightIntoshSettings.shared.brightintoshActive {
                ReviewPrompter.recordUsage()
            }
            /* Show Settings Store Window, when user is not authorized */
            guard !Authorizer.shared.isAllowed() else { return }
            Task { @MainActor in
                NotificationCenter.default.post(name: .brightIntoshShowPaywall, object: nil)
            }
        }
        
        BrightIntoshSettings.shared.addListener(setting: "showInDock", callback: {
            self.applyActivationPolicy()
        });
        
        if BrightIntoshSettings.shared.brightintoshActive {
            ReviewPrompter.recordUsage()
        }
        
#if STORE
        Task {
            addSettingsToIndex()
        }
#endif
        
        ProcessInfo.processInfo.disableSuddenTermination()
    }
    
    func applyActivationPolicy() {
        if BrightIntoshSettings.shared.showInDock {
            NSApp.setActivationPolicy(.regular)
        } else {
            NSApp.setActivationPolicy(.accessory)
        }
    }
    
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        self.showSettingsWindow()
        return false
    }
    
    @objc func openSettings() {
        self.showSettingsWindow()
    }
    
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu(title: "BrightIntosh")
        
        let settingsItem = NSMenuItem(title: String(localized: "Settings"), action: #selector(openSettings), keyEquivalent: "")
        settingsItem.image = NSImage(systemSymbolName: "gear", accessibilityDescription: String(localized: "Settings"))
        menu.addItem(settingsItem)
        
        return menu
    }
}

@main
struct AppWithMenuBarExtra: App {
    @NSApplicationDelegateAdaptor private var appDelegate: BrightIntoshAppDelegate
    @Environment(\.openSettings) private var openSettings

    var body: some Scene {}
}
