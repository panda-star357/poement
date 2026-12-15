import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

// MARK: - Real desktop window / OS event live selection verification (1.7.1 §8)

private let liveSource = CGEventSource(stateID: .hidSystemState)

private func liveLog(_ message: String) {
    print("DESKTOP-SELECTION-LIVE \(message)")
    fflush(stdout)
}

private func liveFail(_ message: String) -> Never {
    liveLog("FAIL \(message)")
    exit(1)
}

private func livePass(_ message: String) -> Never {
    liveLog("PASS \(message)")
    exit(0)
}

private func liveScreenHeight() -> CGFloat {
    NSScreen.screens.first?.frame.maxY ?? 1152
}

private func liveCGPoint(_ appKitScreen: NSPoint) -> CGPoint {
    CGPoint(x: appKitScreen.x, y: liveScreenHeight() - appKitScreen.y)
}

private func livePostMouse(_ type: CGEventType, _ appKitScreen: NSPoint, button: CGMouseButton = .left, clickCount: Int64 = 1) {
    guard let event = CGEvent(
        mouseEventSource: liveSource,
        mouseType: type,
        mouseCursorPosition: liveCGPoint(appKitScreen),
        mouseButton: button
    ) else { return }
    event.setIntegerValueField(.mouseEventClickState, value: clickCount)
    event.post(tap: .cghidEventTap)
    usleep(40_000)
}

private func livePostKey(_ code: CGKeyCode) {
    if let down = CGEvent(keyboardEventSource: liveSource, virtualKey: code, keyDown: true) {
        down.post(tap: .cghidEventTap)
        usleep(50_000)
    }
    if let up = CGEvent(keyboardEventSource: liveSource, virtualKey: code, keyDown: false) {
        up.post(tap: .cghidEventTap)
        usleep(60_000)
    }
}

private func livePostScroll(_ wheel1: Int32, at appKitScreen: NSPoint) {
    livePostMouse(.mouseMoved, appKitScreen)
    if let event = CGEvent(scrollWheelEvent2Source: liveSource, units: .pixel, wheelCount: 1, wheel1: wheel1, wheel2: 0, wheel3: 0) {
        event.post(tap: .cghidEventTap)
        usleep(60_000)
    }
}

private func liveViewToScreen(_ view: NSView, _ point: NSPoint, window: NSWindow) -> NSPoint {
    let winPoint = view.convert(point, to: nil)
    return window.convertToScreen(NSRect(origin: winPoint, size: .zero)).origin
}

private func liveGlyphScreenPoint(body: OutlinedTextView?, vertical: VerticalPoemView?, window: NSWindow, charIndex: Int, before: Bool) -> NSPoint? {
    if let vertical, !vertical.isHidden, let box = vertical.testingBodyGlyphBoxes.first(where: { charIndex >= $0.charIndex && charIndex < $0.charIndex + $0.charLength }) {
        let p = NSPoint(
            x: box.rect.midX,
            y: before ? box.rect.midY + box.rect.height * 0.28 : box.rect.midY - box.rect.height * 0.28
        )
        return liveViewToScreen(vertical, p, window: window)
    }
    if let body, let rect = body.testingGlyphRect(forCharacterIndex: charIndex) {
        let p = NSPoint(x: before ? rect.minX + 1.5 : rect.maxX - 1.5, y: rect.midY)
        return liveViewToScreen(body, p, window: window)
    }
    return nil
}

private func liveGlyphCenter(body: OutlinedTextView?, vertical: VerticalPoemView?, window: NSWindow, charIndex: Int) -> NSPoint? {
    if let vertical, !vertical.isHidden, let box = vertical.testingBodyGlyphBoxes.first(where: { charIndex >= $0.charIndex && charIndex < $0.charIndex + $0.charLength }) {
        return liveViewToScreen(vertical, NSPoint(x: box.rect.midX, y: box.rect.midY), window: window)
    }
    if let body, let center = body.testingGlyphCenter(forCharacterIndex: charIndex) {
        return liveViewToScreen(body, center, window: window)
    }
    return nil
}

/// Native click count sequence delivered as OS-level mouse events (the
/// system click-state field is what AppKit turns into NSEvent.clickCount).
private func liveMultiClick(at point: NSPoint, count: Int) {
    livePostMouse(.mouseMoved, point)
    for click in 1...max(1, count) {
        livePostMouse(.leftMouseDown, point, clickCount: Int64(click))
        livePostMouse(.leftMouseUp, point, clickCount: Int64(click))
        usleep(15_000)
    }
}

/// Drag while the third click is held down, without releasing the mouse.
private func liveThirdClickDragInProgress(from start: NSPoint, to end: NSPoint, steps: Int = 12) {
    for i in 1...steps {
        let t = CGFloat(i) / CGFloat(steps)
        let p = NSPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
        livePostMouse(.leftMouseDragged, p, clickCount: 3)
    }
}

private func liveDrag(from start: NSPoint, to end: NSPoint, steps: Int = 10) {
    livePostMouse(.mouseMoved, start)
    livePostMouse(.leftMouseDown, start)
    for i in 1...steps {
        let t = CGFloat(i) / CGFloat(steps)
        let p = NSPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
        livePostMouse(.leftMouseDragged, p)
    }
    livePostMouse(.leftMouseUp, end)
}

private func liveCaptureRegion(window: NSWindow, to url: URL, padding: CGFloat = 12) {
    // Capture this isolated window through the window server.  The live test
    // raises the isolated copy above unrelated user windows so OS events reach
    // it, and captures only the app window pixels to avoid unrelated content.
    if let img = uiCaptureWindowImage(window), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
        try? savePNG(rep, to: url)
    }
}

private func liveWindowImageID(_ id: CGWindowID, to url: URL) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-l", String(id), url.path]
    try? p.run()
    p.waitUntilExit()
}

private struct LiveWindowInfo {
    let id: CGWindowID
    let owner: String
    let name: String
    let layer: Int
    let bounds: CGRect
}

private func liveDictionaryWindows() -> [LiveWindowInfo] {
    let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    var out: [LiveWindowInfo] = []
    for w in info {
        let owner = w[kCGWindowOwnerName as String] as? String ?? ""
        let name = w[kCGWindowName as String] as? String ?? ""
        let ownerLower = owner.lowercased()
        let nameLower = name.lowercased()
        let isDict = ownerLower.contains("dictionary") || owner.contains("词典") || owner.contains("辭典")
            || nameLower.contains("dictionary") || name.contains("词典") || name.contains("辭典")
            || ownerLower.contains("look up") || nameLower.contains("look up")
        guard isDict else { continue }
        let layer = w[kCGWindowLayer as String] as? Int ?? 0
        let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
        let rect = CGRect(
            x: b["X"] as? Double ?? 0,
            y: b["Y"] as? Double ?? 0,
            width: b["Width"] as? Double ?? 0,
            height: b["Height"] as? Double ?? 0
        )
        if rect.width > 20, rect.height > 20 {
            out.append(LiveWindowInfo(
                id: CGWindowID(w[kCGWindowNumber as String] as? Int ?? 0),
                owner: owner, name: name, layer: layer, bounds: rect
            ))
        }
    }
    return out
}

private func liveOCRFile(_ url: URL) -> String {
    guard let image = NSImage(contentsOf: url), let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return "" }
    return readerOCR(rep)
}

/// Opens the real popup menu at `appKitScreen` via OS-level right-click, captures
/// it (when imageURL provided), then either clicks item index via OS-level click
/// or dismisses with Esc.  Runs on timers that fire during NSMenu tracking.
private func liveCapturePopupDictionary(to url: URL) -> (popover: Bool, pixels: Int, ocr: String) {
    let popover = NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
    guard let popover else { return (false, 0, "") }
    let f = popover.frame
    // Crop the popover's opaque interior (inside rounded corners and above the arrow).
    let x = max(0, f.minX + 28)
    let cgY = max(0, liveScreenHeight() - f.maxY + 28)
    let w = f.width - 56
    let h = f.height - 76
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-R", "\(Int(x)),\(Int(cgY)),\(Int(w)),\(Int(h))", url.path]
    try? p.run()
    p.waitUntilExit()
    guard let img = NSImage(contentsOf: url), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else {
        return (true, 0, "")
    }
    return (true, uiVisiblePixelCount(rep), readerOCR(rep))
}

private func liveDismissLookupPopover() {
    for _ in 0..<3 {
        let anyPopover = NSApp.windows.contains(where: { $0.isVisible && String(describing: type(of: $0)).contains("Popover") })
        if !anyPopover { return }
        livePostKey(53)
        uiPump(0.35)
    }
    // Fallback: click a non-text corner of the isolated card.
    let corner = NSPoint(x: 8, y: 8)
    livePostMouse(.mouseMoved, corner)
    livePostMouse(.leftMouseDown, corner)
    livePostMouse(.leftMouseUp, corner)
    uiPump(0.3)
}

private func liveSelectionMenu(
    at appKitScreen: NSPoint,
    itemCount: Int,
    itemIndex: Int?,
    imageURL: URL?,
    captureOnly: Bool = false,
    completion: @escaping (_ image: NSBitmapImageRep?) -> Void
) {
    var captured: NSBitmapImageRep?
    var fired = false
    let timer = Timer(timeInterval: 0.75, repeats: false) { _ in
        guard !fired else { return }
        fired = true
        captured = uiCaptureRealMenuImage()
        if let image = captured, let imageURL { try? savePNG(image, to: imageURL) }
        let popup = NSApp.windows.first(where: {
            $0.isVisible && String(describing: type(of: $0)).contains("PopupMenuWindow")
        })
        if let popup, let itemIndex, !captureOnly {
            let frame = popup.frame
            let rowH = frame.height / CGFloat(max(1, itemCount))
            let appPt = NSPoint(
                x: frame.midX,
                y: frame.maxY - (CGFloat(itemIndex) + 0.5) * rowH
            )
            livePostMouse(.mouseMoved, appPt)
            livePostMouse(.leftMouseDown, appPt)
            livePostMouse(.leftMouseUp, appPt)
        } else {
            livePostKey(53)
        }
        let watchdog = Timer(timeInterval: 2.5, repeats: false) { _ in
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
        }
        RunLoop.current.add(watchdog, forMode: .common)
        RunLoop.current.add(watchdog, forMode: .eventTracking)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            completion(captured)
        }
    }
    RunLoop.current.add(timer, forMode: .common)
    RunLoop.current.add(timer, forMode: .eventTracking)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
        livePostMouse(.mouseMoved, appKitScreen)
        livePostMouse(.rightMouseDown, appKitScreen, button: .right)
        livePostMouse(.rightMouseUp, appKitScreen, button: .right)
    }
}

private func uiPump(_ seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        let sliceEnd = min(end, Date().addingTimeInterval(0.01))
        // GCD/main-queue blocks (used by liveSelectionMenu) need RunLoop.run,
        // while HID events posted to the window server need NSApplication's
        // event queue drained explicitly while we are inside a callback.
        RunLoop.current.run(mode: .default, before: sliceEnd)
        while let event = NSApp.nextEvent(matching: .any, until: sliceEnd, inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
            if Date() >= end { break }
        }
        while Date() < end, let event = NSApp.nextEvent(matching: .any, until: Date(), inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
    }
}

