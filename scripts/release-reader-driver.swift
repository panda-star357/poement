import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import Vision

// External, black-box verification driver for an isolated RELEASE Poement copy.
// It uses only Accessibility metadata, OS-level events and real window capture;
// no test hooks or test-only CLI are compiled into the release app.

func rlog(_ s: String) {
    print("RELEASE-READER \(s)")
    fflush(stdout)
}
func rfail(_ s: String) -> Never {
    rlog("FAIL \(s)")
    exit(1)
}
func rpass(_ s: String) -> Never {
    rlog("PASS \(s)")
    exit(0)
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 5 else {
    fputs("usage: release-reader-driver <pid> <outdir> <appearance> <caseName> <expected...> [--browser]\n", stderr)
    exit(2)
}
let pid = pid_t(args[0])!
let outDir = URL(fileURLWithPath: args[1], isDirectory: true)
let appearance = args[2]
let caseName = args[3]
let browserMode = args.contains("--browser")
let expected = args[4...].filter { $0 != "--browser" }
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

guard AXIsProcessTrusted() else {
    rlog("BLOCKED accessibility-not-trusted")
    exit(2)
}

func cgWindows(pid: pid_t, onScreenOnly: Bool) -> [[String: Any]] {
    var opts: CGWindowListOption = [.optionAll]
    if onScreenOnly { opts.insert(.optionOnScreenOnly) }
    let info = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] ?? []
    return info.filter { (($0[kCGWindowOwnerPID as String] as? Int) == Int(pid)) }
}
func boundsOf(_ w: [String: Any]) -> CGRect {
    let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    return CGRect(
        x: b["X"] as? Double ?? 0,
        y: b["Y"] as? Double ?? 0,
        width: b["Width"] as? Double ?? 0,
        height: b["Height"] as? Double ?? 0
    )
}
func isOnScreen(_ w: [String: Any]) -> Bool {
    ((w[kCGWindowIsOnscreen as String] as? Int) ?? 0) == 1
}
func winID(_ w: [String: Any]) -> CGWindowID {
    CGWindowID(w[kCGWindowNumber as String] as? Int ?? 0)
}
func layerOf(_ w: [String: Any]) -> Int {
    w[kCGWindowLayer as String] as? Int ?? 0
}
func sessionLocked() -> Bool {
    let screen = NSScreen.screens.first?.frame ?? .zero
    let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in info {
        let owner = w[kCGWindowOwnerName as String] as? String ?? ""
        if owner == "loginwindow", layerOf(w) >= 2000, boundsOf(w).width >= screen.width, boundsOf(w).height >= screen.height {
            return true
        }
    }
    return false
}
if sessionLocked() {
    rlog("BLOCKED session-locked case=\(caseName)")
    exit(2)
}

let src = CGEventSource(stateID: .hidSystemState)
func postMouse(_ type: CGEventType, _ p: CGPoint, button: CGMouseButton = .left) {
    guard let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
    e.post(tap: .cghidEventTap)
    usleep(50_000)
}
func postClick(_ p: CGPoint, right: Bool = false) {
    postMouse(.mouseMoved, p)
    postMouse(right ? .rightMouseDown : .leftMouseDown, p, button: right ? .right : .left)
    postMouse(right ? .rightMouseUp : .leftMouseUp, p, button: right ? .right : .left)
    usleep(120_000)
}
func postKey(_ code: CGKeyCode, flags: CGEventFlags = []) {
    if let d = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true) {
        d.flags = flags; d.post(tap: .cghidEventTap); usleep(70_000)
    }
    if let u = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false) {
        u.flags = flags; u.post(tap: .cghidEventTap); usleep(80_000)
    }
}
func spin(_ seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
}

// MARK: Accessibility helpers

