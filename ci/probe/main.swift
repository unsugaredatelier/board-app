import SwiftUI
import AppKit

struct Probe: View {
    @Environment(\.backgroundProminence) var p
    let n: String
    var body: some View {
        let _ = print("PROM", n, p == .increased)
        Text("C prominence").foregroundStyle(p == .increased ? Color.white : Color.black)
    }
}
struct Quiet: NSViewRepresentable {
    final class V: NSView {
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); DispatchQueue.main.async { self.apply() } }
        override func layout() { super.layout(); apply() }
        func apply() {
            var v: NSView? = self
            while let s = v, !(s is NSTableView) { v = s.superview }
            guard let t = v as? NSTableView else { print("NOTABLE"); return }
            if t.selectionHighlightStyle != .none { print("STYLE was", t.selectionHighlightStyle.rawValue); t.selectionHighlightStyle = .none }
        }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { v.apply() }
}
struct Rows: View {
    let mode: Int
    @State var sel: Set<Int> = [1,2,3,4]
    @State var tick = 0
    var body: some View {
        NavigationSplitView {
            List(selection: $sel) {
                Text("A default").tag(1)
                Text("B primary").foregroundStyle(.primary).tag(2)
                Probe(n: "m\(mode)").tag(3)
                Text("D black").foregroundStyle(Color.black).tag(4)
                    .listRowBackground(mode == 1 ? RoundedRectangle(cornerRadius: 6).fill(Color.green) : nil)
                Text("E unselected \(tick)").tag(5)
                DisclosureGroup("F group") { Text("G child").tag(7) }.tag(6)
            }
            .listStyle(.sidebar)
            .tint(.black)
            .background { if mode == 2 { Color.clear } }
            .overlay { EmptyView() }
            .modifier(QuietRows(on: mode == 2))
        } detail: { Text("mode \(mode)") }
        .frame(width: 420, height: 260)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { tick += 1; if mode == 2 { sel = [2,3,4,5] } } }
    }
}
struct QuietRows: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.safeAreaInset(edge: .bottom) { Finder2().frame(height: 1) } } else { content }
    }
}
/// Finds the list's table from outside the rows: nearest table under the closest common ancestor.
struct Finder2: NSViewRepresentable {
    final class V: NSView {
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); DispatchQueue.main.async { self.apply() } }
        func find(_ v: NSView) -> NSTableView? {
            if let t = v as? NSTableView { return t }
            for s in v.subviews { if let t = find(s) { return t } }
            return nil
        }
        func apply() {
            var a = superview
            while let s = a { if let t = find(s) { print("FOUND was", t.selectionHighlightStyle.rawValue); t.selectionHighlightStyle = .none; return }; a = s.superview }
            print("NOTFOUND")
        }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}
final class D: NSObject, NSApplicationDelegate {
    var ws: [NSWindow] = []
    func applicationDidFinishLaunching(_ n: Notification) {
        setvbuf(stdout, nil, _IONBF, 0)
        for m in 0..<3 {
            let w = NSWindow(contentRect: NSRect(x: 60 + m*30, y: 60 + m*30, width: 420, height: 260), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: Rows(mode: m)); ws.append(w); w.orderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        func shot(_ w: NSWindow, _ name: String) {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-t", "jpg", "-l", "\(w.windowNumber)", "/tmp/probe-\(name).jpg"]; try? p.run(); p.waitUntilExit()
        }
        func table(_ v: NSView) -> NSTableView? { (v as? NSTableView) ?? v.subviews.lazy.compactMap(table).first }
        var t = 4.0
        for (i, w) in ws.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                w.makeKeyAndOrderFront(nil)
                if let tb = table(w.contentView!) { w.makeFirstResponder(tb); print("m\(i) key", w.isKeyWindow, "active", NSApp.isActive, "style", tb.selectionHighlightStyle.rawValue, "rows", tb.selectedRowIndexes.count)
                    for r in tb.selectedRowIndexes { print("  row", r, tb.rowView(atRow: r, makeIfNecessary: false)?.isEmphasized as Any) } }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + t + 1.5) { shot(w, "m\(i)-focus") }
            DispatchQueue.main.asyncAfter(deadline: .now() + t + 2) { w.makeFirstResponder(nil) }
            DispatchQueue.main.asyncAfter(deadline: .now() + t + 3) { shot(w, "m\(i)-nofocus") }
            t += 4
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t + 1) { exit(0) }
    }
}
let app = NSApplication.shared
let d = D()
app.delegate = d
app.setActivationPolicy(.regular)
app.run()
