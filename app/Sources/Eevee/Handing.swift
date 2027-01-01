import AppKit
import Carbon.HIToolbox

struct Receipts {
    static let quiet = 0.2, longest = 8.0, failed = 0.5
    var began: Double
    var pressed: Double?
    var lost = false
    var couldNotPress = false
    private(set) var reads: [Double] = []

    mutating func read(at now: Double) { reads.append(now) }
    var taken: Double? { pressed.flatMap { at in reads.last { $0 >= at } } }

    func over(at now: Double) -> Bool {
        if lost { return true }
        if let taken, now - taken >= Self.quiet { return true }
        return now - began >= (couldNotPress ? Self.failed : Self.longest)
    }
}

private final class Promise: NSObject, NSPasteboardTypeOwner, @unchecked Sendable {
    private let lock = NSLock()
    private let text: String
    private var kept = Receipts(began: CACurrentMediaTime())
    private var done = false

    init(_ text: String) { self.text = text }

    var receipts: Receipts { lock.withLock { kept } }
    func pressing() { lock.withLock { kept.pressed = CACurrentMediaTime() } }
    func couldNotPress() { lock.withLock { kept.couldNotPress = true } }
    func finish() { lock.withLock { done = true } }

    func pasteboard(_ sender: NSPasteboard, provideDataForType type: NSPasteboard.PasteboardType) {
        if type == .string { lock.withLock { kept.read(at: CACurrentMediaTime()) } }
        sender.setString(type == .string ? text : "", forType: type)
    }

    func pasteboardChangedOwner(_ sender: NSPasteboard) { lock.withLock { if !done { kept.lost = true } } }
}

@MainActor
final class Handing {
    enum End: Equatable { case taken, left, lost }

    private static var now: [NSPasteboard.Name: Handing] = [:]
    private let board: NSPasteboard, text: String, kept: [NSPasteboardItem]
    private var promise: Promise
    private var count = 0
    private var end: End?

    private init(_ text: String, _ board: NSPasteboard) { (self.text, self.board, kept, promise) = (text, board, Selected.copies(of: board), Promise(text)) }

    static func paste(_ text: String, on board: NSPasteboard = .general, press: (_ now: () -> Bool) async -> Bool) async -> End {
        while now[board.name] != nil { try? await Task.sleep(for: .milliseconds(15)) }
        let one = Handing(text, board)
        now[board.name] = one
        defer { if now[board.name] === one { now[board.name] = nil } }
        one.offer()
        try? await Task.sleep(for: .milliseconds(30))
        if await !press({ one.pressing() }) { one.promise.couldNotPress() }
        while one.end == nil, !one.promise.receipts.over(at: CACurrentMediaTime()) { try? await Task.sleep(for: .milliseconds(15)) }
        return one.settle()
    }

    private func offer() { count = board.declareTypes([.string] + Selected.passing + [NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")], owner: promise) }

    private func pressing() -> Bool {
        let sofar = promise.receipts
        guard !sofar.lost, board.changeCount == count else { return false }
        if !sofar.reads.isEmpty {
            promise.finish()
            promise = Promise(text)
            offer()
        }
        promise.pressing()
        return true
    }

    @discardableResult private func settle() -> End {
        if let end { return end }
        let receipts = promise.receipts
        promise.finish()
        guard !receipts.lost, board.changeCount == count else { end = .lost; return .lost }
        let now: End = receipts.taken != nil ? .taken : .left
        end = now
        board.clearContents()
        if now == .left { board.setString(text, forType: .string) } else if !kept.isEmpty { board.writeObjects(kept) }
        return now
    }

    static func command(_ key: Int, in front: NSRunningApplication?, _ now: () -> Bool = { true }) async -> Bool {
        for _ in 0..<40 where CGEventSource.flagsState(.combinedSessionState).intersection([.maskControl, .maskAlternate, .maskShift]) != [] { try? await Task.sleep(for: .milliseconds(25)) }
        guard front == nil || NSWorkspace.shared.frontmostApplication == front, now() else { return false }
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down) else { return false }
            e.flags = .maskCommand
            e.post(tap: .cghidEventTap)
            if down { try? await Task.sleep(for: .milliseconds(30)) }
        }
        return true
    }
}