func axValue(_ el: AXUIElement, _ attr: String) -> AnyObject? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, attr as CFString, &value) == .success else { return nil }
    return value
}
func axString(_ el: AXUIElement, _ attr: String) -> String? {
    axValue(el, attr) as? String
}
func axChildren(_ el: AXUIElement) -> [AXUIElement] {
    (axValue(el, kAXChildrenAttribute as String) as? [AXUIElement]) ?? []
}
func axFrame(_ el: AXUIElement) -> CGRect? {
    guard let pVal = axValue(el, kAXPositionAttribute as String),
          let sVal = axValue(el, kAXSizeAttribute as String),
          CFGetTypeID(pVal) == AXValueGetTypeID(), CFGetTypeID(sVal) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero
    var s = CGSize.zero
    guard AXValueGetValue(pVal as! AXValue, .cgPoint, &p), AXValueGetValue(sVal as! AXValue, .cgSize, &s) else { return nil }
    return CGRect(origin: p, size: s)
}
struct AXNode {
    let el: AXUIElement
    let role: String
    let title: String
    let value: String
    let frame: CGRect?
    let depth: Int
}
func axDump(_ el: AXUIElement, depth: Int = 0, maxDepth: Int = 10, into out: inout [AXNode]) {
    guard depth <= maxDepth, out.count < 6000 else { return }
    let role = axString(el, kAXRoleAttribute as String) ?? ""
    let title = axString(el, kAXTitleAttribute as String) ?? ""
    let value: String
    if let s = axValue(el, kAXValueAttribute as String) as? String { value = s }
    else if let n = axValue(el, kAXValueAttribute as String) as? NSNumber { value = n.stringValue }
    else { value = "" }
    out.append(AXNode(el: el, role: role, title: title, value: value, frame: axFrame(el), depth: depth))
    for child in axChildren(el) { axDump(child, depth: depth + 1, maxDepth: maxDepth, into: &out) }
}
let systemAX = AXUIElementCreateSystemWide()
func axElementAt(_ p: CGPoint) -> AXUIElement? {
    var el: AXUIElement?
    guard AXUIElementCopyElementAtPosition(systemAX, Float(p.x), Float(p.y), &el) == .success else { return nil }
    return el
}
func axParent(_ el: AXUIElement) -> AXUIElement? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, kAXParentAttribute as CFString, &value) == .success, let value else { return nil }
    guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}
func findMenuItemPoint(popup: CGRect, titles: [String]) -> (CGPoint, String)? {
    let minX = popup.minX, maxX = popup.maxX, minY = popup.minY, maxY = popup.maxY
    var y = minY + 3
    while y < maxY {
        var x = minX + 6
        while x < maxX {
            var el = axElementAt(CGPoint(x: x, y: y))
            for _ in 0..<5 {
                guard let e = el else { break }
                let role = axString(e, kAXRoleAttribute as String) ?? ""
                let title = axString(e, kAXTitleAttribute as String) ?? ""
                if role == (kAXMenuItemRole as String), titles.contains(where: { title.contains($0) }) {
                    if let f = axFrame(e) {
                        return (CGPoint(x: f.midX, y: f.midY), title)
                    }
                    return (CGPoint(x: x, y: y), title)
                }
                el = axParent(e)
            }
            x += 44
        }
        y += 7
    }
    return nil
}

let appAX = AXUIElementCreateApplication(pid)
func axWindows() -> [AXUIElement] {
    (axValue(appAX, kAXWindowsAttribute as String) as? [AXUIElement]) ?? []
}

// MARK: Window capture / crops / OCR

