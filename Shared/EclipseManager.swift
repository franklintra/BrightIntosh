//
//  EclipseManager.swift
//  BrightIntosh
//
//  Eclipse dims every screen below the normal minimum brightness. It puts one
//  click-through black window over each screen. The windows hold static
//  content, so they cost nothing per frame and no timer runs.
//

import Cocoa

@MainActor
final class EclipseManager {
    private var windows: [NSWindow] = []
    private var screenObserver: NSObjectProtocol?

    init() {
        BrightIntoshSettings.shared.addListener(setting: "eclipseActive") { [weak self] in
            self?.apply()
        }
        BrightIntoshSettings.shared.addListener(setting: "eclipseLevel") { [weak self] in
            self?.updateLevel()
        }
        // Turning the boost on ends Eclipse, whatever turned it on.
        BrightIntoshSettings.shared.addListener(setting: "brightintoshActive") {
            if BrightIntoshSettings.shared.brightintoshActive && BrightIntoshSettings.shared.eclipseActive {
                BrightIntoshSettings.shared.eclipseActive = false
            }
        }
        apply()
    }

    private func apply() {
        if BrightIntoshSettings.shared.eclipseActive {
            show()
        } else {
            hide()
        }
    }

    private func show() {
        hide()
        for screen in NSScreen.screens {
            let window = NSWindow(
                contentRect: screen.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false,
                screen: screen
            )
            window.isReleasedWhenClosed = false
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.assistiveTechHighWindow)))
            window.ignoresMouseEvents = true
            window.isOpaque = false
            window.hasShadow = false
            window.backgroundColor = .black
            window.alphaValue = CGFloat(BrightIntoshSettings.shared.eclipseLevel)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.setFrame(screen.frame, display: false)
            window.orderFrontRegardless()
            windows.append(window)
        }
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, BrightIntoshSettings.shared.eclipseActive else { return }
                    self.show()
                }
            }
        }
    }

    private func hide() {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        if !BrightIntoshSettings.shared.eclipseActive, let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    private func updateLevel() {
        let level = CGFloat(BrightIntoshSettings.shared.eclipseLevel)
        windows.forEach { $0.alphaValue = level }
    }
}