/// Synchronous selection-menu interaction for linear multi-gesture tests.
/// Uses run-loop timers (not GCD blocks) so the timer fires during AppKit's
/// NSMenu event-tracking loop while uiPump drains HID events and timers.
private func liveSelectionMenuSync(
    at appKitScreen: NSPoint,
    itemCount: Int,
    itemIndex: Int?,
    imageURL: URL?,
    captureOnly: Bool = false
) -> NSBitmapImageRep? {
    for _ in 0..<3 {
        var captured: NSBitmapImageRep?
        var clicked = false
        var matchedPopup = false
        livePostMouse(.mouseMoved, appKitScreen)
        livePostMouse(.rightMouseDown, appKitScreen, button: .right)
        livePostMouse(.rightMouseUp, appKitScreen, button: .right)
        let timer = Timer(timeInterval: 0.6, repeats: false) { _ in
            guard !clicked else { return }
            clicked = true
            captured = uiCaptureRealMenuImage()
            if let image = captured, let imageURL { try? savePNG(image, to: imageURL) }
            let popup = NSApp.windows.first(where: {
                $0.isVisible && String(describing: type(of: $0)).contains("PopupMenuWindow")
            })
            matchedPopup = popup != nil
            if let popup, let itemIndex, !captureOnly {
                let frame = popup.frame
                let rowH = frame.height / CGFloat(max(1, itemCount))
                let appPt = NSPoint(x: frame.midX, y: frame.maxY - (CGFloat(itemIndex) + 0.5) * rowH)
                livePostMouse(.mouseMoved, appPt)
                usleep(120_000)
                livePostMouse(.leftMouseDown, appPt)
                usleep(70_000)
                livePostMouse(.leftMouseUp, appPt)
            } else {
                livePostKey(53)
            }
        }
        RunLoop.current.add(timer, forMode: .common)
        RunLoop.current.add(timer, forMode: .eventTracking)
        let deadline = Date().addingTimeInterval(2.5)
        while !clicked && Date() < deadline {
            uiPump(0.02)
        }
        if !clicked { timer.invalidate() }
        uiPump(0.18)
        if matchedPopup { return captured }
        uiPump(0.15)
    }
    return nil
}

private func liveFindMenuItem(_ menu: NSMenu, matching predicate: (NSMenuItem) -> Bool) -> NSMenuItem? {
    for item in menu.items {
        if predicate(item) { return item }
        if let sub = item.submenu, let found = liveFindMenuItem(sub, matching: predicate) { return found }
    }
    return nil
}