typealias CreateImageFn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
let cgHandle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)
let createImageSym = cgHandle.flatMap { dlsym($0, "CGWindowListCreateImage") }
func captureWindow(_ id: CGWindowID) -> CGImage? {
    guard let sym = createImageSym else { return nil }
    let fn = unsafeBitCast(sym, to: CreateImageFn.self)
    let optionIncludingWindow: UInt32 = 1 << 3
    let boundsIgnoreFraming: UInt32 = 1 << 0
    let bestResolution: UInt32 = 1 << 3
    return fn(.null, optionIncludingWindow, UInt32(id), boundsIgnoreFraming | bestResolution)?.takeRetainedValue()
}
func savePNG(_ cg: CGImage, to url: URL) -> Bool {
    let rep = NSBitmapImageRep(cgImage: cg)
    guard let data = rep.representation(using: .png, properties: [:]) else { return false }
    do { try data.write(to: url, options: .atomic); return true } catch { return false }
}
func pixelStats(_ cg: CGImage) -> (w: Int, h: Int, nonBg: Int, distinct: Int) {
    let rep = NSBitmapImageRep(cgImage: cg)
    let w = rep.pixelsWide, h = rep.pixelsHigh
    guard w > 0, h > 0 else { return (0, 0, 0, 0) }
    let bg = rep.colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB)
    func same(_ a: NSColor?, _ b: NSColor?) -> Bool {
        guard let a = a?.usingColorSpace(.sRGB), let b = b?.usingColorSpace(.sRGB) else { return false }
        return abs(a.redComponent - b.redComponent) < 0.04 && abs(a.greenComponent - b.greenComponent) < 0.04 && abs(a.blueComponent - b.blueComponent) < 0.04
    }
    var nonBg = 0
    var samples: [String: Int] = [:]
    for y in stride(from: 0, to: h, by: 2) {
        for x in stride(from: 0, to: w, by: 2) {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            if !same(c, bg) {
                nonBg += 1
                samples["\(Int(c.redComponent * 12))-\(Int(c.greenComponent * 12))-\(Int(c.blueComponent * 12))", default: 0] += 1
            }
        }
    }
    return (w, h, nonBg, samples.count)
}
func ocr(_ cg: CGImage) -> String {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    request.usesLanguageCorrection = false
    do { try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request]) } catch { return "" }
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " | ")
}
func normalize(_ s: String) -> String {
    s.lowercased().components(separatedBy: .whitespacesAndNewlines).joined()
}

// MARK: Locate isolated desktop card (desktop-level windows are in optionAll)

var card: [String: Any]?
let cardDeadline = Date().addingTimeInterval(8)
while Date() < cardDeadline {
    let ws = cgWindows(pid: pid, onScreenOnly: true).filter { w in
        let b = boundsOf(w)
        return b.width >= 120 && b.height >= 120 && winID(w) > 100
    }
    card = ws.max { boundsOf($0).width * boundsOf($0).height < boundsOf($1).width * boundsOf($1).height }
    if card != nil { break }
    spin(0.15)
}
guard let card else { rfail("case=\(caseName) no on-screen desktop card window for pid \(pid)") }
let cardBounds = boundsOf(card)
rlog("CARD case=\(caseName) appearance=\(appearance) pid=\(pid) id=\(winID(card)) layer=\(layerOf(card)) bounds=\(Int(cardBounds.minX)),\(Int(cardBounds.minY)),\(Int(cardBounds.width)),\(Int(cardBounds.height))")

// Bring card's owning app to the foreground through its own window click target?
// The desktop card is already on an unobstructed, isolated fixture position; the
// right-click below uses OS-level coordinates on this disposable copy.

func openFromContextMenu() {
    let click = CGPoint(x: cardBounds.minX + cardBounds.width * 0.72, y: cardBounds.minY + cardBounds.height * 0.62)
    postClick(click, right: true)
    spin(0.8)
    // Move the pointer away from the opened menu so no item is hovered;
    // otherwise the first Down key continues from the hovered row and the
    // number of Down presses becomes position-dependent.
    postMouse(.mouseMoved, CGPoint(x: 8, y: 8))
    spin(0.2)
    let menuWindows = cgWindows(pid: pid, onScreenOnly: true).filter { layerOf($0) >= 100 || winID($0) != winID(card) }
    rlog("MENU case=\(caseName) opened click=\(Int(click.x)),\(Int(click.y)) popupWindows=\(menuWindows.map { "\(winID($0)):l\(layerOf($0)):\(Int(boundsOf($0).minX)),\(Int(boundsOf($0).minY)),\(Int(boundsOf($0).width))x\(Int(boundsOf($0).height))" })")
    let targets = browserMode ? ["Open Library", "打开诗库"] : ["Read Full Poem", "展开全文阅读"]
    if let popup = menuWindows.max(by: { boundsOf($0).width * boundsOf($0).height < boundsOf($1).width * boundsOf($1).height }),
       let found = findMenuItemPoint(popup: boundsOf(popup), titles: targets) {
        rlog("MENU item case=\(caseName) title=\(found.1) point=\(Int(found.0.x)),\(Int(found.0.y))")
        postClick(found.0)
    } else {
        rlog("MENU fallback keyboard case=\(caseName) targets=\(targets)")
        let downs = browserMode ? 6 : 5
        for _ in 0..<downs { postKey(125); usleep(150_000) }
        postKey(36)
    }
}

