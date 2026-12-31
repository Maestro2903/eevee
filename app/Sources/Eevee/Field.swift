import AppKit
import SwiftUI

struct InputBox: View {
    let label: String
    var prompt = ""
    @Binding var text: String
    var secret = false
    var showsLabel = true
    var code = false
    var problem: String?
    var good = false
    var onPaste: ((String) -> Bool)?
    var onSubmit: () -> Void = {}
    @State private var seen = false
    @State private var over = false
    @State private var focused = false

    static func tidy(_ text: String) -> String { text.components(separatedBy: .whitespacesAndNewlines).joined() }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsLabel { Text(label).font(.ui(13, .medium)).onTapGesture { focused = true } }
            HStack(spacing: 4) {
                NativeField(label: label, prompt: prompt, text: $text, focused: $focused, hidden: secret && !seen, mono: code || secret && seen, clean: clean, submit: onSubmit)
                    .id(secret && !seen).frame(maxWidth: .infinity, maxHeight: .infinity)
                if good { Icon("checkmark", size: 13).foregroundStyle(Color.allowed).padding(.horizontal, 6).transition(.fluid(from: 0.6)).accessibilityLabel("Looks right") }
                if text.isEmpty {
                    if code || secret { Button("Paste", action: paste).buttonStyle(.plain).fontWeight(.medium).padding(.horizontal, 8).frame(maxHeight: .infinity).contentShape(.rect) }
                } else if code || secret {
                    if secret { IconButton(seen ? "eye_off" : "eye", seen ? "Hide it" : "Show it", size: 15) { seen.toggle(); focused = true } }
                    IconButton("dismiss", "Clear", size: 13) { text = ""; focused = true }
                }
            }
            .padding(.trailing, 4).frame(height: 38)
            .background(Color.page, in: .rect(cornerRadius: 10, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(edge, lineWidth: focused || problem != nil ? 1.5 : 1).allowsHitTesting(false) }
            .onHover { over = $0 }
            if let problem { Text(problem).font(.ui(12.5)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).transition(.opacity) }
        }
        .animation(.quick, value: focused).animation(.quick, value: over).animation(.fluid, value: problem).animation(.quick, value: good).animation(.quick, value: text.isEmpty)
        .onChange(of: text.isEmpty) { if text.isEmpty { seen = false } }
    }

    private func clean(_ old: String, _ new: String) -> String? {
        guard code || secret else { return nil }
        if new.count > old.count + 8, onPaste?(new) == true { return "" }
        let tidy = Self.tidy(new)
        return tidy == new ? nil : tidy
    }

    private var edge: Color { problem != nil ? .red.opacity(0.75) : focused ? Color.marker : over ? .primary.opacity(0.28) : .hairline }

    private func paste() {
        focused = true
        guard let given = NSPasteboard.general.string(forType: .string), !given.isEmpty else { return }
        if onPaste?(given) != true { text = Self.tidy(given) }
    }
}

struct BareField: View {
    let label: String
    @Binding var text: String
    @State private var focused = false

    var body: some View {
        NativeField(label: label, prompt: "", text: $text, focused: $focused, hidden: false, mono: false, clean: { _, _ in nil }, submit: {}).padding(.leading, -10).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct NativeField: NSViewRepresentable {
    let label, prompt: String
    @Binding var text: String
    @Binding var focused: Bool
    let hidden, mono: Bool
    let clean: (String, String) -> String?
    let submit: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field: NSTextField = hidden ? HiddenField() : ShownField()
        field.delegate = context.coordinator
        (field.isBordered, field.isBezeled, field.drawsBackground, field.focusRingType) = (false, false, false, .none)
        (field.usesSingleLineMode, field.maximumNumberOfLines) = (true, 1)
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.isAutomaticTextCompletionEnabled = false
        field.setAccessibilityLabel(label)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .vertical)
        (field as? Focusing)?.took = { [weak c = context.coordinator] in c?.focus(true) }
        field.stringValue = text
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.now = self
        let font = mono && !text.isEmpty ? NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular) : NSFont(name: "Geist", size: 14) ?? .systemFont(ofSize: 14)
        if field.font != font { field.font = font }
        if field.stringValue != text { field.stringValue = text; context.coordinator.last = text }
        field.isEnabled = enabled
        field.placeholderAttributedString = NSAttributedString(string: prompt, attributes: [.font: NSFont(name: "Geist", size: 14) ?? .systemFont(ofSize: 14), .foregroundColor: scheme == .dark ? NSColor.white.withAlphaComponent(0.36) : NSColor.black.withAlphaComponent(0.36)])
        if focused, field.currentEditor() == nil {
            Task { @MainActor in
                guard context.coordinator.now.focused, field.currentEditor() == nil, let window = field.window else { return }
                window.makeFirstResponder(field)
                field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
            }
        }
    }

    func sizeThatFits(_ size: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        CGSize(width: min(size.width.map { $0.isFinite ? $0 : 200 } ?? 200, 2000), height: min(size.height.map { $0.isFinite ? $0 : 38 } ?? 38, 38))
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var now: NativeField
        var last: String

        init(_ field: NativeField) { (now, last) = (field, field.text) }

        func focus(_ on: Bool) { if now.focused != on { Task { @MainActor in if self.now.focused != on { self.now.focused = on } } } }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            let new = field.stringValue
            if let better = now.clean(last, new) {
                if better.isEmpty, !InputBox.tidy(new).isEmpty { last = now.text; field.stringValue = now.text; return }
                field.stringValue = better
            }
            last = field.stringValue
            now.text = field.stringValue
        }

        func controlTextDidEndEditing(_ note: Notification) { focus(false) }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            now.submit()
            return true
        }
    }
}

@MainActor private protocol Focusing: AnyObject { var took: (() -> Void)? { get set } }

private final class ShownField: NSTextField, Focusing {
    var took: (() -> Void)?
    override class var cellClass: AnyClass? { get { ShownCell.self } set {} }
    override func becomeFirstResponder() -> Bool { let yes = super.becomeFirstResponder(); if yes { took?() }; return yes }
}

private final class HiddenField: NSSecureTextField, Focusing {
    var took: (() -> Void)?
    override class var cellClass: AnyClass? { get { HiddenCell.self } set {} }
    override func becomeFirstResponder() -> Bool { let yes = super.becomeFirstResponder(); if yes { took?() }; return yes }
}

private func middle(_ box: NSRect, _ font: NSFont?) -> NSRect {
    let font = font ?? .systemFont(ofSize: 14), tall = ceil(font.ascender - font.descender + font.leading) + 2
    return NSRect(x: box.minX + 10, y: box.minY + max(0, (box.height - tall) / 2) + (font.isFixedPitch ? 0 : 1), width: max(0, box.width - 12), height: min(tall, box.height))
}

private final class ShownCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect { middle(rect, font) }
    override func edit(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?) { super.edit(withFrame: middle(rect, font), in: view, editor: editor, delegate: delegate, event: event) }
    override func select(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) { super.select(withFrame: middle(rect, font), in: view, editor: editor, delegate: delegate, start: start, length: length) }
}

private final class HiddenCell: NSSecureTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect { middle(rect, font) }
    override func edit(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?) { super.edit(withFrame: middle(rect, font), in: view, editor: editor, delegate: delegate, event: event) }
    override func select(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) { super.select(withFrame: middle(rect, font), in: view, editor: editor, delegate: delegate, start: start, length: length) }
}
