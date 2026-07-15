import AppKit
import SwiftUI

struct ScrollWheelView: NSViewRepresentable {
    let onScroll: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> Impl { Impl(onScroll: onScroll) }
    func updateNSView(_ view: Impl, context: Context) { view.onScroll = onScroll }

    class Impl: NSView {
        var onScroll: (CGFloat, Bool) -> Void
        private var lastLegacyScrollTimestamp: TimeInterval?
        private var legacyInertiaVelocity: CGFloat = 0
        private var pendingEndTimer: Timer?
        private var inertiaStartTimer: Timer?
        private var inertiaTimer: Timer?

        init(onScroll: @escaping (CGFloat, Bool) -> Void) {
            self.onScroll = onScroll
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }

        deinit {
            pendingEndTimer?.invalidate()
            inertiaStartTimer?.invalidate()
            inertiaTimer?.invalidate()
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            return event.type == .scrollWheel ? self : nil
        }

        override func scrollWheel(with event: NSEvent) {
            let delta = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY)
                ? event.scrollingDeltaX
                : event.scrollingDeltaY

            pendingEndTimer?.invalidate()
            pendingEndTimer = nil

            if event.momentumPhase != [] {
                cancelSyntheticInertia()
                onScroll(delta, hasEnded(event.momentumPhase))
                return
            }

            if event.phase == [] {
                cancelSyntheticInertia()
                updateLegacyInertiaVelocity(with: delta, timestamp: event.timestamp)
                onScroll(delta, false)
                scheduleSyntheticInertia()
                return
            }

            cancelSyntheticInertia()
            onScroll(delta, false)
            if hasEnded(event.phase) {
                scheduleEndAfterNativeScroll()
            }
        }

        private func hasEnded(_ phase: NSEvent.Phase) -> Bool {
            phase.contains(.ended) || phase.contains(.cancelled)
        }

        private func updateLegacyInertiaVelocity(with delta: CGFloat, timestamp: TimeInterval) {
            let interval: TimeInterval
            if let lastLegacyScrollTimestamp, timestamp - lastLegacyScrollTimestamp <= 0.15 {
                interval = max(1.0 / 60.0, timestamp - lastLegacyScrollTimestamp)
            } else {
                interval = 0.08
                legacyInertiaVelocity = 0
            }

            let velocity = max(-90, min(90, delta / CGFloat(interval)))
            legacyInertiaVelocity = legacyInertiaVelocity * velocity < 0
                ? velocity
                : legacyInertiaVelocity * 0.35 + velocity * 0.65
            lastLegacyScrollTimestamp = timestamp
        }

        private func scheduleEndAfterNativeScroll() {
            let timer = Timer(timeInterval: 0.05, repeats: false) { [weak self] timer in
                guard let self, self.pendingEndTimer === timer else { return }
                self.pendingEndTimer = nil
                self.onScroll(0, true)
            }
            pendingEndTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        private func scheduleSyntheticInertia() {
            let timer = Timer(timeInterval: 0.08, repeats: false) { [weak self] timer in
                guard let self, self.inertiaStartTimer === timer else { return }
                self.inertiaStartTimer = nil
                self.startSyntheticInertia()
            }
            inertiaStartTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        private func startSyntheticInertia() {
            guard abs(legacyInertiaVelocity) >= 0.5 else {
                onScroll(0, true)
                return
            }

            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
                guard let self, self.inertiaTimer === timer else { return }
                self.onScroll(self.legacyInertiaVelocity / 60, false)
                self.legacyInertiaVelocity *= 0.86

                if abs(self.legacyInertiaVelocity) < 0.5 {
                    timer.invalidate()
                    self.inertiaTimer = nil
                    self.legacyInertiaVelocity = 0
                    self.onScroll(0, true)
                }
            }
            inertiaTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        private func cancelSyntheticInertia() {
            inertiaStartTimer?.invalidate()
            inertiaStartTimer = nil
            inertiaTimer?.invalidate()
            inertiaTimer = nil
        }
    }
}