func topLevelWindow() -> [String: Any]? {
    cgWindows(pid: pid, onScreenOnly: true).filter { w in
        let l = layerOf(w)
        let b = boundsOf(w)
        // Reader panel is a floating NSPanel (layer 3); browser is a normal
        // layer-0 titled window.  Menus/popovers at layer >= 100 are excluded.
        return l >= 0 && l < 100 && b.width >= 300 && b.height >= 250 && winID(w) != winID(card)
    }.max { boundsOf($0).width * boundsOf($0).height < boundsOf($1).width * boundsOf($1).height }
}
func waitTopWindow(timeout: Double = 5) -> [String: Any]? {
    let until = Date().addingTimeInterval(timeout)
    while Date() < until {
        if let w = topLevelWindow() { return w }
        spin(0.1)
    }
    return nil
}

openFromContextMenu()
guard let firstWindow = waitTopWindow(timeout: 6) else {
    let all = cgWindows(pid: pid, onScreenOnly: true).map { "\(winID($0)):l\(layerOf($0)):\(Int(boundsOf($0).width))x\(Int(boundsOf($0).height))" }
    rfail("case=\(caseName) top-level reader/browser window did not open; onScreen=\(all)")
}
let firstBounds = boundsOf(firstWindow)
rlog("OPEN case=\(caseName) windowID=\(winID(firstWindow)) bounds=\(Int(firstBounds.minX)),\(Int(firstBounds.minY)),\(Int(firstBounds.width)),\(Int(firstBounds.height)) browser=\(browserMode)")

// Find the AX window matching the opened CG window.
func findAXWindow(matching bounds: CGRect) -> AXUIElement? {
    var best: (AXUIElement, CGFloat)?
    for w in axWindows() {
        guard let f = axFrame(w) else { continue }
        let d = abs(f.minX - bounds.minX) + abs(f.minY - bounds.minY) + abs(f.width - bounds.width) + abs(f.height - bounds.height)
        if best == nil || d < best!.1 { best = (w, d) }
    }
    return best?.0
}
guard let axWin = findAXWindow(matching: firstBounds) else {
    rfail("case=\(caseName) no AX window for CG bounds \(firstBounds)")
}
var nodes: [AXNode] = []
axDump(axWin, into: &nodes)
let interesting = nodes.filter { !$0.value.isEmpty || !$0.title.isEmpty }
rlog("AX case=\(caseName) nodes=\(nodes.count) texts=\(interesting.prefix(14).map { "\($0.role):\($0.title.prefix(16)):\($0.value.prefix(16)):\($0.frame.map { "\(Int($0.minX)),\(Int($0.minY)),\(Int($0.width))x\(Int($0.height))" } ?? "nil")" })")

