//
//  ProgressPanelController.swift
//  Squish
//

import Cocoa
import Combine
import SwiftUI

// MARK: – View model (source of truth for the panel)

final class ProgressPanelManager: ObservableObject {
    static let shared = ProgressPanelManager()

    @Published private(set) var tasks: [CompressionTask] = []

    private init() {}

    // Call from any thread.
    func addTask(_ task: CompressionTask) {
        DispatchQueue.main.async {
            withAnimation { self.tasks.append(task) }
        }
    }

    func removeTask(_ task: CompressionTask, after delay: TimeInterval = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            withAnimation { self.tasks.removeAll { $0.id == task.id } }
        }
    }
}

// MARK: – Panel controller (singleton that owns the NSPanel)

final class ProgressPanelController {
    static let shared = ProgressPanelController()

    private var panel: NSPanel?
    private var hostingView: NSHostingView<AnyView>?
    private var cancellable: AnyCancellable?

    // Per-task row height + gap
    private let rowH: CGFloat = 82
    private let rowGap: CGFloat = 6
    private let panelPad: CGFloat = 16   // top+bottom padding (2×8)
    private let panelW: CGFloat = 300
    private let screenMargin: CGFloat = 12

    private init() {
        buildPanel()
        observe()
    }

    // MARK: – Setup

    private func buildPanel() {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
        panel.ignoresMouseEvents = false

        let rootView = AnyView(ProgressPanelView(manager: ProgressPanelManager.shared))
        let hosting = NSHostingView(rootView: rootView)

        // Clip the panel's corners at the window-content level, not inside SwiftUI.
        // This keeps the rounding locked to the panel's actual frame.
        hosting.wantsLayer = true
        hosting.layer?.cornerRadius = 14
        hosting.layer?.masksToBounds = true
        if #available(macOS 13.0, *) {
            hosting.layer?.cornerCurve = .continuous
        }

        // Without this, AppKit's default implicit actions on the layer's
        // bounds/position/cornerRadius can lag a frame behind a resize,
        // which is exactly what makes square corners flash in and then
        // "re-round" once the resize settles. Disabling them forces the
        // mask to always be evaluated against the layer's *current*
        // bounds, every frame, with no trailing animation of its own.
        hosting.layer?.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "frame": NSNull(),
            "cornerRadius": NSNull(),
            "sublayers": NSNull(),
            "contents": NSNull()
        ]

        panel.contentView = hosting

        self.panel = panel
        self.hostingView = hosting
    }

    private func observe() {
        cancellable = ProgressPanelManager.shared.$tasks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tasks in
                guard let self = self else { return }
                if tasks.isEmpty {
                    self.panel?.orderOut(nil)
                } else {
                    self.repositionPanel(taskCount: tasks.count)
                    if !(self.panel?.isVisible ?? false) {
                        self.panel?.orderFront(nil)
                    }
                }
            }
    }

    // MARK: – Layout

    private func repositionPanel(taskCount: Int) {
        guard let screen = NSScreen.main, let panel = panel else { return }

        let n = CGFloat(taskCount)
        let desiredH = n * rowH + max(0, n - 1) * rowGap + panelPad
        let maxH = screen.visibleFrame.height - screenMargin * 2
        let h = min(desiredH, maxH)

        let x = screen.visibleFrame.maxX - panelW - screenMargin
        let y = screen.visibleFrame.maxY - h - screenMargin
        let newFrame = NSRect(x: x, y: y, width: panelW, height: h)

        // Previously this jumped instantly (animate: false) while the
        // SwiftUI row stack animated itself with a 0.3s spring. Because
        // the window resize completed a full animation cycle ahead of
        // the content, the two were visibly out of sync — which is what
        // produced the jump in the list and the flash of square corners.
        // Animating the panel frame over roughly the same duration keeps
        // window bounds and content in lockstep the whole way through.
        if panel.isVisible {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.3
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(newFrame, display: true)
            }
        } else {
            panel.setFrame(newFrame, display: true, animate: false)
        }
    }
}