func runDesktopSelectionLive(outputDir: String) -> Int32 {
    setbuf(stdout, nil)
    setbuf(stderr, nil)
    let env = ProcessInfo.processInfo.environment
    let scenario = env["POEMENT_SELECTION_SCENARIO"] ?? "short"
    let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)
    let appearanceName = env["POEMENT_READER_APPEARANCE"] ?? "dark"

    guard AXIsProcessTrusted() else {
        liveLog("BLOCKED scenario=\(scenario) reason=accessibility-not-trusted (no permission changes attempted)")
        return 2
    }
    if readerSessionIsLocked() {
        liveLog("BLOCKED scenario=\(scenario) reason=macOS-session-locked (real foreground events/capture unavailable)")
        return 2
    }

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.appearance = NSAppearance(named: appearanceName == "light" ? .aqua : .darkAqua)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.finishLaunching()
    NSRunningApplication.current.activate(options: [.activateAllWindows])
    NSApp.activate(ignoringOtherApps: true)

    let window = delegate.testingDesktopWindow
    let engine = delegate.testingEngine
    engine.reloadLibraries(advanceIfNeeded: false)
    let body = window.testingBodyOutlinedView
    let vertical = window.testingVerticalPoemView
    let libDir = LibraryStore.resolveLibraryDirectory()
    let excerptsURL = libDir.appendingPathComponent("excerpts.json")

    func scenarioPoemID() -> String {
        (scenario == "long" || scenario == "gestures-long") ? "foreign300-frost-13" : "cp-26d573765f9527e5c72b"
    }
    guard let poem = engine.poemsByKey["public:\(scenarioPoemID())"] else {
        liveFail("fixture poem missing public:\(scenarioPoemID())")
    }
    if engine.currentPoem?.key != poem.key {
        engine.showSpecificPoem(poem)
    }
    engine.reloadLibraries(advanceIfNeeded: false)
    if engine.currentPoem?.key != poem.key {
        engine.showSpecificPoem(poem)
        window.render(
            poem: poem,
            isFavorite: engine.isFavorite(poem),
            canGoPrevious: engine.canGoPrevious,
            warnings: engine.warnings,
            settings: engine.settings,
            isNewPoem: false,
            pinNote: nil
        )
    }

    // Initial observation step runs once the app event loop is live.  Window
    // level/frame/order changes are flushed through the WindowServer on the
    // next run-loop pass, so OS-level coordinates are sent only after a short
    // settle delay following repositioning and activation.
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
        // Isolated foreground harness: raise only this disposable copy above
        // unrelated normal windows and move it to a known clear desktop area so
        // OS-level events reach it without touching any other app window.
        window.orderOut(nil)
        window.level = .floating
        window.orderFrontRegardless()
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            NSApp.activate(ignoringOtherApps: true)
            window.orderFrontRegardless()
            // Activation is asynchronous; give the run loop a moment so the first
            // real OS click is delivered to the card instead of activating the app.
            let activationDeadline = Date().addingTimeInterval(1.5)
            while !NSApp.isActive && Date() < activationDeadline {
                NSRunningApplication.current.activate(options: [.activateAllWindows])
                NSApp.activate(ignoringOtherApps: true)
                uiPump(0.08)
            }
            let frame = window.frame
            let cgList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let ownOnScreen = cgList.contains { ($0[kCGWindowNumber as String] as? Int) == window.windowNumber }
            liveLog("START scenario=\(scenario) appearance=\(appearanceName) pid=\(ProcessInfo.processInfo.processIdentifier) windowFrame=\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width)),\(Int(frame.height)) currentPoem=\(engine.currentPoem?.title ?? "nil") excerptCount=\(engine.excerpts.count) active=\(NSApp.isActive) onScreen=\(ownOnScreen) front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "nil")")
            if !ownOnScreen {
                liveFail("isolated desktop window not registered on screen at target frame")
            }
            let horizontalScenarios: Set<String> = ["short", "unlocked", "long", "gestures", "gestures-long"]
            let verticalScenarios: Set<String> = ["vertical", "gestures-vertical"]
            if horizontalScenarios.contains(scenario) {
                if body.isHidden { liveFail("horizontal body is hidden") }
            }
            if verticalScenarios.contains(scenario) && vertical.isHidden { liveFail("vertical view is hidden") }
            if scenario == "unlocked" {
                // Unlock through the real product menu action.
                let menu = delegate.testingStatusMenu()
                if let item = liveFindMenuItem(menu, matching: { String(describing: $0.action).contains("actionToggleUnlock") }) {
                    _ = item.target?.perform(item.action, with: item)
                } else {
                    liveFail("unlock menu item missing")
                }
                liveLog("UNLOCK movableByBackground=\(window.isMovableByWindowBackground) windowFrame=\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width)),\(Int(frame.height))")
            }
            liveCaptureRegion(window: window, to: outURL.appendingPathComponent("\(scenario)-before.png"))
            runScenarioSteps()
        }
    }

    func runHorizontalShort() {
        let raw = (body.accessibilityValue() as? String) ?? ""
        guard raw.contains("打起黄莺儿") else { liveFail("short fixture body missing 打起黄莺儿") }
        guard let start = liveGlyphScreenPoint(body: body, vertical: nil, window: window, charIndex: 1, before: true),
              let end = liveGlyphScreenPoint(body: body, vertical: nil, window: window, charIndex: 7, before: false) else {
            liveFail("cannot compute short selection coordinates")
        }
        liveLog("SHORT drag from=\(Int(start.x)),\(Int(start.y)) to=\(Int(end.x)),\(Int(end.y))")
        liveDrag(from: start, to: end)
        let expected = (raw as NSString).substring(with: NSRange(location: 1, length: 7))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard body.hasSelection, body.selectedText == expected else {
                liveFail("short real drag selection failed: selected=\(body.selectedText.debugDescription) expected=\(expected.debugDescription) hasSelection=\(body.hasSelection)")
            }
            liveLog("SHORT selection text=\(body.selectedText.debugDescription) rects=\(body.testingSelectionRects().count) interactionPaused=\(engine.isSelectionInteractionPaused)")
            liveCaptureRegion(window: window, to: outURL.appendingPathComponent("short-highlight.png"))
            // Right-click selection -> real menu -> Copy.
            guard let selRect = body.testingSelectionRects().first else { liveFail("short selection rect missing") }
            let menuPt = liveViewToScreen(body, NSPoint(x: selRect.midX, y: selRect.midY), window: window)
            liveSelectionMenu(
                at: menuPt,
                itemCount: 3,
                itemIndex: 1,
                imageURL: outURL.appendingPathComponent("short-selection-menu.png")
            ) { _ in
                guard NSPasteboard.general.string(forType: .string) == expected else {
                    liveFail("short real menu Copy failed: pasteboard=\(String(describing: NSPasteboard.general.string(forType: .string)).debugDescription)")
                }
                liveLog("SHORT copy pasteboard=\(expected.debugDescription) selectionPreserved=\(body.selectedText == expected)")
                // Extract via real selection menu.
                liveSelectionMenu(at: menuPt, itemCount: 3, itemIndex: 0, imageURL: nil) { _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        guard engine.excerpts.count == 1, let saved = engine.excerpts.first, saved.text == expected else {
                            liveFail("short real menu Extract failed: excerpts=\(engine.excerpts.map(\.text))")
                        }
                        let reload = RotationEngine(settings: LibraryStore.loadSettings(seedOnly: true), libraryDir: libDir, persistChanges: false)
                        reload.reloadLibraries(advanceIfNeeded: false)
                        guard reload.excerpts.count == 1, reload.excerpts.first?.text == expected,
                              reload.excerpts.first?.poemKey == poem.key else {
                            liveFail("reopened excerpt did not reload: \(reload.excerpts.map(\.text))")
                        }
                        reload.stop()
                        liveLog("SHORT extract saved=\(saved.text.debugDescription) title=\(saved.title)/\(saved.author) reopenedCount=\(reload.excerpts.count) toast=\(window.testingToastText)")
                        // Look Up via real selection menu on a dictionary word ("黄莺")
                        // selected by a real coordinate drag.
                        guard let ls = liveGlyphScreenPoint(body: body, vertical: nil, window: window, charIndex: 2, before: true),
                              let le = liveGlyphScreenPoint(body: body, vertical: nil, window: window, charIndex: 3, before: false) else {
                            liveFail("cannot compute short lookup-word coordinates")
                        }
                        liveDrag(from: ls, to: le)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            guard body.selectedText == "黄莺" else {
                                liveFail("short lookup-word drag failed: \(body.selectedText.debugDescription)")
                            }
                            guard let selRect2 = body.testingSelectionRects().first else { liveFail("lookup selection rect missing") }
                            let menuPt2 = liveViewToScreen(body, NSPoint(x: selRect2.midX, y: selRect2.midY), window: window)
                            liveLog("SHORT lookupWord selection=\(body.selectedText.debugDescription)")
                            liveSelectionMenu(at: menuPt2, itemCount: 3, itemIndex: 2, imageURL: nil) { _ in
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                    let dicts = liveDictionaryWindows().filter { $0.bounds.width > 150 && $0.bounds.height > 150 && $0.layer >= 0 }
                                    let popover = NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
                                    let lookupURL = outURL.appendingPathComponent("short-lookup-dictionary.png")
                                    var popPixels = 0
                                    var popOCR = ""
                                    var childrenLog: [String] = []
                                    if let popover {
                                        childrenLog = NSApp.windows.filter { String(describing: type(of: $0)).contains("Glass") || String(describing: type(of: $0)).contains("Popover") }.map { "\(String(describing: type(of: $0))):visible=\($0.isVisible):\(Int($0.frame.width))x\(Int($0.frame.height))" }
                                        // Capture the on-screen popover's opaque interior (inside its
                                        // rounded corners and above the arrow tail) so no unrelated
                                        // pixels from windows behind the isolated copy are included.
                                        let f = popover.frame
                                        let x = max(0, f.minX + 28)
                                        let cgY = max(0, liveScreenHeight() - f.maxY + 28)
                                        let w = f.width - 56
                                        let h = f.height - 76
                                        let pr = Process()
                                        pr.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                                        pr.arguments = ["-x", "-R", "\(Int(x)),\(Int(cgY)),\(Int(w)),\(Int(h))", lookupURL.path]
                                        try? pr.run()
                                        pr.waitUntilExit()
                                        if let img = NSImage(contentsOf: lookupURL), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                                            popPixels = uiVisiblePixelCount(rep)
                                            popOCR = readerOCR(rep)
                                        }
                                    } else if let first = dicts.first {
                                        liveWindowImageID(first.id, to: lookupURL)
                                    }
                                    let appWindows = NSApp.windows.filter { $0.isVisible }.map { "\(String(describing: type(of: $0))):\(Int($0.frame.width))x\(Int($0.frame.height))" }
                                    liveLog("SHORT lookup popover=\(popover != nil) popPixels=\(popPixels) popOCR=[\(popOCR.prefix(240))] children=\(childrenLog) dicts=\(dicts.map { "\($0.owner)/\($0.name)@\(Int($0.bounds.width))x\(Int($0.bounds.height))" }) appWindows=\(appWindows)")
                                    guard popover != nil || !dicts.isEmpty else {
                                        liveFail("native Look Up produced no dictionary/definition popover")
                                    }
                                    guard popPixels > 500, !popOCR.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                                        liveFail("native Look Up popover capture empty or unreadable: pixels=\(popPixels) ocr=\(popOCR.debugDescription)")
                                    }
                                    // Blank right-click shows the original card menu.
                                    let blankPt = liveViewToScreen(body, NSPoint(x: max(20, body.bounds.width - 8), y: body.bounds.height * 0.5), window: window)
                                    liveSelectionMenu(
                                        at: blankPt,
                                        itemCount: 7,
                                        itemIndex: nil,
                                        imageURL: outURL.appendingPathComponent("short-original-menu.png"),
                                        captureOnly: true
                                    ) { image in
                                        guard image != nil, uiVisiblePixelCount(image!) > 20 else { liveFail("original card menu capture missing") }
                                        let ocr = liveOCRFile(outURL.appendingPathComponent("short-original-menu.png"))
                                        liveLog("SHORT originalMenu pixels=\(uiVisiblePixelCount(image!)) selectionCleared=\(!body.hasSelection) ocr=[\(ocr.prefix(120))]")
                                        livePass("scenario=short real-drag=true highlight=true menuCopy=true extractReload=true lookup=true originalMenu=true appearance=\(appearanceName)")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func runUnlocked() {
            let raw = (body.accessibilityValue() as? String) ?? ""
            guard raw.contains("打起黄莺儿") else { liveFail("unlocked fixture body missing") }
            guard let start = liveGlyphScreenPoint(body: body, vertical: nil, window: window, charIndex: 1, before: true),
                  let end = liveGlyphScreenPoint(body: body, vertical: nil, window: window, charIndex: 4, before: false) else {
                liveFail("cannot compute unlocked selection coordinates")
            }
            let originBefore = window.frame.origin
            liveDrag(from: start, to: end)
            let expected = (raw as NSString).substring(with: NSRange(location: 1, length: 4))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard body.selectedText == expected else { liveFail("unlocked body drag selection failed: \(body.selectedText.debugDescription)") }
                guard window.frame.origin == originBefore else { liveFail("dragging text moved the unlocked window") }
                liveLog("UNLOCKED textDragSelection=\(body.selectedText.debugDescription) originUnchanged=true")
                liveCaptureRegion(window: window, to: outURL.appendingPathComponent("unlocked-highlight.png"))
                // Clear selection by clicking the header/title (non-text-selectable area), then drag background to move.
                let headerPt = window.convertPoint(toScreen: NSPoint(x: window.frame.width * 0.5, y: window.frame.height - 22))
                livePostMouse(.mouseMoved, headerPt)
                livePostMouse(.leftMouseDown, headerPt)
                livePostMouse(.leftMouseUp, headerPt)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    let dragStart = window.convertPoint(toScreen: NSPoint(x: window.frame.width * 0.5, y: window.frame.height - 22))
                    let dragEnd = NSPoint(x: dragStart.x - 70, y: dragStart.y + 24)
                    liveDrag(from: dragStart, to: dragEnd, steps: 12)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                        let moved = window.frame.origin != originBefore
                        let settingsData = (try? Data(contentsOf: libDir.appendingPathComponent("settings.json"))) ?? Data()
                        let saved = (try? JSONSerialization.jsonObject(with: settingsData) as? [String: Any])?["right"] as? Double
                        liveLog("UNLOCKED backgroundDrag moved=\(moved) origin=\(Int(window.frame.minX)),\(Int(window.frame.minY)) selectionCleared=\(!body.hasSelection) savedRight=\(String(describing: saved))")
                        guard moved else { liveFail("dragging blank/background did not move unlocked window") }
                        guard !body.hasSelection else { liveFail("background drag left text selected") }
                        // Select again after window moved: coordinates must follow the new window position.
                        guard let s2 = liveGlyphScreenPoint(body: body, vertical: nil, window: window, charIndex: 1, before: true),
                              let e2 = liveGlyphScreenPoint(body: body, vertical: nil, window: window, charIndex: 3, before: false) else {
                            liveFail("cannot compute coordinates after moving window")
                        }
                        liveLog("UNLOCKED movedDrag points=\(Int(s2.x)),\(Int(s2.y))->\(Int(e2.x)),\(Int(e2.y)) frame=\(Int(window.frame.minX)),\(Int(window.frame.minY)) bodyHidden=\(body.isHidden) verticalHidden=\(vertical.isHidden) onScreenNow=\(CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID).flatMap { $0 as? [[String: Any]] }?.contains { ($0[kCGWindowNumber as String] as? Int) == window.windowNumber } ?? false)")
                        liveDrag(from: s2, to: e2)
                        let expected2 = (raw as NSString).substring(with: NSRange(location: 1, length: 3))
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            liveLog("UNLOCKED afterMovedDrag selected=\(body.selectedText.debugDescription) anchor=\(body.selectionAnchor) current=\(body.selectionCurrent) frame=\(Int(window.frame.minX)),\(Int(window.frame.minY))")
                            guard body.selectedText == expected2 else { liveFail("selection after window move failed: \(body.selectedText.debugDescription)") }
                            liveCaptureRegion(window: window, to: outURL.appendingPathComponent("unlocked-after-move-highlight.png"))
                            livePass("scenario=unlocked textDragNoMove=true backgroundDragMoves=true movedSelection=\(body.selectedText.debugDescription) appearance=\(appearanceName)")
                        }
                    }
                }
            }
    }

    func runLongScrolled() {
            let raw = (body.accessibilityValue() as? String) ?? ""
            guard raw.contains("清晨我离开你") && raw.contains("I LEFT you in the morning") else { liveFail("long fixture bilingual body missing") }
            let scroll = window.testingBodyScrollView
            let scrollScreen = liveViewToScreen(body, NSPoint(x: body.bounds.width * 0.5, y: 120), window: window)
            for _ in 0..<12 {
                livePostScroll(-80, at: scrollScreen)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                let originY = scroll.contentView.bounds.minY
                liveLog("LONG scroll originY=\(Int(originY)) docHeight=\(Int(body.frame.height)) clipHeight=\(Int(scroll.contentSize.height)) cardFrame=\(Int(window.frame.minX)),\(Int(window.frame.minY)),\(Int(window.frame.width)),\(Int(window.frame.height))")
                guard originY > 0 else { liveFail("real scroll wheel did not scroll long body") }
                // Find visible characters inside the viewport after real scrolling.
                let ns = raw as NSString
                let scrollRectWindow = scroll.convert(scroll.bounds, to: nil)
                func visibleScreenPoint(charIndex: Int, before: Bool) -> NSPoint? {
                    guard let p = liveGlyphScreenPoint(body: body, vertical: nil, window: window, charIndex: charIndex, before: before) else { return nil }
                    let winPt = window.convertFromScreen(NSRect(origin: p, size: .zero)).origin
                    let inset = scrollRectWindow.insetBy(dx: 18, dy: 18)
                    return inset.contains(winPt) ? p : nil
                }
                var firstVisible: Int? = nil
                var lastVisible: Int? = nil
                for i in 0..<ns.length {
                    if visibleScreenPoint(charIndex: i, before: true) != nil {
                        if firstVisible == nil { firstVisible = i }
                        lastVisible = i
                    }
                }
                guard let fv = firstVisible, let lv = lastVisible, lv > fv + 3,
                      let pStart = liveGlyphScreenPoint(body: body, vertical: nil, window: window, charIndex: fv, before: true),
                      let pEnd = liveGlyphScreenPoint(body: body, vertical: nil, window: window, charIndex: lv, before: false) else {
                    liveFail("no visible long selection after scroll")
                }
                let expected = ns.substring(with: NSRange(location: fv, length: lv - fv + 1))
                liveLog("LONG select chars \(fv)..\(lv) expectedPrefix=\(String(expected.prefix(24)).debugDescription) containsNewline=\(expected.contains("\n"))")
                liveDrag(from: pStart, to: pEnd, steps: 14)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                    guard body.selectedText == expected else {
                        liveFail("long scrolled selection mismatch: got=\(String(body.selectedText.prefix(30)).debugDescription) expected=\(String(expected.prefix(30)).debugDescription)")
                    }
                    liveCaptureRegion(window: window, to: outURL.appendingPathComponent("long-highlight.png"))
                    guard let selRect = body.testingSelectionRects().first else { liveFail("long selection rect missing") }
                    let menuPt = liveViewToScreen(body, NSPoint(x: selRect.midX, y: selRect.midY), window: window)
                    liveSelectionMenu(at: menuPt, itemCount: 3, itemIndex: 1, imageURL: outURL.appendingPathComponent("long-selection-menu.png")) { _ in
                        guard NSPasteboard.general.string(forType: .string) == expected else {
                            liveFail("long scrolled copy pasteboard mismatch")
                        }
                        liveLog("LONG copy ok len=\(expected.count) containsNewline=\(expected.contains("\n")) scrollOriginY=\(Int(scroll.contentView.bounds.minY))")
                        livePass("scenario=long scrolled=true selection=true highlight=true copy=true containsNewline=\(expected.contains("\n")) appearance=\(appearanceName)")
                    }
                }
            }
    }

    func runGesturesHorizontal() {
        let raw = (body.accessibilityValue() as? String) ?? ""
        let ns = raw as NSString
        guard raw.hasPrefix("打起黄莺儿，\n莫教枝上啼。\n啼时惊妾梦，\n不得到辽西。") else { liveFail("gestures fixture body wrong: \(raw.debugDescription)") }
        func center(_ index: Int) -> NSPoint {
            guard let p = liveGlyphCenter(body: body, vertical: nil, window: window, charIndex: index) else { liveFail("glyph center missing for \(index)") }
            return p
        }
        // Double-click word: 黄莺
        let huang = center(2)
        liveMultiClick(at: huang, count: 2)
        uiPump(0.35)
        guard body.selectedText == "黄莺" else { liveFail("horizontal double-click 黄莺 failed: selected=\(body.selectedText.debugDescription)") }
        guard let huangRect = body.testingSelectionRects().first else { liveFail("horizontal word rect missing") }
        liveLog("GESTURES-HORIZONTAL word double-click selected=\(body.selectedText.debugDescription) range=\(body.selectedRange) rects=\(body.testingSelectionRects().count) rect=\(Int(huangRect.width))x\(Int(huangRect.height))")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-horizontal-word.png"))

        // Triple-click whole sentence including comma
        uiPump(0.65)
        let line1 = center(1)
        liveMultiClick(at: line1, count: 3)
        uiPump(0.35)
        guard body.selectedText == "打起黄莺儿，" else { liveFail("horizontal triple-click sentence failed: selected=\(body.selectedText.debugDescription)") }
        liveLog("GESTURES-HORIZONTAL triple-click sentence selected=\(body.selectedText.debugDescription) range=\(body.selectedRange) rects=\(body.testingSelectionRects().count)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-horizontal-sentence.png"))

        // Third click hold + drag to next sentence; capture while held; retract back; release.
        uiPump(0.65)
        let line2 = center(8)
        livePostMouse(.mouseMoved, line1)
        livePostMouse(.leftMouseDown, line1, clickCount: 1)
        livePostMouse(.leftMouseUp, line1, clickCount: 1)
        livePostMouse(.leftMouseDown, line1, clickCount: 2)
        livePostMouse(.leftMouseUp, line1, clickCount: 2)
        livePostMouse(.leftMouseDown, line1, clickCount: 3)
        liveThirdClickDragInProgress(from: line1, to: line2)
        uiPump(0.2)
        let twoSentences = "打起黄莺儿，\n莫教枝上啼。"
        guard body.selectedText == twoSentences else { liveFail("horizontal third-click drag two sentences failed: selected=\(body.selectedText.debugDescription)") }
        liveLog("GESTURES-HORIZONTAL sentence-drag forward selected=\(body.selectedText.debugDescription) rects=\(body.testingSelectionRects().count) paused=\(engine.isSelectionInteractionPaused)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-horizontal-two-sentences.png"))
        liveThirdClickDragInProgress(from: line2, to: line1)
        uiPump(0.2)
        guard body.selectedText == "打起黄莺儿，" else { liveFail("horizontal third-click drag retraction failed: selected=\(body.selectedText.debugDescription)") }
        liveLog("GESTURES-HORIZONTAL sentence-drag retracted selected=\(body.selectedText.debugDescription)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-horizontal-retracted.png"))
        livePostMouse(.leftMouseUp, line1, clickCount: 3)
        uiPump(0.3)
        guard body.selectedText == "打起黄莺儿，" && !engine.isSelectionInteractionPaused else { liveFail("horizontal drag release state wrong: selected=\(body.selectedText.debugDescription) paused=\(engine.isSelectionInteractionPaused)") }

        // Reverse: anchor second sentence, drag up to first, then retract back to second.
        uiPump(0.65)
        livePostMouse(.mouseMoved, line2)
        livePostMouse(.leftMouseDown, line2, clickCount: 1)
        livePostMouse(.leftMouseUp, line2, clickCount: 1)
        livePostMouse(.leftMouseDown, line2, clickCount: 2)
        livePostMouse(.leftMouseUp, line2, clickCount: 2)
        livePostMouse(.leftMouseDown, line2, clickCount: 3)
        liveThirdClickDragInProgress(from: line2, to: line1)
        uiPump(0.2)
        guard body.selectedText == twoSentences else { liveFail("horizontal reverse sentence drag failed: selected=\(body.selectedText.debugDescription)") }
        liveLog("GESTURES-HORIZONTAL sentence-drag reverse selected=\(body.selectedText.debugDescription)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-horizontal-reverse.png"))
        liveThirdClickDragInProgress(from: line1, to: line2)
        uiPump(0.2)
        guard body.selectedText == "莫教枝上啼。" else { liveFail("horizontal reverse retraction failed: selected=\(body.selectedText.debugDescription)") }
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-horizontal-reverse-retracted.png"))
        livePostMouse(.leftMouseUp, line2, clickCount: 3)
        uiPump(0.3)
        // Copy the final sentence selection via real selection menu.
        guard let selRect = body.testingSelectionRects().first else { liveFail("horizontal sentence rect missing") }
        let menuPt = liveViewToScreen(body, NSPoint(x: selRect.midX, y: selRect.midY), window: window)
        _ = liveSelectionMenuSync(at: menuPt, itemCount: 3, itemIndex: 1, imageURL: outURL.appendingPathComponent("gestures-horizontal-selection-menu.png"))
        guard NSPasteboard.general.string(forType: .string) == "莫教枝上啼。" else { liveFail("horizontal sentence copy failed: pasteboard=\(String(describing: NSPasteboard.general.string(forType: .string)).debugDescription)") }
        liveLog("GESTURES-HORIZONTAL copy pasteboard=\(String(describing: NSPasteboard.general.string(forType: .string)).debugDescription)")
        livePass("scenario=gestures horizontal word=黄莺 triple-sentence=打起黄莺儿， two-sentences drag=true retract=true reverse=true retract=true copy=true screenshots=true appearance=\(appearanceName)")
    }

    func runGesturesVertical() {
        let expectedBody = "打起黄莺儿\n莫教枝上啼\n啼时惊妾梦\n不得到辽西"
        guard vertical.testingBodyText == expectedBody else { liveFail("gestures-vertical body text wrong: \(vertical.testingBodyText.debugDescription)") }
        func center(_ index: Int) -> NSPoint {
            guard let p = liveGlyphCenter(body: nil, vertical: vertical, window: window, charIndex: index) else { liveFail("vertical glyph center missing for \(index)") }
            return p
        }
        // Double-click 黄莺 in first column.
        let huang = center(2)
        liveMultiClick(at: huang, count: 2)
        uiPump(0.35)
        guard vertical.selectedText == "黄莺" else { liveFail("vertical double-click 黄莺 failed: selected=\(vertical.selectedText.debugDescription)") }
        liveLog("GESTURES-VERTICAL word double-click selected=\(vertical.selectedText.debugDescription) range=\(vertical.selectedRange) boxes=\(vertical.selectionRects().count)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-vertical-word.png"))

        // Triple-click first column sentence.
        uiPump(0.65)
        let col1 = center(1)
        liveMultiClick(at: col1, count: 3)
        uiPump(0.35)
        guard vertical.selectedText == "打起黄莺儿" else { liveFail("vertical triple-click column failed: selected=\(vertical.selectedText.debugDescription)") }
        liveLog("GESTURES-VERTICAL triple-click column selected=\(vertical.selectedText.debugDescription) range=\(vertical.selectedRange) boxes=\(vertical.selectionRects().count)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-vertical-sentence.png"))

        // Third-click hold drag from column 1 to column 2 -> two whole columns.
        uiPump(0.65)
        let col2 = center(6)
        livePostMouse(.mouseMoved, col1)
        livePostMouse(.leftMouseDown, col1, clickCount: 1)
        livePostMouse(.leftMouseUp, col1, clickCount: 1)
        livePostMouse(.leftMouseDown, col1, clickCount: 2)
        livePostMouse(.leftMouseUp, col1, clickCount: 2)
        livePostMouse(.leftMouseDown, col1, clickCount: 3)
        liveThirdClickDragInProgress(from: col1, to: col2)
        uiPump(0.2)
        let twoCols = "打起黄莺儿\n莫教枝上啼"
        guard vertical.selectedText == twoCols, vertical.selectionRects().count == 10 else { liveFail("vertical cross-column sentence drag failed: selected=\(vertical.selectedText.debugDescription) boxes=\(vertical.selectionRects().count)") }
        liveLog("GESTURES-VERTICAL sentence-drag forward selected=\(vertical.selectedText.debugDescription) boxes=\(vertical.selectionRects().count) paused=\(engine.isSelectionInteractionPaused)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-vertical-two-columns.png"))
        livePostMouse(.leftMouseUp, col2, clickCount: 3)
        uiPump(0.35)
        guard vertical.selectedText == twoCols && !engine.isSelectionInteractionPaused else { liveFail("vertical drag release state wrong") }

        // Copy + Extract + reload from disk using real selection menu.
        guard let selRect = vertical.selectionRects().first else { liveFail("vertical sentence rect missing") }
        let menuPt = liveViewToScreen(vertical, NSPoint(x: selRect.midX, y: selRect.midY), window: window)
        _ = liveSelectionMenuSync(at: menuPt, itemCount: 3, itemIndex: 1, imageURL: outURL.appendingPathComponent("gestures-vertical-selection-menu.png"))
        guard NSPasteboard.general.string(forType: .string) == twoCols else { liveFail("vertical sentence copy failed: pasteboard=\(String(describing: NSPasteboard.general.string(forType: .string)).debugDescription)") }
        liveLog("GESTURES-VERTICAL copy pasteboard=\(twoCols.debugDescription)")
        _ = liveSelectionMenuSync(at: menuPt, itemCount: 3, itemIndex: 0, imageURL: nil)
        uiPump(0.6)
        guard engine.excerpts.count == 1, let saved = engine.excerpts.first, saved.text == twoCols, saved.poemKey == poem.key else {
            liveFail("vertical sentence extract failed: excerpts=\(engine.excerpts.map(\.text))")
        }
        let reload = RotationEngine(settings: LibraryStore.loadSettings(seedOnly: true), libraryDir: libDir, persistChanges: false)
        reload.reloadLibraries(advanceIfNeeded: false)
        guard reload.excerpts.count == 1, reload.excerpts.first?.text == twoCols, reload.excerpts.first?.poemKey == poem.key else {
            liveFail("vertical sentence reopened excerpt missing")
        }
        reload.stop()
        liveLog("GESTURES-VERTICAL extract saved=\(saved.text.debugDescription) reopened=true toast=\(window.testingToastText)")

        // Reverse + retract: anchor column 2, drag to column 1, retract back to column 2.
        uiPump(0.65)
        livePostMouse(.mouseMoved, col2)
        livePostMouse(.leftMouseDown, col2, clickCount: 1)
        livePostMouse(.leftMouseUp, col2, clickCount: 1)
        livePostMouse(.leftMouseDown, col2, clickCount: 2)
        livePostMouse(.leftMouseUp, col2, clickCount: 2)
        livePostMouse(.leftMouseDown, col2, clickCount: 3)
        liveThirdClickDragInProgress(from: col2, to: col1)
        uiPump(0.2)
        guard vertical.selectedText == twoCols else { liveFail("vertical reverse sentence drag failed: selected=\(vertical.selectedText.debugDescription)") }
        liveLog("GESTURES-VERTICAL sentence-drag reverse selected=\(vertical.selectedText.debugDescription)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-vertical-reverse.png"))
        liveThirdClickDragInProgress(from: col1, to: col2)
        uiPump(0.2)
        guard vertical.selectedText == "莫教枝上啼" else { liveFail("vertical reverse retraction failed: selected=\(vertical.selectedText.debugDescription)") }
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-vertical-reverse-retracted.png"))
        livePostMouse(.leftMouseUp, col2, clickCount: 3)
        uiPump(0.3)
        livePass("scenario=gestures-vertical word=黄莺 triple-column=打起黄莺儿 cross-two-columns drag=true retract=true reverse=true copy=true extractReload=true screenshots=true appearance=\(appearanceName)")
    }

    func runGesturesLong() {
        let raw = (body.accessibilityValue() as? String) ?? ""
        let ns = raw as NSString
        guard raw.contains("清晨我离开你，\nI LEFT you in the morning,"), raw.contains("在清晨的光里，\nAnd in the morning glow,") else {
            liveFail("gestures-long bilingual fixture body wrong prefix: \(raw.prefix(100).debugDescription)")
        }
        let morningRange = ns.range(of: "morning")
        let zhMorningRange = ns.range(of: "清晨")
        let enLineRange = ns.range(of: "I LEFT you in the morning,")
        let nextZhRange = ns.range(of: "在清晨的光里，")
        guard morningRange.location != NSNotFound, zhMorningRange.location != NSNotFound,
              enLineRange.location != NSNotFound, nextZhRange.location != NSNotFound else {
            liveFail("gestures-long target ranges missing in body")
        }
        func center(_ index: Int) -> NSPoint {
            guard let p = liveGlyphCenter(body: body, vertical: nil, window: window, charIndex: index) else { liveFail("glyph center missing for \(index)") }
            return p
        }
        // 1. Double-click English whole word "morning" (7 letters; no 4-char limit) at scroll top.
        let morningPoint = center(morningRange.location + 3)
        liveMultiClick(at: morningPoint, count: 2)
        uiPump(0.35)
        guard body.selectedText == "morning" else { liveFail("long English double-click morning failed: selected=\(body.selectedText.debugDescription)") }
        liveLog("GESTURES-LONG word double-click selected=\(body.selectedText.debugDescription) range=\(body.selectedRange)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-long-english-word.png"))
        // Look Up the English word using the real selection menu -> native popover.
        guard let wordRect = body.testingSelectionRects().first else { liveFail("long word rect missing") }
        let wordMenuPt = liveViewToScreen(body, NSPoint(x: wordRect.midX, y: wordRect.midY), window: window)
        _ = liveSelectionMenuSync(at: wordMenuPt, itemCount: 3, itemIndex: 2, imageURL: outURL.appendingPathComponent("gestures-long-selection-menu.png"))

        func continueLongAfterLookup() {
        // 2. Double-click Chinese translation word "清晨" (stays in translation line).
        uiPump(0.65)
        let zhPoint = center(zhMorningRange.location + 1)
        liveMultiClick(at: zhPoint, count: 2)
        uiPump(0.35)
        guard body.selectedText == "清晨" else { liveFail("long Chinese double-click 清晨 failed: selected=\(body.selectedText.debugDescription)") }
        liveLog("GESTURES-LONG zh word double-click selected=\(body.selectedText.debugDescription)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-long-chinese-word.png"))

        // 3. Triple-click English line: whole sentence including comma, no Chinese/newline.
        uiPump(0.65)
        let enLinePoint = center(enLineRange.location + 2)
        liveMultiClick(at: enLinePoint, count: 3)
        uiPump(0.35)
        let enSentence = "I LEFT you in the morning,"
        guard body.selectedText == enSentence else { liveFail("long English triple-click sentence failed: selected=\(body.selectedText.debugDescription)") }
        liveLog("GESTURES-LONG triple-click English sentence selected=\(body.selectedText.debugDescription) range=\(body.selectedRange)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-long-english-sentence.png"))

        // 4. Third-click drag two horizontal lines (English + next Chinese translation line), then retract.
        uiPump(0.65)
        let zhNextPoint = center(nextZhRange.location + 1)
        livePostMouse(.mouseMoved, enLinePoint)
        livePostMouse(.leftMouseDown, enLinePoint, clickCount: 1)
        livePostMouse(.leftMouseUp, enLinePoint, clickCount: 1)
        livePostMouse(.leftMouseDown, enLinePoint, clickCount: 2)
        livePostMouse(.leftMouseUp, enLinePoint, clickCount: 2)
        livePostMouse(.leftMouseDown, enLinePoint, clickCount: 3)
        liveThirdClickDragInProgress(from: enLinePoint, to: zhNextPoint)
        uiPump(0.2)
        let twoLines = "I LEFT you in the morning,\n在清晨的光里，"
        guard body.selectedText == twoLines else { liveFail("long two-line sentence drag failed: selected=\(body.selectedText.debugDescription)") }
        liveLog("GESTURES-LONG sentence-drag two-lines selected=\(body.selectedText.debugDescription) rects=\(body.testingSelectionRects().count)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-long-two-lines.png"))
        liveThirdClickDragInProgress(from: zhNextPoint, to: enLinePoint)
        uiPump(0.2)
        guard body.selectedText == enSentence else { liveFail("long two-line drag retraction failed: selected=\(body.selectedText.debugDescription)") }
        livePostMouse(.leftMouseUp, enLinePoint, clickCount: 3)
        uiPump(0.3)

        // 4b. Reverse: anchor on the Chinese translation line, drag backward to
        // the English line, then retract back to the Chinese sentence.
        uiPump(0.65)
        livePostMouse(.mouseMoved, zhNextPoint)
        livePostMouse(.leftMouseDown, zhNextPoint, clickCount: 1)
        livePostMouse(.leftMouseUp, zhNextPoint, clickCount: 1)
        livePostMouse(.leftMouseDown, zhNextPoint, clickCount: 2)
        livePostMouse(.leftMouseUp, zhNextPoint, clickCount: 2)
        livePostMouse(.leftMouseDown, zhNextPoint, clickCount: 3)
        liveThirdClickDragInProgress(from: zhNextPoint, to: enLinePoint)
        uiPump(0.2)
        guard body.selectedText == twoLines else { liveFail("long reverse two-line sentence drag failed: selected=\(body.selectedText.debugDescription)") }
        liveLog("GESTURES-LONG sentence-drag reverse selected=\(body.selectedText.debugDescription) rects=\(body.testingSelectionRects().count)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-long-two-lines-reverse.png"))
        liveThirdClickDragInProgress(from: enLinePoint, to: zhNextPoint)
        uiPump(0.2)
        guard body.selectedText == "在清晨的光里，" else { liveFail("long reverse drag retraction failed: selected=\(body.selectedText.debugDescription)") }
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-long-reverse-retracted.png"))
        livePostMouse(.leftMouseUp, zhNextPoint, clickCount: 3)
        uiPump(0.3)

        // 5. Scroll with real wheel events until a long semantic line that soft-wraps to >=2 visual rows is fully visible.
        struct WrappedLine {
            let range: NSRange
            let text: String
            let clickIndex: Int
            let rows: Int
        }
        func findWrappedLine() -> WrappedLine? {
            let visible = body.visibleRect
            guard visible.width > 20, visible.height > 20 else { return nil }
            var best: WrappedLine?
            for line in PoementTextUnits.lineRanges(in: ns) {
                let text = ns.substring(with: line)
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                guard trimmed.count >= 10 else { continue }
                guard trimmed.rangeOfCharacter(from: CharacterSet(charactersIn: "，,。.？?！!；;:")) != nil else { continue }
                var entries: [(idx: Int, rect: NSRect, row: Int)] = []
                var allVisible = true
                var i = line.location
                while i < NSMaxRange(line) {
                    let cluster = ns.rangeOfComposedCharacterSequence(at: i)
                    let sub = ns.substring(with: cluster)
                    if sub.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        i = NSMaxRange(cluster)
                        continue
                    }
                    guard let rect = body.testingGlyphRect(forCharacterIndex: cluster.location) else { allVisible = false; break }
                    if !visible.insetBy(dx: -3, dy: -3).contains(rect) { allVisible = false; break }
                    entries.append((cluster.location, rect, Int(round(rect.midY))))
                    i = NSMaxRange(cluster)
                }
                guard allVisible, entries.count >= 6 else { continue }
                let rowValues = Array(Set(entries.map(\.row))).sorted(by: >)
                guard rowValues.count >= 2 else { continue }
                guard let secondRowIndex = entries.first(where: { $0.row == rowValues[1] })?.idx else { continue }
                // Prefer a line with Latin text (English original) and terminal punctuation.
                let candidate = WrappedLine(range: line, text: text, clickIndex: secondRowIndex, rows: rowValues.count)
                let isLatin = trimmed.unicodeScalars.contains(where: { $0.value >= 0x41 && $0.value <= 0x7A })
                if isLatin, trimmed.unicodeScalars.last.map({ ",.?!".unicodeScalars.contains($0) }) == true {
                    return candidate
                }
                if best == nil { best = candidate }
            }
            return best
        }
        var wrapped: WrappedLine?
        let maxScrollSteps = 90
        for step in 0..<maxScrollSteps {
            if let found = findWrappedLine() { wrapped = found; break }
            let vis = body.visibleRect
            let scrollAnchor = liveViewToScreen(body, NSPoint(x: vis.midX, y: vis.midY), window: window)
            livePostScroll(-34, at: scrollAnchor)
            uiPump(0.11)
            if step == maxScrollSteps - 1 { break }
        }
        guard let wrapped else { liveFail("could not find a fully visible soft-wrapped punctuation line after real wheel scrolling; scrollOrigin=\(body.visibleRect.minY)") }
        liveLog("GESTURES-LONG wrapped line rows=\(wrapped.rows) originY=\(Int(body.visibleRect.minY)) text=\(wrapped.text.debugDescription)")
        let wrappedPoint = center(wrapped.clickIndex)
        liveMultiClick(at: wrappedPoint, count: 3)
        uiPump(0.4)
        guard body.selectedText == wrapped.text else {
            liveFail("long wrapped triple-click sentence mismatch: got=\(body.selectedText.debugDescription) expected=\(wrapped.text.debugDescription)")
        }
        guard !body.selectedText.contains("\n"), body.testingSelectionRects().count >= 2 else {
            liveFail("wrapped sentence selection added soft newline or lacks multi-row highlight: rects=\(body.testingSelectionRects().count) text=\(body.selectedText.debugDescription)")
        }
        liveLog("GESTURES-LONG wrapped triple-click selected=\(body.selectedText.debugDescription) rects=\(body.testingSelectionRects().count) rows=\(wrapped.rows)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-long-wrapped-sentence.png"))
        guard let wRect = body.testingSelectionRects().first else { liveFail("wrapped selection rect missing") }
        let wMenuPt = liveViewToScreen(body, NSPoint(x: wRect.midX, y: wRect.midY), window: window)
        // Copy wrapped sentence via real selection menu.
        _ = liveSelectionMenuSync(at: wMenuPt, itemCount: 3, itemIndex: 1, imageURL: outURL.appendingPathComponent("gestures-long-wrapped-selection-menu.png"))
        guard NSPasteboard.general.string(forType: .string) == wrapped.text else {
            liveFail("wrapped sentence copy mismatch: pasteboard=\(String(describing: NSPasteboard.general.string(forType: .string)).debugDescription)")
        }
        liveLog("GESTURES-LONG wrapped copy pasteboard=\(wrapped.text.debugDescription)")
        // Extract wrapped sentence via real selection menu -> save, reload from disk.
        _ = liveSelectionMenuSync(at: wMenuPt, itemCount: 3, itemIndex: 0, imageURL: nil)
        uiPump(0.6)
        guard engine.excerpts.count == 1, let saved = engine.excerpts.first, saved.text == wrapped.text, saved.poemKey == poem.key else {
            liveFail("wrapped sentence extract failed: excerpts=\(engine.excerpts.map(\.text))")
        }
        let reload = RotationEngine(settings: LibraryStore.loadSettings(seedOnly: true), libraryDir: libDir, persistChanges: false)
        reload.reloadLibraries(advanceIfNeeded: false)
        guard reload.excerpts.count == 1, reload.excerpts.first?.text == wrapped.text, reload.excerpts.first?.poemKey == poem.key else {
            liveFail("wrapped sentence reopened excerpt missing")
        }
        reload.stop()
        liveLog("GESTURES-LONG wrapped extract saved=\(saved.text.debugDescription) reopened=true toast=\(window.testingToastText)")
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent("gestures-long-wrapped-extracted.png"))
        livePass("scenario=gestures-long word=morning zh-word=清晨 sentence=punctuation two-lines drag=true retract=true reverse=true wrapped-rows=\(wrapped.rows) copy=true lookup=true extractReload=true screenshots=true appearance=\(appearanceName)")
        }

        // Return to the normal NSApplication run loop so the native Look Up
        // popover can be presented, then verify and continue the remaining
        // linear gestures from the completion callback.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            let lookup = liveCapturePopupDictionary(to: outURL.appendingPathComponent("gestures-long-lookup-dictionary.png"))
            let lookupLow = lookup.ocr.lowercased()
            let appWins = NSApp.windows.filter { $0.isVisible }.map { "\(String(describing: type(of: $0))):\(Int($0.frame.width))x\(Int($0.frame.height))" }
            liveLog("GESTURES-LONG lookup popover=\(lookup.popover) pixels=\(lookup.pixels) ocr=[\(lookup.ocr.prefix(220))] appWins=\(appWins) selected=\(body.selectedText.debugDescription)")
            guard lookup.popover, lookup.pixels > 500, !lookup.ocr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                liveFail("long English Look Up popover missing/blank")
            }
            guard lookupLow.contains("morning") || lookupLow.contains("dawn") || lookupLow.contains("early") else {
                liveFail("long English Look Up OCR unexpected: \(lookup.ocr)")
            }
            liveDismissLookupPopover()
            uiPump(0.35)
            continueLongAfterLookup()
        }
    }

    func runVertical() {
            let expectedBody = "打起黄莺儿\n莫教枝上啼\n啼时惊妾梦\n不得到辽西"
            guard vertical.testingBodyText == expectedBody else { liveFail("vertical body text wrong: \(vertical.testingBodyText.debugDescription)") }
            guard let start = liveGlyphScreenPoint(body: nil, vertical: vertical, window: window, charIndex: 1, before: true),
                  let end = liveGlyphScreenPoint(body: nil, vertical: vertical, window: window, charIndex: 6, before: false) else {
                liveFail("cannot compute vertical selection coordinates")
            }
            liveLog("VERTICAL drag from=\(Int(start.x)),\(Int(start.y)) to=\(Int(end.x)),\(Int(end.y))")
            liveDrag(from: start, to: end)
            let expected = "起黄莺儿\n莫"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard vertical.hasSelection, vertical.selectedText == expected else {
                    liveFail("vertical real drag selection failed: selected=\(vertical.selectedText.debugDescription) expected=\(expected.debugDescription)")
                }
                liveLog("VERTICAL selection text=\(vertical.selectedText.debugDescription) boxes=\(vertical.selectionRects().count)")
                liveCaptureRegion(window: window, to: outURL.appendingPathComponent("vertical-highlight.png"))
                guard let selRect = vertical.selectionRects().first else { liveFail("vertical selection rect missing") }
                let menuPt = liveViewToScreen(vertical, NSPoint(x: selRect.midX, y: selRect.midY), window: window)
                liveSelectionMenu(at: menuPt, itemCount: 3, itemIndex: 1, imageURL: outURL.appendingPathComponent("vertical-selection-menu.png")) { _ in
                    guard NSPasteboard.general.string(forType: .string) == expected else {
                        liveFail("vertical copy pasteboard mismatch: \(String(describing: NSPasteboard.general.string(forType: .string)).debugDescription)")
                    }
                    liveLog("VERTICAL copy pasteboard=\(expected.debugDescription)")
                    liveSelectionMenu(at: menuPt, itemCount: 3, itemIndex: 0, imageURL: nil) { _ in
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            guard engine.excerpts.contains(where: { $0.text == expected && $0.poemKey == poem.key }) else {
                                liveFail("vertical real menu Extract failed: \(engine.excerpts.map(\.text))")
                            }
                            let reload = RotationEngine(settings: LibraryStore.loadSettings(seedOnly: true), libraryDir: libDir, persistChanges: false)
                            reload.reloadLibraries(advanceIfNeeded: false)
                            guard reload.excerpts.contains(where: { $0.text == expected }) else { liveFail("vertical reopened excerpt missing") }
                            reload.stop()
                            liveLog("VERTICAL extract saved=\(expected.debugDescription) reopened=true toast=\(window.testingToastText)")
                            // Blank/background right-click in vertical card returns original menu.
                            let blankPt = liveViewToScreen(vertical, NSPoint(x: 3, y: 3), window: window)
                            liveSelectionMenu(
                                at: blankPt,
                                itemCount: 7,
                                itemIndex: nil,
                                imageURL: outURL.appendingPathComponent("vertical-original-menu.png"),
                                captureOnly: true
                            ) { image in
                                guard image != nil, uiVisiblePixelCount(image!) > 20 else { liveFail("vertical original menu capture missing") }
                                livePass("scenario=vertical real-drag=true cross-column=true highlight=true menuCopy=true extractReload=true originalMenu=true appearance=\(appearanceName)")
                            }
                        }
                    }
                }
            }
    }

    func runScenarioSteps() {
        switch scenario {
        case "short":
            runHorizontalShort()
        case "unlocked":
            runUnlocked()
        case "long":
            runLongScrolled()
        case "vertical":
            runVertical()
        case "gestures":
            runGesturesHorizontal()
        case "gestures-vertical":
            runGesturesVertical()
        case "gestures-long":
            runGesturesLong()
        default:
            liveFail("unknown scenario \(scenario)")
        }
    }

    app.run()
    return 0
}