// Body text area: largest AXTextArea with substantial non-empty value.
func nodeFromElement(_ el: AXUIElement, depth: Int = 0) -> AXNode? {
    guard depth <= 6 else { return nil }
    let role = axString(el, kAXRoleAttribute as String) ?? ""
    let title = axString(el, kAXTitleAttribute as String) ?? ""
    let value: String
    if let s = axValue(el, kAXValueAttribute as String) as? String { value = s }
    else if let n = axValue(el, kAXValueAttribute as String) as? NSNumber { value = n.stringValue }
    else { value = "" }
    let node = AXNode(el: el, role: role, title: title, value: value, frame: axFrame(el), depth: depth)
    if role == (kAXTextAreaRole as String) || role == (kAXStaticTextRole as String) {
        if value.count > 20 { return node }
    }
    if let parent = axParent(el), let found = nodeFromElement(parent, depth: depth + 1) { return found }
    return node
}
func bodyTextArea(in ax: AXUIElement, windowBounds: CGRect) -> AXNode? {
    // Point queries first: the library browser's AX tree contains many hidden
    // table rows, while point queries reach the visible right-pane text view
    // directly.  Try reader-pane positions across the right half of the window.
    for fx in [0.72, 0.62, 0.82, 0.90, 0.55] {
        for fy in [0.50, 0.36, 0.64, 0.25, 0.75] {
            let p = CGPoint(x: windowBounds.minX + windowBounds.width * CGFloat(fx), y: windowBounds.minY + windowBounds.height * CGFloat(fy))
            if let el = axElementAt(p), let node = nodeFromElement(el) {
                if node.role == (kAXTextAreaRole as String), node.value.count > 20, (node.frame?.width ?? 0) > 10 {
                    return node
                }
            }
        }
    }
    var ns: [AXNode] = []
    axDump(ax, into: &ns)
    let areas = ns.filter { node -> Bool in
        guard node.role == (kAXTextAreaRole as String), node.value.count > 20 else { return false }
        let w = node.frame?.width ?? 0
        return w > 10
    }
    var best: AXNode? = nil
    var bestArea: CGFloat = -1
    for node in areas {
        let f = node.frame ?? .zero
        let area = f.width * f.height
        if area > bestArea { bestArea = area; best = node }
    }
    return best
}
func verifyBody(stage: String, requireWidth: Bool) -> (AXNode, CGRect, CGRect) {
    spin(0.35)
    guard let cw = topLevelWindow(), let full = captureWindow(winID(cw)) else {
        rfail("case=\(caseName) \(stage): window capture failed")
    }
    let currentAX = findAXWindow(matching: boundsOf(cw)) ?? axWin
    guard let area = bodyTextArea(in: currentAX, windowBounds: boundsOf(cw)), let f = area.frame else {
        var ns: [AXNode] = []
        axDump(currentAX, into: &ns)
        rfail("case=\(caseName) \(stage): no AX text area with text; window=\(winID(cw)) bounds=\(boundsOf(cw)) nodes=\(ns.prefix(12).map { "\($0.role):\($0.title.prefix(20)):\($0.value.prefix(20))" })")
    }
    let wb = boundsOf(cw)
    let scale = CGFloat(full.width) / max(1, wb.width)
    let cropRect = CGRect(
        x: floor((f.minX - wb.minX) * scale),
        y: floor((f.minY - wb.minY) * scale),
        width: ceil(f.width * scale),
        height: ceil(f.height * scale)
    ).integral.intersection(CGRect(x: 0, y: 0, width: full.width, height: full.height))
    guard cropRect.width > 20, cropRect.height > 20, let crop = full.cropping(to: cropRect) else {
        rfail("case=\(caseName) \(stage): body crop invalid \(cropRect) full=\(full.width)x\(full.height) ax=\(f) win=\(wb)")
    }
    let step = stage.replacingOccurrences(of: " ", with: "-")
    _ = savePNG(full, to: outDir.appendingPathComponent("\(caseName)-\(step)-window.png"))
    _ = savePNG(crop, to: outDir.appendingPathComponent("\(caseName)-\(step)-body.png"))
    let stats = pixelStats(crop)
    let text = ocr(crop)
    let norm = normalize(text)
    let missing = expected.filter { !norm.contains(normalize($0)) }
    let widthOK = !requireWidth || f.width >= 120
    rlog("BODY case=\(caseName) \(stage) windowID=\(winID(cw)) ax=\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width))x\(Int(f.height)) image=\(full.width)x\(full.height) crop=\(stats.w)x\(stats.h) nonBg=\(stats.nonBg) distinct=\(stats.distinct) textLen=\(area.value.count) widthOK=\(widthOK) missing=\(missing) ocr=[\(text.prefix(260))]")
    guard widthOK else { rfail("case=\(caseName) \(stage): text area zero/narrow width \(f.width)") }
    guard stats.nonBg > 150, stats.distinct > 4 else { rfail("case=\(caseName) \(stage): body crop visually blank nonBg=\(stats.nonBg) distinct=\(stats.distinct)") }
    guard missing.isEmpty else { rfail("case=\(caseName) \(stage): OCR missing \(missing) in [\(text.prefix(200))]") }
    return (area, f, wb)
}

