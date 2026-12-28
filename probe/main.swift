import SwiftUI
import AppKit

enum Palette { static let accent = Color.red; static let ink3 = Color.gray }

final class Model: ObservableObject { @Published var text = "" }

struct OldField: View {
    @Binding var text: String
    @FocusState private var focused: Bool
    var body: some View {
        TextField("", text: $text, axis: .vertical).textFieldStyle(.plain).focused($focused).onAppear { focused = true }
    }
}

struct Host: View {
    @ObservedObject var model: Model
    let new: Bool
    var body: some View {
        // The same handlers the board puts around its cards.
        ZStack {
            if new { CardTextEditor(text: $model.text) } else { OldField(text: $model.text) }
        }
        .frame(width: 200, height: 200)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {}
        .contextMenu { Button("x") {} }
        .accessibilityElement(children: .combine)
        .onDeleteCommand {}
        .onKeyPress(.escape) { .handled }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
func spin(_ s: Double) {
    let end = Date().addingTimeInterval(s)
    while Date() < end {
        if let e = app.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) { app.sendEvent(e) }
    }
}
func key(_ w: NSWindow, _ chars: String, _ code: UInt16) {
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        w.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: w.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                     isARepeat: false, keyCode: code)!)
    }
    spin(0.3)
}
app.finishLaunching()
for new in [false, true] {
    let model = Model()
    let w = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 240, height: 240), styleMask: [.titled], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.contentView = NSHostingView(rootView: Host(model: model, new: new))
    app.activate(ignoringOtherApps: true)
    w.makeKeyAndOrderFront(nil)
    spin(2)
    print(new ? "NEW" : "OLD", "key window:", w.isKeyWindow, "responder:", w.firstResponder.map { String(describing: type(of: $0)) } ?? "nil")
    key(w, "a", 0); key(w, "\r", 36); key(w, "b", 11)
    print(new ? "NEW" : "OLD", "text:", model.text.debugDescription, "responder after:", w.firstResponder.map { String(describing: type(of: $0)) } ?? "nil")
    w.close()
}
