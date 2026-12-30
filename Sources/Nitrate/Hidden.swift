#if DEBUG
import AppKit
import WebKit

/// A debug build out of sight: its windows stay far outside the screens and see-through, and it takes commands on its
/// standard input, one a line, and answers each with a line. Lines that begin with "outside" say what would have left the
/// app or opened on the screen. Positions are points from the top left corner of the window in front.
@MainActor
enum Hidden {
    static let isOn = Places.current.hidden

    private static let corner = NSPoint(x: -30000, y: -30000)
    private static var chosen: [[URL]] = []
    private static weak var broughtToFront: NSWindow?
    private static var openMenu: NSMenu?
    /// Whether the app counts as the one the user works in. "behind" and "infront" change it.
    fileprivate static var isInFront = true

    static func begin() {
        NSApplication.shared.setActivationPolicy(.accessory)
        replace(in: NSWindow.self, [
            (#selector(NSWindow.constrainFrameRect(_:to:)), #selector(NSWindow.hidden_constrainFrameRect(_:to:))),
            (#selector(NSWindow.setFrameOrigin(_:)), #selector(NSWindow.hidden_setFrameOrigin(_:))),
            (#selector(NSWindow.setFrame(_:display:)), #selector(NSWindow.hidden_setFrame(_:display:))),
            (#selector(NSWindow.setFrame(_:display:animate:)), #selector(NSWindow.hidden_setFrame(_:display:animate:))),
            (#selector(NSWindow.makeKeyAndOrderFront(_:)), #selector(NSWindow.hidden_makeKeyAndOrderFront(_:))),
            (#selector(NSWindow.orderFront(_:)), #selector(NSWindow.hidden_orderFront(_:))),
            (#selector(NSWindow.orderFrontRegardless), #selector(NSWindow.hidden_orderFrontRegardless)),
            (#selector(NSWindow.order(_:relativeTo:)), #selector(NSWindow.hidden_order(_:relativeTo:))),
            (#selector(NSWindow.noResponder(for:)), #selector(NSWindow.hidden_noResponder(for:))),
            (#selector(getter: NSWindow.isKeyWindow), #selector(NSWindow.hidden_isKeyWindow)),
            (#selector(getter: NSWindow.isMainWindow), #selector(NSWindow.hidden_isMainWindow)),
            (#selector(getter: NSWindow.occlusionState), #selector(NSWindow.hidden_occlusionState)),
        ])
        replace(in: NSApplication.self, [
            (#selector(NSApplication.activate(ignoringOtherApps:)), #selector(NSApplication.hidden_activate(ignoringOtherApps:))),
            (NSSelectorFromString("activate"), #selector(NSApplication.hidden_activateNow)),
            (#selector(getter: NSApplication.isActive), #selector(NSApplication.hidden_isActive)),
            (#selector(getter: NSApplication.keyWindow), #selector(NSApplication.hidden_keyWindow)),
            (#selector(getter: NSApplication.mainWindow), #selector(NSApplication.hidden_mainWindow)),
        ])
        keepMenusClosed()
        let guardian = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, _ in
            MainActor.assumeIsolated { stopWhenSeen() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), guardian, .commonModes)
        Thread.detachNewThread {
            while let line = readLine() {
                Task { @MainActor in say(await answer(to: line)) }
            }
        }
    }

    /// A menu would open on the screen, wherever its window is. Instead it says what is in it and waits for `menu`.
    private static func keepMenusClosed() {
        let open: @convention(block) (NSMenu) -> Bool = { menu in
            MainActor.assumeIsolated { opened(menu) }
            return true
        }
        let openAbove: @convention(block) (AnyObject, NSMenu) -> Void = { _, menu in _ = open(menu) }
        for name in [
            "popUpMenuPositioningItem:atLocation:inView:", "popUpMenuPositioningItem:atLocation:inView:appearance:",
            "_popUpMenuPositioningItem:atLocation:inView:completionBlock:", "_popUpMenuRelativeToRect:inView:preferredEdge:",
            "_popUpMenuRelativeToRect:inView:preferredEdge:flags:options:",
            "_popUpMenuRelativeToRect:inView:width:flags:selectedItemIndexProvider:", "_popUpMenuWithEvent:forView:",
            "_popUpMenuWithContext:forView:",
        ] {
            guard let method = class_getInstanceMethod(NSMenu.self, NSSelectorFromString(name)) else { continue }
            method_setImplementation(method, imp_implementationWithBlock(open))
        }
        for name in [
            "popUpContextMenu:withEvent:forView:", "_popUpContextMenu:withEvent:forView:completionBlock:",
            "_popUpContextMenu:withContext:forView:completionBlock:",
        ] {
            guard let method = class_getClassMethod(NSMenu.self, NSSelectorFromString(name)) else { continue }
            method_setImplementation(method, imp_implementationWithBlock(openAbove))
        }
        // Pop-up buttons, and SwiftUI's `Menu` with them, go straight to this one.
        let popUp = NSSelectorFromString("popUpMenu:atLocation:width:forView:withSelectedItem:withFont:withFlags:withOptions:")
        if let method = NSClassFromString("NSCocoaMenuImpl").flatMap({ class_getInstanceMethod($0, popUp) }) {
            method_setImplementation(method, imp_implementationWithBlock(openAbove))
        }
    }

    private static func opened(_ menu: NSMenu) {
        menu.update()
        openMenu = menu
        say("outside menu \(menu.items.filter { !$0.isSeparatorItem }.map(\.title).joined(separator: " | "))")
    }

    private static func replace(in type: AnyClass, _ methods: [(Selector, Selector)]) {
        for (original, replacement) in methods {
            method_exchangeImplementations(class_getInstanceMethod(type, original)!, class_getInstanceMethod(type, replacement)!)
        }
    }

    static func say(_ line: String) {
        print(line.replacingOccurrences(of: "\n", with: "\\n"))
        fflush(stdout)
    }

    /// The files given with `choose`, or none when nothing was given.
    static func answer(_ question: String) -> [URL] {
        say("outside \(question)")
        return chosen.isEmpty ? [] : chosen.removeFirst()
    }

    /// A frame outside the screens in place of one that touches them.
    fileprivate static func away(_ frame: NSRect) -> NSRect {
        isSeen(frame) ? NSRect(origin: corner, size: frame.size) : frame
    }

    fileprivate static func moveAway(_ window: NSWindow) {
        window.alphaValue = 0
        window.setFrameOrigin(away(window.frame).origin)
        DispatchQueue.main.async {
            if window.canBecomeKey { window.becomeKey() }
            if window.canBecomeMain { window.becomeMain() }
        }
    }

    private static func isSeen(_ frame: NSRect) -> Bool {
        NSScreen.screens.contains { $0.frame.intersects(frame) }
    }

    private static func stopWhenSeen() {
        guard let window = NSApp.windows.first(where: { $0.isVisible && isSeen($0.frame) }) else { return }
        say("stopped: a window touched the screen: \(type(of: window)) \(window.title) \(window.frame)")
        exit(1)
    }

    private static var windows: [NSWindow] {
        NSApp.orderedWindows.filter { $0.isVisible && $0.canBecomeKey && $0.sheetParent == nil }
    }

    /// The window that takes the commands: a dialog, sheet or popover comes before the window it belongs to.
    fileprivate static var front: NSWindow? {
        var window = broughtToFront?.isVisible == true ? broughtToFront : windows.first
        while let above = window?.attachedSheet ?? window?.childWindows?.last(where: { $0.isVisible && $0.canBecomeKey }) {
            window = above
        }
        return window
    }

    private static func answer(to line: String) async -> String {
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        let rest = parts.count > 1 ? parts[1] : ""
        let numbers = rest.split(separator: " ").compactMap { Double($0) }
        switch parts.first {
        case "windows":
            return json(windows.map(\.title))
        case "front":
            guard let window = windows.first(where: { $0.title == rest }) else { return "error: no such window" }
            broughtToFront = window
        case "choose":
            chosen.append(rest.isEmpty ? [] : (" " + rest).components(separatedBy: " /").dropFirst().map { URL(filePath: "/" + $0) })
            return "ok"
        case "menu":
            guard let menu = openMenu, let item = menu.items.firstIndex(where: { $0.title == rest }) else {
                return "error: no such item in an open menu"
            }
            openMenu = nil
            if let submenu = menu.items[item].submenu { opened(submenu) } else { menu.performActionForItem(at: item) }
        // An item of the app's own menus, which has no key of its own.
        case "command":
            let menus = NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
            menus.forEach { $0.update() }
            guard let menu = menus.first(where: { $0.indexOfItem(withTitle: rest) >= 0 }) else { return "error: no such item" }
            menu.performActionForItem(at: menu.indexOfItem(withTitle: rest))
        case "appearance":
            NSApp.appearance = NSAppearance(named: rest == "dark" ? .darkAqua : .aqua)
        // Picks a colour, red, green and blue from 0 to 255, in the colour window, which a click on a colour has to open first.
        case "color" where numbers.count == 3:
            guard NSColorPanel.sharedColorPanelExists, NSColorPanel.shared.isVisible else { return "error: no colour window" }
            NSColorPanel.shared.color = NSColor(
                srgbRed: numbers[0] / 255, green: numbers[1] / 255, blue: numbers[2] / 255, alpha: 1)
        case "behind": isInFront = false
        case "infront":
            isInFront = true
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        case "reopen":
            _ = NSApp.delegate?.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: false)
        case "quit":
            say("ok")
            NSApp.terminate(nil)
        default:
            guard let window = front else { return "error: no window" }
            switch parts.first {
            case "list":
                // SwiftUI names its elements only when an assistive app asks for them.
                NSApp.perform(
                    NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
                try? await Task.sleep(for: .milliseconds(200))
                return json(elements(of: window))
            case "click" where numbers.count == 2: await click(window, numbers)
            case "doubleclick" where numbers.count == 2: await click(window, numbers, times: 2)
            // With "hold" at its end the mouse stays down until "release".
            case "drag" where numbers.count == 4: await drag(window, numbers, holds: rest.hasSuffix("hold"))
            case "release" where numbers.count == 2: await mouse(window, [(.leftMouseUp, numbers[0], numbers[1], 1)])
            case "type": rest.forEach { press(window, String($0), code: 0, []) }
            case "key":
                guard let problem = key(window, rest) else { break }
                return problem
            case "picture": return await pictureWithPages(of: window, to: rest)
            case "pages":
                var answers: [String] = []
                for page in pages(in: window) {
                    let answer = try? await page.callAsyncJavaScript(rest, contentWorld: .page)
                    answers.append("\(page.url?.path ?? "") \(answer.map { "\($0)" } ?? "error")")
                }
                return json(answers)
            case "size" where numbers.count == 2: window.setContentSize(NSSize(width: numbers[0], height: numbers[1]))
            case "close": (window.sheetParent ?? window).performClose(nil)
            default: return "error: unknown command"
            }
        }
        try? await Task.sleep(for: .milliseconds(400))
        return "ok"
    }

    private static func json(_ value: Any) -> String {
        let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "error: no answer"
    }

    // MARK: Mouse and keys

    private typealias Move = (type: NSEvent.EventType, x: Double, y: Double, count: Int)

    /// Sends the events from timers: a button or list that follows the mouse keeps the run loop to itself until the mouse
    /// is up, and only timers still come through then.
    /// All of them go through the app: when only the window gets a press, macOS ends every drag two seconds after a click.
    private static func mouse(_ window: NSWindow, _ moves: [Move]) async {
        for (index, move) in moves.enumerated() {
            let timer = Timer(timeInterval: Double(index + 1) * 0.05, repeats: false) { _ in
                MainActor.assumeIsolated {
                    let event = NSEvent.mouseEvent(
                        with: move.type, location: NSPoint(x: move.x, y: window.frame.height - move.y), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                        eventNumber: 0, clickCount: move.count, pressure: move.type == .leftMouseUp ? 0 : 1)
                    if let event { NSApp.postEvent(event, atStart: false) }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
        }
        try? await Task.sleep(for: .milliseconds(50 * moves.count))
    }

    private static func click(_ window: NSWindow, _ at: [Double], times: Int = 1) async {
        await mouse(window, (1...times).flatMap { count -> [Move] in
            [(.leftMouseDown, at[0], at[1], count), (.leftMouseUp, at[0], at[1], count)]
        })
    }

    private static func drag(_ window: NSWindow, _ way: [Double], holds: Bool) async {
        let steps = (1...12).map { step -> Move in
            let share = Double(step) / 12
            return (.leftMouseDragged, way[0] + (way[2] - way[0]) * share, way[1] + (way[3] - way[1]) * share, 1)
        }
        let up = holds ? [] : [Move(.leftMouseUp, way[2], way[3], 1)]
        await mouse(window, [(.leftMouseDown, way[0], way[1], 1)] + steps + up)
    }

    private static let keys: [String: (UInt16, String)] = [
        "return": (36, "\r"), "tab": (48, "\t"), "space": (49, " "), "delete": (51, "\u{7f}"), "escape": (53, "\u{1b}"),
        "left": (123, "\u{f702}"), "right": (124, "\u{f703}"), "down": (125, "\u{f701}"), "up": (126, "\u{f700}"),
        "forwarddelete": (117, "\u{f728}"), "home": (115, "\u{f729}"), "end": (119, "\u{f72b}"),
        "z": (6, "z"),
    ]

    private static func key(_ window: NSWindow, _ words: String) -> String? {
        let words = words.split(separator: " ").map(String.init)
        guard let name = words.first else { return "error: which key?" }
        guard let (code, characters) = keys[name] ?? (name.count == 1 ? (0, name) : nil) else { return "error: unknown key" }
        var flags: NSEvent.ModifierFlags = []
        if words.contains("cmd") { flags.insert(.command) }
        if words.contains("shift") { flags.insert(.shift) }
        press(window, characters, code: code, flags)
        return nil
    }

    private static func press(_ window: NSWindow, _ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            var event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
            if flags.contains(.command), code != 0,
                let real = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: type == .keyDown)
            {
                // The menu takes Shift-Command-Z for Command-Z when the event is not made as the keyboard makes it.
                real.flags = CGEventFlags(rawValue: UInt64(flags.rawValue))
                event = NSEvent(cgEvent: real)
            }
            guard let event else { continue }
            if flags.contains(.command) {
                if type == .keyDown, !window.performKeyEquivalent(with: event) {
                    NSApp.mainMenu?.performKeyEquivalent(with: event)
                }
            } else {
                window.sendEvent(event)
            }
        }
    }

    // MARK: What is in the window

    private static func pages(in window: NSWindow) -> [WKWebView] {
        window.contentView.map(views)?.compactMap { $0 as? WKWebView } ?? []
    }

    /// `cacheDisplay` leaves out what the processes of the pages draw, so pictures of them lie over them meanwhile.
    private static func pictureWithPages(of window: NSWindow, to path: String) async -> String {
        var covers: [NSView] = []
        func height(_ page: WKWebView) -> CGFloat { page.layer?.zPosition ?? 0 }
        for page in pages(in: window).sorted(by: { height($0) < height($1) }) {
            guard let picture = try? await page.takeSnapshot(configuration: nil) else { continue }
            let cover = NSImageView(image: picture)
            cover.imageScaling = .scaleAxesIndependently
            cover.frame = page.frame
            page.superview?.addSubview(cover)
            covers.append(cover)
        }
        defer { covers.forEach { $0.removeFromSuperview() } }
        return picture(of: window, to: path)
    }

    private static func picture(of window: NSWindow, to path: String) -> String {
        guard let view = window.contentView?.superview, let drawn = view.bitmapImageRepForCachingDisplay(in: view.bounds),
            let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return "error: no picture" }
        // `cacheDisplay` leaves out everything under the blur at the edge of a list, and does not know materials: the bar
        // is see-through in it and its text black. So the blur goes, the window's colour comes behind, and the text gets
        // the colour its material gives it. It also draws the text of a field twice, once for the field and once for the
        // label in it, which makes a hint as dark as typed text. So the label goes too.
        let extra = views(in: view).filter {
            let type = "\(type(of: $0))"
            let isLabelOfField = type == "NSTextFieldSimpleLabel" && ($0.superview as? NSTextField)?.isEditable == true
            return !$0.isHidden && (type.contains("ScrollPocket") || isLabelOfField)
        }
        extra.forEach { $0.isHidden = true }
        defer { extra.forEach { $0.isHidden = false } }
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: view.bounds, to: drawn)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
            NSColor.windowBackgroundColor.setFill()
            view.bounds.fill()
            drawn.draw(in: view.bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            if let root = view.layer, let context = NSGraphicsContext.current?.cgContext {
                let lists = views(in: view).filter { $0 is NSTableView && !$0.visibleRect.isEmpty }
                lists.compactMap(\.layer).forEach { tint($0, of: root, in: context) }
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        do {
            try image.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
            return "ok"
        } catch {
            return "error: \(error.localizedDescription)"
        }
    }

    private static func views(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    /// Draws the layers that a material colours: what is behind them, changed by the material's matrix.
    private static func tint(_ layer: CALayer, of root: CALayer, in context: CGContext) {
        guard !layer.isHidden, layer.opacity > 0 else { return }
        let filters = (layer.filters ?? []) + [layer.compositingFilter].compactMap { $0 }
        let matrix = filters.lazy.compactMap { filter -> [Float]? in
            guard "\(filter)".hasPrefix("vibrantColorMatrix"),
                let value = (filter as AnyObject).value(forKey: "inputColorMatrix") as? NSValue
            else { return nil }
            var numbers = [Float](repeating: 0, count: 20)
            value.getValue(&numbers, size: 80)
            return numbers
        }.first
        if let matrix, let behind = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) {
            let source = [behind.redComponent, behind.greenComponent, behind.blueComponent, 1, 1]
            let color = (0..<4).map { row in (0..<5).reduce(0) { $0 + CGFloat(matrix[row * 5 + $1]) * source[$1] } }
            let frame = layer.convert(layer.bounds, to: root)
            context.saveGState()
            context.translateBy(x: frame.minX, y: frame.maxY)
            context.scaleBy(x: 1, y: -1)
            context.beginTransparencyLayer(in: CGRect(origin: .zero, size: frame.size), auxiliaryInfo: nil)
            layer.render(in: context)
            // The colour can be see-through, and `cacheDisplay` has drawn the layer in black below.
            context.setBlendMode(.sourceIn)
            context.setFillColor(behind.cgColor)
            context.fill(CGRect(origin: .zero, size: frame.size))
            context.setBlendMode(.sourceAtop)
            context.setFillColor(NSColor(srgbRed: color[0], green: color[1], blue: color[2], alpha: color[3]).cgColor)
            context.fill(CGRect(origin: .zero, size: frame.size))
            context.endTransparencyLayer()
            context.restoreGState()
        }
        layer.sublayers?.forEach { tint($0, of: root, in: context) }
    }

    /// Goes through what assistive apps see. The nodes of SwiftUI answer the calls of `NSAccessibilityProtocol` without
    /// saying that they have it, and the cells of a list give their children only through the old call.
    private static func elements(of window: NSWindow) -> [[String: Any]] {
        func ask(_ element: NSObject, _ question: String) -> Any? {
            element.responds(to: NSSelectorFromString(question)) ? element.value(forKey: question) : nil
        }
        func children(of element: NSObject) -> [NSObject] {
            if let children = ask(element, "accessibilityChildren") as? [NSObject], !children.isEmpty { return children }
            let question = NSSelectorFromString("accessibilityAttributeValue:")
            guard element.responds(to: question) else { return [] }
            return element.perform(question, with: "AXChildren")?.takeUnretainedValue() as? [NSObject] ?? []
        }
        var found: [[String: Any]] = []
        func visit(_ element: NSObject) {
            let label = ["accessibilityLabel", "accessibilityTitle", "accessibilityPlaceholderValue"].lazy
                .compactMap { ask(element, $0) as? String }.first { !$0.isEmpty } ?? ""
            let value = ask(element, "accessibilityValue").map { "\($0)" } ?? ""
            if !label.isEmpty || !value.isEmpty, let frame = (ask(element, "accessibilityFrame") as? NSValue)?.rectValue {
                found.append([
                    "role": ask(element, "accessibilityRole") as? String ?? "", "label": label, "value": value,
                    "on": ask(element, "isAccessibilityEnabled") as? Bool ?? true,
                    "frame": [
                        frame.minX - window.frame.minX, window.frame.maxY - frame.maxY, frame.width, frame.height,
                    ].map { Int($0.rounded()) },
                ])
            }
            children(of: element).forEach(visit)
        }
        children(of: window).forEach(visit)
        return found
    }
}

extension NSWindow {
    /// Without this macOS moves a window with a title bar back onto the screen.
    @objc fileprivate func hidden_constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { Hidden.away(frame) }

    /// macOS also moves a window onto the screen when it gets a sheet.
    @objc fileprivate func hidden_setFrameOrigin(_ origin: NSPoint) {
        hidden_setFrameOrigin(Hidden.away(NSRect(origin: origin, size: frame.size)).origin)
    }

    @objc fileprivate func hidden_setFrame(_ frame: NSRect, display: Bool) {
        hidden_setFrame(Hidden.away(frame), display: display)
    }

    @objc fileprivate func hidden_setFrame(_ frame: NSRect, display: Bool, animate: Bool) {
        hidden_setFrame(Hidden.away(frame), display: display, animate: false)
    }

    @objc fileprivate func hidden_makeKeyAndOrderFront(_ sender: Any?) {
        Hidden.moveAway(self)
        hidden_makeKeyAndOrderFront(sender)
    }

    @objc fileprivate func hidden_orderFront(_ sender: Any?) {
        Hidden.moveAway(self)
        hidden_orderFront(sender)
    }

    @objc fileprivate func hidden_orderFrontRegardless() {
        Hidden.moveAway(self)
        hidden_orderFrontRegardless()
    }

    @objc fileprivate func hidden_order(_ place: NSWindow.OrderingMode, relativeTo other: Int) {
        if place != .out { Hidden.moveAway(self) }
        hidden_order(place, relativeTo: other)
    }

    /// Without this a key nobody takes makes a sound.
    @objc fileprivate func hidden_noResponder(for event: Selector) {}

    @objc fileprivate func hidden_isKeyWindow() -> Bool { NSApp.keyWindow === self }

    @objc fileprivate func hidden_isMainWindow() -> Bool { NSApp.mainWindow === self }

    /// SwiftUI and WebKit draw nothing new in a window that is covered or outside the screens.
    @objc fileprivate func hidden_occlusionState() -> NSWindow.OcclusionState { .visible }
}

/// The app the user works in stays the active one. Lists, fields and buttons only work in an active app with a key window,
/// so inside the hidden app it looks as if it were that.
extension NSApplication {
    @objc fileprivate func hidden_activate(ignoringOtherApps: Bool) {}

    @objc fileprivate func hidden_activateNow() {}

    @objc fileprivate func hidden_isActive() -> Bool { Hidden.isInFront }

    @objc fileprivate func hidden_keyWindow() -> NSWindow? { Hidden.front }

    @objc fileprivate func hidden_mainWindow() -> NSWindow? { Hidden.front.map { $0.sheetParent ?? $0.parent ?? $0 } }
}
#endif