if browserMode {
    _ = verifyBody(stage: "browser", requireWidth: true)
    rpass("case=\(caseName) browser body visible OCR ok appearance=\(appearance)")
}

let (_, firstFrame, _) = verifyBody(stage: "open1", requireWidth: true)

// Resize through public Accessibility API and confirm body reflows visibly.
let oldSize = axValue(axWin, kAXSizeAttribute as String)
if let sVal = oldSize, CFGetTypeID(sVal) == AXValueGetTypeID() {
    var sz = CGSize.zero
    if AXValueGetValue(sVal as! AXValue, .cgSize, &sz) {
        let target = CGSize(width: min(760, sz.width + 110), height: min(840, sz.height + 70))
        var newSize = target
        if let v = AXValueCreate(.cgSize, &newSize) {
            _ = AXUIElementSetAttributeValue(axWin, kAXSizeAttribute as CFString, v)
            spin(0.6)
            let (_, resizedFrame, _) = verifyBody(stage: "resized", requireWidth: true)
            guard resizedFrame.width > firstFrame.width + 40 else {
                rfail("case=\(caseName) resize did not widen body: before=\(firstFrame.width) after=\(resizedFrame.width)")
            }
        }
    }
}

// Close via the standard close button (or Cmd-W fallback), then reopen from the card menu.
var closed = false
if let closeNode = nodes.first(where: { $0.role == kAXButtonRole as String && (axString($0.el, kAXSubroleAttribute as String) ?? "") == "AXCloseButton" }) {
    let err = AXUIElementPerformAction(closeNode.el, kAXPressAction as CFString)
    if err == .success {
        let until = Date().addingTimeInterval(2.5)
        while Date() < until {
            if topLevelWindow() == nil { closed = true; break }
            spin(0.1)
        }
    }
}
if !closed {
    postKey(13, flags: .maskCommand)
    let until = Date().addingTimeInterval(2.5)
    while Date() < until {
        if topLevelWindow() == nil { closed = true; break }
        spin(0.1)
    }
}
guard closed else { rfail("case=\(caseName) could not close reader window before reopen") }
// Re-fetch the card window in case its bounds/visibility refreshed.
if let refreshed = cgWindows(pid: pid, onScreenOnly: true).filter({ boundsOf($0).width >= 120 && boundsOf($0).height >= 120 && winID($0) > 100 }).max(by: { boundsOf($0).width * boundsOf($0).height < boundsOf($1).width * boundsOf($1).height }) {
    _ = refreshed
}
openFromContextMenu()
if waitTopWindow(timeout: 6) == nil {
    let all = cgWindows(pid: pid, onScreenOnly: true).map { "\(winID($0)):l\(layerOf($0)):\(Int(boundsOf($0).minX)),\(Int(boundsOf($0).minY)),\(Int(boundsOf($0).width))x\(Int(boundsOf($0).height))" }
    let clip = NSPasteboard.general.string(forType: .string)?.prefix(30) ?? "nil"
    rfail("case=\(caseName) reader did not reopen from card menu; onScreen=\(all) clipboard=[\(clip)]")
}
_ = verifyBody(stage: "reopen", requireWidth: true)
rpass("case=\(caseName) release-full-reader body-visible OCR resize reopen appearance=\(appearance)")
