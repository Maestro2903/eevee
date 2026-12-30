import AppKit

@MainActor
final class Everywhere {
    static let behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

    private let current: () -> NSPanel?
    private let replace: (NSPanel) -> Void
    private let make: () -> NSPanel
    private let lost: @MainActor (NSPanel) -> Bool
    private var looking: Task<Void, Never>?

    init(_ current: @escaping () -> NSPanel?, replace: @escaping (NSPanel) -> Void, make: @escaping () -> NSPanel,
         lost: @escaping @MainActor (NSPanel) -> Bool = { $0.isVisible && !$0.isOnActiveSpace }) {
        (self.current, self.replace, self.make, self.lost) = (current, replace, make, lost)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(moved), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    func show() {
        current()?.orderFrontRegardless()
        mend()
        moved()
    }

    @objc private func moved() {
        looking?.cancel()
        looking = Task { [weak self] in
            for wait in [0.06, 0.3] {
                try? await Task.sleep(for: .seconds(wait))
                if Task.isCancelled { return }
                self?.mend()
            }
        }
    }

    func mend() {
        guard let old = current(), lost(old) else { return }
        let new = make(), view = old.contentView, typing = old.isKeyWindow
        new.setFrame(old.frame, display: false)
        new.level = old.level
        new.ignoresMouseEvents = old.ignoresMouseEvents
        old.contentView = nil
        new.contentView = view
        replace(new)
        new.orderFrontRegardless()
        if typing { new.makeKey() }
        old.orderOut(nil)
        Brain.note("\(new.title) was missing from this space, so its window was replaced")
    }
}