// MARK: - Real desktop window / OS coordinate paperclip pin verification

func runDesktopPinLive(outputDir: String) -> Int32 {
    setbuf(stdout, nil)
    setbuf(stderr, nil)
    let env = ProcessInfo.processInfo.environment
    let scenario = env["POEMENT_PIN_SCENARIO"] ?? "toggle"
    let appearanceName = env["POEMENT_READER_APPEARANCE"] ?? "dark"
    let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

    func log(_ message: String) {
        print("DESKTOP-PIN-LIVE \(message)")
        fflush(stdout)
    }
    func fail(_ message: String) -> Never {
        log("FAIL scenario=\(scenario) \(message)")
        exit(1)
    }
    func pass(_ message: String) -> Never {
        log("PASS scenario=\(scenario) \(message)")
        exit(0)
    }
    guard AXIsProcessTrusted() else {
        log("BLOCKED scenario=\(scenario) reason=accessibility-not-trusted")
        return 2
    }
    if readerSessionIsLocked() {
        log("BLOCKED scenario=\(scenario) reason=macOS-session-locked")
        return 2
    }

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.appearance = NSAppearance(named: appearanceName == "light" ? .aqua : .darkAqua)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.finishLaunching()
    NSRunningApplication.current.activate(options: [.activateAllWindows])
    NSApp.activate(ignoringOtherApps: true)
    let window = delegate.testingDesktopWindow
    let engine = delegate.testingEngine
    engine.reloadLibraries(advanceIfNeeded: false)
    let body = window.testingBodyOutlinedView
    let vertical = window.testingVerticalPoemView
    let pinCapsule = window.testingPinCapsule
    let pinButton = window.testingPinButton

    func pinPoint() -> NSPoint {
        let f = window.testingPinCapsuleFrame
        return liveViewToScreen(window.contentView!, NSPoint(x: f.midX, y: f.midY), window: window)
    }
    func cardCenter() -> NSPoint {
        let f = window.frame
        return NSPoint(x: f.midX, y: f.midY)
    }
    func movePointer(to target: NSPoint, steps: Int = 8) {
        let start = NSEvent.mouseLocation
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let p = NSPoint(x: start.x + (target.x - start.x) * t, y: start.y + (target.y - start.y) * t)
            livePostMouse(.mouseMoved, p)
            uiPump(0.025)
        }
    }
    func outsidePoint() -> NSPoint {
        let f = window.frame
        let screen = window.screen?.frame ?? NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let left = f.minX - 140
        if left > screen.minX + 30 {
            return NSPoint(x: left, y: min(screen.maxY - 80, f.midY + 120))
        }
        return NSPoint(x: min(screen.maxX - 30, f.maxX + 140), y: min(screen.maxY - 80, f.midY + 120))
    }
    func hoverCard() {
        // Move in small steps like a real pointer so the tracking area sees a
        // genuine crossing; retry a couple of times if the window server is busy.
        for _ in 0..<4 {
            let center = cardCenter()
            movePointer(to: NSPoint(x: center.x - 30, y: center.y + 10))
            movePointer(to: center, steps: 4)
            uiPump(0.3)
            if !window.testingHoverCapsule.isHidden || !window.testingPinButtonHidden { return }
        }
    }
    func leaveCard() {
        for _ in 0..<4 {
            movePointer(to: outsidePoint(), steps: 10)
            uiPump(0.35)
            if window.testingHoverCapsule.isHidden && window.testingHoverButtons.allSatisfy(\.isHidden) { return }
        }
        log("LEAVECARD-FAILED mouseLocation=\(NSEvent.mouseLocation) hoverHidden=\(window.testingHoverCapsule.isHidden) pinHidden=\(window.testingPinButtonHidden)")
    }
    func realClick(_ p: NSPoint) {
        livePostMouse(.mouseMoved, p)
        uiPump(0.12)
        livePostMouse(.leftMouseDown, p)
        livePostMouse(.leftMouseUp, p)
        uiPump(0.35)
    }
    func capture(_ name: String) {
        liveCaptureRegion(window: window, to: outURL.appendingPathComponent(name))
    }
    func menuPinState() -> (hasUnpin: Bool, status: String?) {
        let menu = delegate.testingStatusMenu()
        let pinRoot = menu.items.first(where: { $0.title == localized("临时固定当前诗") })
        let hasUnpin = pinRoot?.submenu?.items.contains(where: { !$0.isSeparatorItem && $0.title == localized("解除固定") }) ?? false
        let status = menu.items.first(where: { $0.title.contains(localized("已固定")) || $0.title == localized("今日已固定") })?.title
        return (hasUnpin, status)
    }
    func eyebrowText() -> String {
        (window.testingEyebrowView.accessibilityValue() as? String) ?? ""
    }
    func verifyPinnedEyebrow(_ label: String) {
        let text = eyebrowText()
        if engine.settings.minimalMode {
            guard window.testingEyebrowView.isHidden else { fail("\(label) minimal eyebrow should stay hidden") }
            return
        }
        if !vertical.isHidden {
            guard text == localized("片刻 · 诗") else {
                fail("\(label) narrow vertical eyebrow should hide secondary pin hint cleanly, got \(text.debugDescription)")
            }
            return
        }
        guard text.hasPrefix(localized("片刻 · 诗")), text.contains("已固定"), text.hasSuffix("…"),
              !text.hasSuffix("）"), !text.contains("· ）"), text.count > localized("片刻 · 诗").count + 4 else {
            fail("\(label) horizontal eyebrow pin hint not gracefully truncated: \(text.debugDescription)")
        }
    }
    func glyphRectsInRoot() -> [NSRect] {
        var rects: [NSRect] = []
        guard let content = window.contentView else { return rects }
        if !vertical.isHidden {
            rects.append(contentsOf: vertical.testingBodyGlyphBoxes.map { vertical.convert($0.rect, to: content) })
            rects.append(contentsOf: vertical.testingNonBodyGlyphRects.map { vertical.convert($0, to: content) })
        } else if !body.isHidden {
            let raw = (body.accessibilityValue() as? String) ?? ""
            let ns = raw as NSString
            let viewport = window.testingScrollContainerFrame.insetBy(dx: -0.5, dy: -0.5)
            var i = 0
            while i < ns.length {
                let cluster = ns.rangeOfComposedCharacterSequence(at: i)
                let text = ns.substring(with: cluster)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let glyph = body.testingGlyphRect(forCharacterIndex: cluster.location)?.integral {
                    let inRoot = body.convert(glyph, to: content)
                    if inRoot.intersects(viewport) { rects.append(inRoot) }
                }
                i = NSMaxRange(cluster)
            }
        }
        return rects
    }
    func verifyGeometry(_ label: String) {
        let root = window.testingRootContainerBounds
        let pf = window.testingPinCapsuleFrame
        let pad: CGFloat = engine.settings.visualTheme == .transparent ? 16 : 24
        let rightGap = max(10, pad - 4)
        guard abs(pf.width - 24) < 0.5, abs(pf.height - 24) < 0.5 else {
            fail("\(label) paperclip size wrong: \(pf)")
        }
        guard root.maxY - pf.maxY >= 10, abs((root.maxX - pf.maxX) - rightGap) < 0.7 else {
            fail("\(label) paperclip margins wrong: top=\(root.maxY - pf.maxY) right=\(root.maxX - pf.maxX) expectedRight=\(rightGap)")
        }
        if !window.testingHoverCapsule.isHidden {
            let hf = window.testingHoverCapsuleFrame
            guard abs(pf.midY - hf.midY) < 0.5 else {
                fail("\(label) paperclip not on hover row: pin=\(pf) hover=\(hf)")
            }
            guard abs(pf.minX - (hf.maxX + 6)) < 0.5 else {
                fail("\(label) paperclip/hover gap wrong: pin=\(pf) hover=\(hf)")
            }
            guard !pf.intersects(hf) else { fail("\(label) paperclip overlaps hover capsule") }
            if !window.testingEyebrowView.isHidden, hf.intersects(window.testingEyebrowView.frame) {
                fail("\(label) hover capsule overlaps eyebrow frame: hover=\(hf) eyebrow=\(window.testingEyebrowView.frame) text=\(eyebrowText().debugDescription)")
            }
        }
        if pf.intersects(window.testingSealBadgeFrame) {
            fail("\(label) paperclip overlaps seal: pin=\(pf) seal=\(window.testingSealBadgeFrame)")
        }
        if !window.testingEyebrowView.isHidden, pf.intersects(window.testingEyebrowView.frame) {
            fail("\(label) paperclip overlaps eyebrow: pin=\(pf) eyebrow=\(window.testingEyebrowView.frame)")
        }
        if !window.testingHeaderView.isHidden, pf.intersects(window.testingHeaderView.frame) {
            fail("\(label) paperclip overlaps title/header: pin=\(pf) header=\(window.testingHeaderView.frame)")
        }
        let glyphs = glyphRectsInRoot()
        if let hit = glyphs.first(where: { pf.intersects($0) }) {
            fail("\(label) paperclip overlaps text glyph: pin=\(pf) glyph=\(hit)")
        }
        if !window.testingHoverCapsule.isHidden {
            let hf = window.testingHoverCapsuleFrame
            if let hit = glyphs.first(where: { hf.intersects($0) }) {
                fail("\(label) hover capsule overlaps text glyph: hover=\(hf) glyph=\(hit)")
            }
        }
    }
    func verifyCompactPinned(_ label: String, expectAlphaSubtle: Bool = true) {
        guard !window.testingPinButtonHidden, window.testingHoverCapsule.isHidden else {
            fail("\(label) pinned compact visibility wrong: pinHidden=\(window.testingPinButtonHidden) hoverHidden=\(window.testingHoverCapsule.isHidden)")
        }
        guard window.testingHoverButtons.allSatisfy(\.isHidden) else {
            fail("\(label) other buttons visible while pinned and not hovering")
        }
        guard !expectAlphaSubtle || (pinCapsule.alphaValue > 0.5 && pinCapsule.alphaValue < 1.0) else {
            fail("\(label) compact paperclip alpha not subtle: \(pinCapsule.alphaValue)")
        }
        let status = engine.pinStatusText ?? ""
        let expectedTip = status.isEmpty ? localized("解除固定") : "\(localized("解除固定")) · \(status)"
        guard pinButton.toolTip == expectedTip else {
            fail("\(label) pinned detailed tooltip wrong: got=\(String(describing: pinButton.toolTip)) expected=\(expectedTip)")
        }
        guard window.testingPinAccessibilityLabel == localized("解除固定") else {
            fail("\(label) pinned accessibility label wrong: \(String(describing: window.testingPinAccessibilityLabel))")
        }
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
        window.orderOut(nil)
        window.level = .floating
        window.orderFrontRegardless()
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            NSApp.activate(ignoringOtherApps: true)
            window.orderFrontRegardless()
            let activationDeadline = Date().addingTimeInterval(1.5)
            while !NSApp.isActive && Date() < activationDeadline {
                NSRunningApplication.current.activate(options: [.activateAllWindows])
                NSApp.activate(ignoringOtherApps: true)
                uiPump(0.08)
            }
            let cgList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let ownOnScreen = cgList.contains { ($0[kCGWindowNumber as String] as? Int) == window.windowNumber }
            log("START scenario=\(scenario) appearance=\(appearanceName) pid=\(ProcessInfo.processInfo.processIdentifier) frame=\(Int(window.frame.minX)),\(Int(window.frame.minY)),\(Int(window.frame.width)),\(Int(window.frame.height)) poem=\(engine.currentPoem?.title ?? "nil") pinned=\(engine.isPinnedActive) pausedSetting=\(engine.settings.paused) active=\(NSApp.isActive) onScreen=\(ownOnScreen)")
            if !ownOnScreen { fail("isolated card not registered on screen") }
            leaveCard()
            runPinScenario()
        }
    }

    func runPinScenario() {
        let initialKey = engine.currentPoem?.key
        let initialFrame = window.frame
        let lockedAtStart = !window.isMovableByWindowBackground
        let initialLayoutLabel = vertical.isHidden ? (body.isHidden ? "unknown" : "horizontal") : "vertical"
        switch scenario {
        case "toggle", "light", "vertical", "minimal":
            guard lockedAtStart else { fail("setup card should be position-locked") }
            guard !engine.isPinnedActive else { fail("toggle fixture unexpectedly pinned at start") }
            guard window.testingPinButtonHidden, window.testingHoverCapsule.isHidden, window.testingHoverButtons.allSatisfy(\.isHidden) else {
                fail("paperclip or hover buttons visible before hover")
            }
            guard pinButton.image != nil, pinButton.image?.isTemplate == true,
                  pinButton.toolTip == localized("固定当前诗（直到手动解除）") else {
                fail("unpinned paperclip icon/tooltip wrong")
            }
            guard pinCapsule.appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, pinCapsule.material == .hudWindow else {
                fail("pin capsule contrast styling wrong")
            }
            // Real mouse hover into isolated card reveals paperclip + existing toolbar.
            hoverCard()
            guard !window.testingPinButtonHidden, !window.testingHoverCapsule.isHidden, window.testingHoverCapsule.alphaValue == 1 else {
                fail("hover did not reveal paperclip + toolbar: pinHidden=\(window.testingPinButtonHidden) hoverHidden=\(window.testingHoverCapsule.isHidden) alpha=\(window.testingHoverCapsule.alphaValue)")
            }
            guard window.testingHoverButtons.allSatisfy({ !$0.isHidden }) else { fail("existing hover buttons not visible on hover") }
            verifyGeometry("hover")
            let pinFrameBefore = window.testingPinCapsuleFrame
            capture("\(scenario)-1-hover.png")
            // Real OS click on paperclip pins via pinCurrentPoem(.untilManual).
            realClick(pinPoint())
            guard engine.isPinnedActive, engine.currentPoem?.key == initialKey,
                  engine.readingStateForTesting.pinnedPoemKey == initialKey,
                  engine.readingStateForTesting.pinUntilManual,
                  engine.readingStateForTesting.pinExpiresAt == nil else {
                fail("real click did not pin current poem until manually unpinned")
            }
            guard engine.isEffectivelyPaused, engine.nextScheduledFireDate == nil, !engine.settings.paused else {
                fail("pin did not pause rotation without mutating paused setting")
            }
            let menuPinned = menuPinState()
            guard menuPinned.hasUnpin, menuPinned.status?.contains("已固定") == true else {
                fail("menu did not synchronize pinned/unpin state: \(menuPinned)")
            }
            let pinnedStatus = engine.pinStatusText ?? ""
            let expectedPinnedTip = "\(localized("解除固定")) · \(pinnedStatus)"
            guard pinButton.toolTip == expectedPinnedTip else {
                fail("pinned detailed tooltip wrong: got=\(String(describing: pinButton.toolTip)) expected=\(expectedPinnedTip)")
            }
            guard window.testingPinAccessibilityLabel == localized("解除固定") else {
                fail("pinned accessibility label wrong: \(String(describing: window.testingPinAccessibilityLabel))")
            }
            verifyPinnedEyebrow("pinned-hover")
            verifyGeometry("pinned-hover")
            capture("\(scenario)-2-pinned-hover.png")
            log("PINNED scenario=\(scenario) key=\(initialKey ?? "nil") menuStatus=\(menuPinned.status ?? "nil") pausedSetting=\(engine.settings.paused) timer=\(String(describing: engine.nextScheduledFireDate))")
            // Leave card: only subtle paperclip remains, others stay hidden, no movement.
            leaveCard()
            verifyCompactPinned("after-hover-exit")
            verifyPinnedEyebrow("pinned-compact")
            guard window.testingPinCapsuleFrame == pinFrameBefore else {
                fail("paperclip moved between hover and compact state: \(pinFrameBefore) -> \(window.testingPinCapsuleFrame)")
            }
            verifyGeometry("pinned-compact")
            capture("\(scenario)-3-pinned-compact.png")
            // Regression while pinned: real double-click text selection still
            // works, the paperclip never overlaps selected glyphs, clicking
            // outside the body clears the selection, and a locked-window
            // header drag does not move the card.
            hoverCard()
            let wordPoint: NSPoint
            let targetWord: String
            if !vertical.isHidden {
                let vt = vertical.testingBodyText as NSString
                let wordRange = vt.range(of: "黄莺")
                guard wordRange.location != NSNotFound,
                      let p = liveGlyphCenter(body: nil, vertical: vertical, window: window, charIndex: wordRange.location) else {
                    fail("vertical pinned selection coordinates missing")
                }
                targetWord = "黄莺"
                wordPoint = p
            } else {
                let raw = (body.accessibilityValue() as? String) ?? ""
                let ns = raw as NSString
                if raw.contains("黄莺") {
                    let wordRange = ns.range(of: "黄莺")
                    guard wordRange.location != NSNotFound,
                          let p = liveGlyphCenter(body: body, vertical: nil, window: window, charIndex: wordRange.location) else {
                        fail("horizontal pinned selection coordinates missing")
                    }
                    targetWord = "黄莺"
                    wordPoint = p
                } else if raw.contains("morning") {
                    let wordRange = ns.range(of: "morning")
                    guard wordRange.location != NSNotFound,
                          let p = liveGlyphCenter(body: body, vertical: nil, window: window, charIndex: wordRange.location + 3) else {
                        fail("long pinned selection coordinates missing")
                    }
                    targetWord = "morning"
                    wordPoint = p
                } else {
                    fail("pinned selection fixture text unexpected: \(raw.prefix(60).debugDescription)")
                }
            }
            liveMultiClick(at: wordPoint, count: 2)
            uiPump(0.35)
            let selectedWord = vertical.isHidden ? body.selectedText : vertical.selectedText
            guard selectedWord == targetWord else {
                fail("text selection regressed while pinned: selected=\(selectedWord.debugDescription) expected=\(targetWord.debugDescription)")
            }
            let selRects = vertical.isHidden ? body.testingSelectionRects() : vertical.selectionRects()
            let selView: NSView = vertical.isHidden ? body : vertical
            if let firstSel = selRects.first {
                let selInRoot = selView.convert(firstSel, to: window.contentView)
                guard !selInRoot.intersects(window.testingPinCapsuleFrame) else {
                    fail("paperclip overlaps selected text: sel=\(selInRoot) pin=\(window.testingPinCapsuleFrame)")
                }
            } else {
                fail("pinned selection has no highlight rects")
            }
            capture("\(scenario)-3b-pinned-selection.png")
            log("PINNED-SELECTION scenario=\(scenario) selected=\(selectedWord.debugDescription)")
            let headerPt = window.convertPoint(toScreen: NSPoint(x: 48, y: window.frame.height - 36))
            livePostMouse(.mouseMoved, headerPt)
            livePostMouse(.leftMouseDown, headerPt)
            livePostMouse(.leftMouseUp, headerPt)
            uiPump(0.3)
            guard (vertical.isHidden ? body.selectedText : vertical.selectedText).isEmpty else {
                fail("clicking outside body did not clear pinned selection")
            }
            let lockedDragEnd = NSPoint(x: headerPt.x - 36, y: headerPt.y + 22)
            liveDrag(from: headerPt, to: lockedDragEnd, steps: 8)
            uiPump(0.25)
            guard window.frame == initialFrame, !window.isMovableByWindowBackground else {
                fail("locked card moved during background drag: \(initialFrame) -> \(window.frame)")
            }
            leaveCard()
            verifyCompactPinned("after-pinned-regressions")
            // Auto rotation/wake does not change the pinned poem.
            engine.handleSystemWake(now: Date().addingTimeInterval(7200))
            uiPump(0.2)
            guard engine.currentPoem?.key == initialKey, engine.isPinnedActive, engine.nextScheduledFireDate == nil else {
                fail("auto wake changed pinned poem or timer")
            }
            log("AUTO-STABLE scenario=\(scenario) key=\(engine.currentPoem?.key ?? "nil") timer=nil")
            // Approach from outside the card directly to the compact pinned
            // paperclip: the hover toolbar expands leftward, the paperclip
            // frame stays fixed and remains the hit target, and the click unpins.
            let outsideBeforeApproach = NSEvent.mouseLocation
            guard !window.frame.contains(outsideBeforeApproach) else {
                fail("pointer was not outside card before pinned approach: \(outsideBeforeApproach) frame=\(window.frame)")
            }
            let pinPointBeforeUnpin = pinPoint()
            let pinFrameBeforeApproach = window.testingPinCapsuleFrame
            movePointer(to: pinPointBeforeUnpin, steps: 10)
            uiPump(0.35)
            guard window.testingPinCapsuleFrame == pinFrameBeforeApproach else {
                fail("paperclip jumped while pointer approached: \(pinFrameBeforeApproach) -> \(window.testingPinCapsuleFrame)")
            }
            guard !window.testingHoverCapsule.isHidden, window.testingHoverButtons.allSatisfy({ !$0.isHidden }) else {
                fail("hover toolbar did not expand while approaching pinned paperclip")
            }
            guard window.contentView?.hitTest(NSPoint(x: pinFrameBeforeApproach.midX, y: pinFrameBeforeApproach.midY)) === pinButton else {
                fail("pinned paperclip is not the hit target after approach")
            }
            verifyGeometry("pinned-approach")
            capture("\(scenario)-3c-pinned-approach.png")
            log("PIN-APPROACH scenario=\(scenario) outsideBefore=true frameStable=true hitTarget=paperclip")
            livePostMouse(.leftMouseDown, pinPointBeforeUnpin)
            livePostMouse(.leftMouseUp, pinPointBeforeUnpin)
            uiPump(0.35)
            leaveCard()
            guard !engine.isPinnedActive, engine.pinStatusText == nil, !engine.settings.paused, engine.isEffectivelyPaused == false,
                  let resumed = engine.nextScheduledFireDate,
                  abs(resumed.timeIntervalSinceNow - max(30.0, engine.settings.intervalMinutes * 60.0)) < 5.0 else {
                fail("real click did not unpin/restore normal interval: pinned=\(engine.isPinnedActive) pausedSetting=\(engine.settings.paused) paused=\(engine.isEffectivelyPaused) timer=\(String(describing: engine.nextScheduledFireDate))")
            }
            guard window.testingPinButtonHidden, window.testingHoverCapsule.isHidden, window.testingHoverButtons.allSatisfy(\.isHidden) else {
                fail("paperclip/toolbar visible after unpin without hover")
            }
            guard eyebrowText() == localized("片刻 · 诗") else {
                fail("eyebrow still shows pin hint after unpin: \(eyebrowText().debugDescription)")
            }
            guard pinButton.toolTip == localized("固定当前诗（直到手动解除）") else {
                fail("tooltip after unpin wrong: \(String(describing: pinButton.toolTip))")
            }
            let menuUnpinned = menuPinState()
            guard !menuUnpinned.hasUnpin, menuUnpinned.status == nil else { fail("menu did not clear pinned state: \(menuUnpinned)") }
            guard window.frame == initialFrame else { fail("card frame changed across pin/unpin: \(initialFrame) -> \(window.frame)") }
            capture("\(scenario)-4-unpinned.png")
            log("UNPINNED scenario=\(scenario) timerRestored=\(Int(resumed.timeIntervalSinceNow))s")
            // Pin again, then real click 下一首 while pinned -> manual next clears pin and changes poem.
            hoverCard()
            realClick(pinPoint())
            guard engine.isPinnedActive else { fail("second pin click failed") }
            uiPump(0.15)
            guard !window.testingHoverCapsule.isHidden, window.testingHoverButtons.allSatisfy({ !$0.isHidden }) else {
                fail("hover toolbar not visible while pinned with pointer inside")
            }
            let nextButton = window.testingHoverButtons[1]
            let nextPt = liveViewToScreen(nextButton, NSPoint(x: nextButton.bounds.midX, y: nextButton.bounds.midY), window: window)
            realClick(nextPt)
            uiPump(0.25)
            guard !engine.isPinnedActive, engine.currentPoem?.key != initialKey, engine.nextScheduledFireDate != nil else {
                fail("manual next did not clear pin/change poem/restore timer: pinned=\(engine.isPinnedActive) key=\(engine.currentPoem?.key ?? "nil")")
            }
            leaveCard()
            guard window.testingPinButtonHidden, window.testingHoverCapsule.isHidden else { fail("paperclip visible after manual next") }
            guard engine.readingStateForTesting.pinnedPoemKey == nil else { fail("manual next left pinned key in state") }
            capture("\(scenario)-5-after-manual-next.png")
            pass("real-hover-click pin=manual unpin=restored-interval autoStable=true manualNextClears=true selectionRegression=\(targetWord) lockedDragNoMove=true approachFromOutside=true locked=\(lockedAtStart) layout=\(initialLayoutLabel) minimal=\(engine.settings.minimalMode) theme=\(engine.settings.resolvedTheme(isSystemDark: appearanceName == "dark").rawValue) frameUnchanged=true")

        case "paused":
            guard engine.settings.paused, engine.nextScheduledFireDate == nil, !engine.isPinnedActive else { fail("paused fixture state wrong") }
            hoverCard()
            realClick(pinPoint())
            guard engine.isPinnedActive, engine.settings.paused, engine.nextScheduledFireDate == nil else { fail("pin on paused engine mutated paused/timer") }
            leaveCard()
            verifyCompactPinned("paused-pinned")
            capture("paused-1-pinned.png")
            realClick(pinPoint())
            leaveCard()
            guard !engine.isPinnedActive, engine.settings.paused, engine.isEffectivelyPaused, engine.nextScheduledFireDate == nil else {
                fail("unpin cleared original paused state or scheduled timer")
            }
            guard window.testingPinButtonHidden else { fail("paperclip visible after unpin in paused state") }
            capture("paused-2-unpinned.png")
            pass("originally-paused preserved=true timerStillNil=true pinCleared=true")

        case "today":
            leaveCard()
            guard engine.isPinnedActive, let todayKey = engine.currentPoem?.key, engine.nextScheduledFireDate == nil else {
                fail("today fixture not active at launch")
            }
            guard !window.testingPinButtonHidden, window.testingHoverCapsule.isHidden, window.testingHoverButtons.allSatisfy(\.isHidden) else {
                fail("today-pin paperclip not compact-visible at launch")
            }
            verifyCompactPinned("today-active")
            verifyGeometry("today-active")
            let todayMenu = menuPinState()
            guard todayMenu.hasUnpin, todayMenu.status == localized("今日已固定") else {
                fail("today pin status wrong: \(String(describing: todayMenu.status))")
            }
            capture("today-1-active.png")
            log("TODAY-START key=\(todayKey) status=\(todayMenu.status ?? "nil")")
            realClick(pinPoint())
            leaveCard()
            guard !engine.isPinnedActive, engine.readingStateForTesting.pinnedPoemKey == nil,
                  !engine.settings.paused, let todayResumed = engine.nextScheduledFireDate else {
                fail("today-pin unpin did not clear pin/restore interval: pinned=\(engine.isPinnedActive) timer=\(String(describing: engine.nextScheduledFireDate))")
            }
            guard engine.currentPoem?.key == todayKey else { fail("unpinning today pin changed poem") }
            guard window.testingPinButtonHidden, window.testingHoverCapsule.isHidden, window.testingHoverButtons.allSatisfy(\.isHidden) else {
                fail("today-pin paperclip still visible after unpin")
            }
            let todayMenuAfter = menuPinState()
            guard !todayMenuAfter.hasUnpin, todayMenuAfter.status == nil else {
                fail("menu did not clear today pin: \(todayMenuAfter)")
            }
            capture("today-2-unpinned.png")
            pass("today-pin-visible=true unpinnedByRealClick=true timerRestored=\(Int(todayResumed.timeIntervalSinceNow))s")

        case "expiry":
            leaveCard()
            guard engine.isPinnedActive, let expKey = engine.currentPoem?.key, engine.nextScheduledFireDate == nil else {
                fail("expiry fixture not active at launch: pinned=\(engine.isPinnedActive) key=\(engine.currentPoem?.key ?? "nil")")
            }
            guard !window.testingPinButtonHidden, window.testingHoverCapsule.isHidden, window.testingHoverButtons.allSatisfy(\.isHidden) else {
                fail("timed pin paperclip not compact-visible at launch")
            }
            verifyCompactPinned("expiry-active")
            verifyGeometry("expiry-active")
            let expMenu = menuPinState()
            guard expMenu.hasUnpin, expMenu.status?.contains("已固定") == true else { fail("timed menu status missing: \(expMenu)") }
            capture("expiry-1-active.png")
            log("EXPIRY-START key=\(expKey) status=\(expMenu.status ?? "nil")")
            let deadline = Date().addingTimeInterval(9.0)
            while engine.isPinnedActive && Date() < deadline {
                uiPump(0.2)
            }
            uiPump(0.4)
            guard !engine.isPinnedActive, engine.pinStatusText == nil else { fail("timed pin did not expire") }
            guard !engine.settings.paused, let resumed = engine.nextScheduledFireDate else { fail("expiry did not restore normal rotation timer") }
            guard engine.currentPoem?.key != expKey else { fail("expiry auto rotation did not move to next poem") }
            guard engine.readingStateForTesting.pinnedPoemKey == nil else { fail("expiry left pinned key in reading state") }
            leaveCard()
            guard window.testingPinButtonHidden, window.testingHoverCapsule.isHidden, window.testingHoverButtons.allSatisfy(\.isHidden) else {
                fail("paperclip still visible after expiry")
            }
            let afterMenu = menuPinState()
            guard !afterMenu.hasUnpin, afterMenu.status == nil else { fail("menu did not clear expired pin: \(afterMenu)") }
            capture("expiry-2-after.png")
            pass("timed-expiry-cleared=true autoAdvanced=\(engine.currentPoem?.key ?? "nil") timerRestored=\(Int(resumed.timeIntervalSinceNow))s paperclipHidden=true")

        case "restart-write":
            guard !engine.isPinnedActive else { fail("restart-write should start unpinned") }
            hoverCard()
            guard !window.testingPinButtonHidden else { fail("hover did not reveal paperclip before pin") }
            realClick(pinPoint())
            guard engine.isPinnedActive, engine.readingStateForTesting.pinUntilManual, engine.readingStateForTesting.pinnedPoemKey == initialKey else {
                fail("restart-write pin click failed")
            }
            leaveCard()
            verifyCompactPinned("restart-write")
            capture("restart-write-pinned.png")
            log("WROTE-PIN key=\(initialKey ?? "nil")")
            pass("pinned-before-exit=true key=\(initialKey ?? "nil")")

        case "restart-verify":
            leaveCard()
            let expectedKey = env["POEMENT_PIN_EXPECT_KEY"] ?? initialKey ?? ""
            guard engine.isPinnedActive, engine.currentPoem?.key == expectedKey,
                  engine.pinStatusText == localized("已固定（直到手动解除）"),
                  engine.readingStateForTesting.pinUntilManual,
                  engine.readingStateForTesting.pinnedPoemKey == expectedKey else {
                fail("restart did not restore pinned poem/state: pinned=\(engine.isPinnedActive) key=\(engine.currentPoem?.key ?? "nil") expected=\(expectedKey) status=\(String(describing: engine.pinStatusText))")
            }
            guard engine.isEffectivelyPaused, engine.nextScheduledFireDate == nil, !engine.settings.paused else {
                fail("restarted pinned state did not pause rotation")
            }
            guard !window.testingPinButtonHidden, window.testingHoverCapsule.isHidden, window.testingHoverButtons.allSatisfy(\.isHidden) else {
                fail("restarted pin paperclip not compact-visible without hover")
            }
            verifyCompactPinned("restart-verify")
            verifyGeometry("restart-verify")
            let menuRestart = menuPinState()
            guard menuRestart.hasUnpin, menuRestart.status == localized("已固定（直到手动解除）") else {
                fail("restarted menu pin state wrong: \(menuRestart)")
            }
            capture("restart-verify-1-pinned.png")
            engine.handleSystemWake(now: Date().addingTimeInterval(7200))
            uiPump(0.2)
            guard engine.currentPoem?.key == expectedKey, engine.isPinnedActive else { fail("restarted pin changed on wake") }
            realClick(pinPoint())
            leaveCard()
            guard !engine.isPinnedActive, !engine.settings.paused, let resumed = engine.nextScheduledFireDate else {
                fail("unpin after restart did not restore normal interval")
            }
            guard window.testingPinButtonHidden, window.testingHoverCapsule.isHidden else { fail("paperclip visible after restart unpin") }
            guard engine.currentPoem?.key == expectedKey else { fail("unpin after restart changed poem") }
            capture("restart-verify-2-unpinned.png")
            pass("restartPersisted=true key=\(expectedKey) releasedOnClick=true timerRestored=\(Int(resumed.timeIntervalSinceNow))s")

        default:
            fail("unknown pin scenario \(scenario)")
        }
    }

    app.run()
    return 0
}
