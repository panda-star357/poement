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
        scenario == "long" ? "foreign300-frost-13" : "cp-26d573765f9527e5c72b"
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
        window.setFrameOrigin(NSPoint(x: 220, y: 140))
        window.orderFrontRegardless()
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            NSApp.activate(ignoringOtherApps: true)
            window.orderFrontRegardless()
            let frame = window.frame
            let cgList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let ownOnScreen = cgList.contains { ($0[kCGWindowNumber as String] as? Int) == window.windowNumber }
            liveLog("START scenario=\(scenario) appearance=\(appearanceName) pid=\(ProcessInfo.processInfo.processIdentifier) windowFrame=\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width)),\(Int(frame.height)) currentPoem=\(engine.currentPoem?.title ?? "nil") excerptCount=\(engine.excerpts.count) active=\(NSApp.isActive) onScreen=\(ownOnScreen) front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "nil")")
            if !ownOnScreen {
                liveFail("isolated desktop window not registered on screen at target frame")
            }
            if scenario == "short" || scenario == "unlocked" || scenario == "long" {
                if body.isHidden { liveFail("horizontal body is hidden") }
            }
            if scenario == "vertical" && vertical.isHidden { liveFail("vertical view is hidden") }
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
        default:
            liveFail("unknown scenario \(scenario)")
        }
    }

    app.run()
    return 0
}
