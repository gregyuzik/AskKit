#if os(macOS)

import AppKit
import Testing

@testable import AskUI

/// What is left to undo in the Mac's composer once its words are sent
/// (`AskSentTyping`).
@Suite(.hangBackstop) @MainActor struct AskSentTypingTests {
    /// The typing goes, and the change already on the window's own stack, which
    /// the field passes Undo on to, stays.
    @Test func sentWordsLeaveTheFieldsUndoAndTheWindowsStays() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        window.contentView?.addSubview(field)
        let windows = try #require(window.undoManager)
        windows.groupsByEvent = false
        windows.beginUndoGrouping()
        windows.registerUndo(withTarget: field) { $0.tag = 1 }
        windows.endUndoGrouping()

        #expect(window.makeFirstResponder(field))
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText("Can I lend it?", replacementRange: NSRange(location: NSNotFound, length: 0))
        let typing = try #require(editor.undoManager)
        #expect(typing !== windows)
        #expect(typing.canUndo)

        AskSentTyping.forget(in: windows)
        #expect(windows.canUndo)
        typing.undo()
        #expect(field.tag == 1, "The field's Undo is the window's now, the first time.")
    }

    /// With no field in the focus, the window's stack is the only one, and
    /// nothing is taken off it.
    @Test func aWindowWithNoFieldFocusedKeepsItsStack() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let windows = try #require(window.undoManager)
        windows.groupsByEvent = false
        windows.beginUndoGrouping()
        windows.registerUndo(withTarget: window) { _ in }
        windows.endUndoGrouping()
        AskSentTyping.forget(in: windows)
        #expect(windows.canUndo)
        AskSentTyping.forget(in: nil)
    }
}

#endif
