//
//  AutomationManager.swift
//  BrightIntosh
//
//  Created by Niklas Rousset on 02.10.23.
//

import Foundation
import IOKit.ps

@MainActor
class AutomationManager {
    // Battery and power adapter automations react to IOKit power source
    // notifications instead of polling, so nothing runs while power is steady.
    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var batteryAutomationRunning = false
    private var powerAdapterAutomationRunning = false
    private var lowPowerModeObserver: NSObjectProtocol?

    private var lastPowerAdapterPluggedInState: Bool?
    private var wasBrightnessPreUnplugActive = false
    
    private var timerAutomationTimer: Timer?
    
    init() {
        if BrightIntoshSettings.shared.powerAdapterAutomation {
            startPowerAdapterAutomation()
        }

        if BrightIntoshSettings.shared.batteryAutomation {
            startBatteryAutomation()
        }
        
        BrightIntoshSettings.shared.addListener(setting: "batteryAutomation") {
            print("Toggled battery automation. Active: \(BrightIntoshSettings.shared.batteryAutomation)")
            
            if BrightIntoshSettings.shared.batteryAutomation {
                self.startBatteryAutomation()
            } else {
                self.stopBatteryAutomation()
            }
        }
        
        BrightIntoshSettings.shared.addListener(setting: "powerAdapterAutomation") {
            print("Toggled power adapter automation. Active: \(BrightIntoshSettings.shared.powerAdapterAutomation)")
            
            if BrightIntoshSettings.shared.powerAdapterAutomation {
                self.startPowerAdapterAutomation()
            } else {
                self.stopPowerAdapterAutomation()
            }
        }
        
        if BrightIntoshSettings.shared.timerAutomation && BrightIntoshSettings.shared.brightintoshActive {
            startTimerAutomation()
        }
        
        BrightIntoshSettings.shared.addListener(setting: "timerAutomation") {
            print("Toggled Timer automation. Active: \(BrightIntoshSettings.shared.timerAutomation)")
            
            if BrightIntoshSettings.shared.timerAutomation && BrightIntoshSettings.shared.brightintoshActive {
                self.startTimerAutomation()
            } else {
                self.stopTimerAutomation()
            }
        }
        
        BrightIntoshSettings.shared.addListener(setting: "timerAutomationTimeout") {
            print("Changed Timer Automation Timeout: \(BrightIntoshSettings.shared.timerAutomationTimeout)")
            
            if BrightIntoshSettings.shared.timerAutomation && BrightIntoshSettings.shared.brightintoshActive{
                self.restartTimerAutomation()
            }
        }
        
        lowPowerModeObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.checkLowPowerModeAutomation()
            }
        }

        BrightIntoshSettings.shared.addListener(setting: "disableOnLowPowerMode") {
            self.checkLowPowerModeAutomation()
        }

        BrightIntoshSettings.shared.addListener(setting: "brightintoshActive") {
            if BrightIntoshSettings.shared.brightintoshActive && BrightIntoshSettings.shared.timerAutomation {
                self.startTimerAutomation()
                print("Toggled increased Brightness with timeout. Timer started.")
            } else if !BrightIntoshSettings.shared.brightintoshActive {
                self.stopTimerAutomation()
            }
        }
    }
    
    /// True when Low Power Mode is on and the Low Power Mode automation is enabled.
    static func lowPowerModeBlocksBrightness() -> Bool {
        return BrightIntoshSettings.shared.disableOnLowPowerMode && ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    func checkLowPowerModeAutomation() {
        guard Self.lowPowerModeBlocksBrightness(), BrightIntoshSettings.shared.brightintoshActive else { return }
        print("Low Power Mode is on. Deactivating increased brightness.")
        BrightIntoshSettings.shared.setBrightintoshActive(false, reason: "low power mode")
        stopTimerAutomation()
    }

    private func updatePowerSourceNotifications() {
        let needed = batteryAutomationRunning || powerAdapterAutomationRunning
        if needed, powerSourceRunLoopSource == nil {
            let context = Unmanaged.passUnretained(self).toOpaque()
            guard let source = IOPSNotificationCreateRunLoopSource({ context in
                guard let context else { return }
                let manager = Unmanaged<AutomationManager>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated {
                    manager.powerSourceChanged()
                }
            }, context)?.takeRetainedValue() else { return }
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            powerSourceRunLoopSource = source
        } else if !needed, let source = powerSourceRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            powerSourceRunLoopSource = nil
        }
    }

    private func powerSourceChanged() {
        if batteryAutomationRunning {
            checkBatteryAutomation()
        } else if powerAdapterAutomationRunning {
            checkPowerAdapterAutomation()
        }
    }

    func startBatteryAutomation() {
        if batteryAutomationRunning {
            return
        }
        batteryAutomationRunning = true
        updatePowerSourceNotifications()
        checkBatteryAutomation()
        print("Started battery automation")
    }
    
    func stopBatteryAutomation() {
        batteryAutomationRunning = false
        updatePowerSourceNotifications()
    }
    
    func checkBatteryAutomation() {
        // Save the pre-unplug state before battery automation can disable brightness.
        if BrightIntoshSettings.shared.powerAdapterAutomation {
            checkPowerAdapterAutomation()
        }
        guard isPowerAdapterConnected() == false else { return }
        if !BrightIntoshSettings.shared.brightintoshActive {
            return
        }
        if let batteryCapacity = getBatteryCapacity() {
            let threshold = BrightIntoshSettings.shared.batteryAutomationThreshold
            if batteryCapacity <= threshold {
                print("Battery level dropped below \(threshold)%. Deactivating increased brightness.")
                BrightIntoshSettings.shared.setBrightintoshActive(
                    false,
                    reason: "battery automation threshold reached"
                )
                stopTimerAutomation()
            }
        }
    }
    
    func startTimerAutomation() {
        if timerAutomationTimer != nil || !BrightIntoshSettings.shared.brightintoshActive {
            return
        }
        let timeout = BrightIntoshSettings.shared.timerAutomationTimeout
        timerAutomationTimer = Timer(timeInterval: Double(timeout * 60), repeats: false, block: { t in
            Task { @MainActor in
                self.timerAutomationCallback()
            }
        })
        RunLoop.main.add(self.timerAutomationTimer!, forMode: RunLoop.Mode.common)
    }
    
    func stopTimerAutomation() {
        if timerAutomationTimer != nil {
            timerAutomationTimer?.invalidate()
            timerAutomationTimer = nil
            print("Timer Automation Timer reset.")
        }
    }
    
    func restartTimerAutomation() {
        stopTimerAutomation()
        startTimerAutomation()
    }
    
    func timerAutomationCallback() {
        print("Timer fired. Deactivating increased brightness.")
        BrightIntoshSettings.shared.setBrightintoshActive(
            false,
            reason: "timer automation elapsed"
        )
        stopTimerAutomation()
    }
    
    func getRemainingTime() -> Double {
        return timerAutomationTimer != nil ? Date.now.distance(to: timerAutomationTimer!.fireDate) / 60 : 0.0
    }
    
    func startPowerAdapterAutomation() {
        if powerAdapterAutomationRunning {
            return
        }
        lastPowerAdapterPluggedInState = nil
        wasBrightnessPreUnplugActive = false
        checkPowerAdapterAutomation()
        powerAdapterAutomationRunning = true
        updatePowerSourceNotifications()
        print("Started power adapter automation")
    }
    
    func stopPowerAdapterAutomation() {
        if powerAdapterAutomationRunning {
            powerAdapterAutomationRunning = false
            lastPowerAdapterPluggedInState = nil
            wasBrightnessPreUnplugActive = false
            updatePowerSourceNotifications()
        }
    }
    
    func checkPowerAdapterAutomation() {
        // An unavailable reading is not a power transition.
        guard let currentPowerStatePluggedIn = isPowerAdapterConnected() else { return }
        
        if lastPowerAdapterPluggedInState != currentPowerStatePluggedIn {
            lastPowerAdapterPluggedInState = currentPowerStatePluggedIn
            
            if currentPowerStatePluggedIn {
                let shouldRestoreBrightness = wasBrightnessPreUnplugActive
                wasBrightnessPreUnplugActive = false
                if !BrightIntoshSettings.shared.brightintoshActive && shouldRestoreBrightness {
                    print("Power adapter connected. Activating increased brightness.")
                    BrightIntoshSettings.shared.setBrightintoshActive(
                        true,
                        reason: "power adapter connected"
                    )
                }
            } else {
                wasBrightnessPreUnplugActive = BrightIntoshSettings.shared.brightintoshActive
                if BrightIntoshSettings.shared.brightintoshActive {
                    print("Power adapter disconnected. Deactivating increased brightness.")
                    BrightIntoshSettings.shared.setBrightintoshActive(
                        false,
                        reason: "power adapter disconnected"
                    )
                    stopTimerAutomation()
                }
            }
        }
    }
}
