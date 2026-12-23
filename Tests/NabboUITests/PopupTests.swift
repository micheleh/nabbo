import AppKit
import CryptoKit
import NabboCore
import SwiftUI
import Testing
@testable import NabboUI

@Suite(.serialized) struct PopupTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "nabbo-ui-\(UUID().uuidString)")

    private func model(_ clips: [(String, Bool)]) throws -> PopupModel {
        let library = try Library(store: Store(folder: folder, key: SymmetricKey(size: .bits256)), limit: 500)
        library.change { h in _ = h.merge(clips.map { Clip(content: ClipContent(text: $0.0), pinned: $0.1) }) }
        let model = PopupModel(library: library)
        model.open()
        return model
    }

    @discardableResult
    private func press(_ model: PopupModel, _ code: Int, _ flags: NSEvent.ModifierFlags = []) -> Bool {
        model.handle(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                      context: nil, characters: "x", charactersIgnoringModifiers: "x", isARepeat: false,
                                      keyCode: UInt16(code))!)
    }

    @Test func keys() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([("P", true), ("Q", true), ("a", false), ("b", false)])
        var pasted: [String] = []
        m.paste = { pasted.append($0.text + ($1 ? " plain" : "")) }
        #expect(m.selected?.text == "a")
        press(m, 36); press(m, 36, .shift); press(m, 18, .command); press(m, 21, .command)
        #expect(pasted == ["a", "a plain", "P", "b"])
        press(m, 125, .option)
        #expect(m.clips.map(\.text) == ["P", "Q", "b", "a"])
        press(m, 126); press(m, 126); press(m, 126, .option)
        #expect(m.clips.map(\.text) == ["Q", "P", "b", "a"])
        #expect(m.selected?.text == "Q")
        press(m, 35, .command)
        #expect(m.clips.map(\.text) == ["P", "Q", "b", "a"])
        #expect(m.selected?.pinned == false)
        press(m, 51, .command)
        #expect(m.clips.map(\.text) == ["P", "b", "a"])
        #expect(m.selected?.text == "b")
        #expect(press(m, 0) == false)
    }

    @Test func reopeningKeepsTheViewUntilTheNextCopy() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([("P", true), ("item a", false), ("item b", false), ("c", false)])
        func copy(_ text: String) { m.library.add(ClipContent(text: text), source: nil) }
        m.query = "item"
        press(m, 125)
        let scroll = m.scroll
        m.closed(); m.open()
        #expect(m.query == "item" && m.selected?.text == "item b")
        #expect(m.scroll == scroll)

        m.closed(); copy("new"); copy("newer"); m.open()
        #expect(m.query.isEmpty && m.selected?.text == "newer")
        // Copying the same thing again counts even if the list doesn't change.
        press(m, 125)
        m.closed(); copy("newer"); m.open()
        #expect(m.selected?.text == "newer")
        // A pinned duplicate stays pinned and becomes the selection.
        m.closed(); copy("P"); m.open()
        #expect(m.selected?.text == "P" && m.selected?.pinned == true)
        press(m, 125); press(m, 125)
        m.closed(); m.open()
        #expect(m.selected?.text == "new")
        // If the clip is gone, start fresh.
        m.closed(); m.library.change { $0.delete(m.selection!) }; m.open()
        #expect(m.selected?.text == "newer")
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { self.scrollView(in: $0) }.first
    }

    @Test func reopeningKeepsTheScrollPosition() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model((1...80).map { ("clip \($0)", false) })
        let panel = PopupPanel(content: PopupView(model: m))
        panel.showForTest()
        defer { panel.orderOut(nil) }
        func settle() async throws { try await Task.sleep(for: .milliseconds(500)) }
        try await settle()
        for _ in 0..<40 { press(m, 125) }
        try await settle()
        let list = try #require(scrollView(in: panel.contentView!))
        let before = list.contentView.bounds.origin.y, rows = m.visible
        #expect(before > 300)
        #expect(rows.contains(m.selection!))

        m.closed(); panel.orderOut(nil)
        try await settle()
        m.open(); panel.showForTest()
        try await settle()
        #expect(abs(list.contentView.bounds.origin.y - before) < 1)

        // New copies bring the latest one into view, even from deep in a search.
        m.query = "clip"
        for _ in 0..<40 { press(m, 125) }
        try await settle()
        m.closed(); panel.orderOut(nil)
        for i in 1...12 { m.library.add(ClipContent(text: "new \(i)"), source: nil) }
        try await settle()
        m.open(); panel.showForTest()
        try await settle()
        #expect(m.query.isEmpty && m.selected?.text == "new 12")
        #expect(m.isOnScreen(m.selection!) == true)

        // A fresh copy also scrolls into view when the newest clip was selected.
        m.closed(); panel.orderOut(nil)
        for i in 13...20 { m.library.add(ClipContent(text: "new \(i)"), source: nil) }
        try await settle()
        m.open(); panel.showForTest()
        try await settle()
        #expect(m.selected?.text == "new 20")
        #expect(m.isOnScreen(m.selection!) == true)
    }

    @Test func returnScrollsToAClipOffScreenFirst() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        // Row heights differ, so the list has to correct its guesses as it scrolls.
        let m = try model((1...30).map { ("pin \($0)", true) } + (1...60).map { ("clip \($0)" + String(repeating: "\nline", count: $0 % 4), false) })
        var pasted: [String] = []
        m.paste = { pasted.append(String($0.text.prefix { $0 != "\n" }) + ($1 ? " plain" : "")) }
        let panel = PopupPanel(content: PopupView(model: m))
        panel.showForTest()
        defer { panel.orderOut(nil) }
        func settle() async throws { try await Task.sleep(for: .milliseconds(400)) }
        try await settle()
        let list = try #require(scrollView(in: panel.contentView!))
        /// Turns the mouse wheel, which moves the list and leaves the selection.
        func scroll(to y: CGFloat) async throws {
            for _ in 0..<60 {
                let left = y - list.contentView.bounds.minY
                if abs(left) < 1 { break }
                let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                                 wheel1: Int32(-min(max(left, -300), 300)), wheel2: 0, wheel3: 0))
                list.scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
                try await Task.sleep(for: .milliseconds(10))
            }
            try await settle()
            #expect(abs(list.contentView.bounds.minY - y) < 50)
        }
        func returnKey(_ flags: NSEvent.ModifierFlags = []) -> [String] { pasted = []; press(m, 36, flags); return pasted }

        // On screen: at once.
        #expect(m.selected?.text.hasPrefix("clip 1") == true)
        #expect(returnKey() == ["clip 1"])
        #expect(returnKey(.shift) == ["clip 1 plain"])

        // Off screen, both ways: scroll, then paste.
        for (y, flags, expected) in [(0, [], "clip 1"), (2000, .shift, "clip 1 plain")] as [(CGFloat, NSEvent.ModifierFlags, String)] {
            try await scroll(to: y)
            #expect(m.isOnScreen(m.selection!) == false)
            #expect(returnKey(flags) == [])
            try await settle()
            #expect(m.isOnScreen(m.selection!) == true)
            #expect(returnKey(flags) == [expected])
        }

        // The second press pastes even if the list hasn't got there yet.
        try await scroll(to: 0)
        #expect(returnKey() == [])
        #expect(returnKey() == ["clip 1"])
        try await settle()

        // A clip that arrives meanwhile doesn't hide that the selection is off screen.
        try await scroll(to: 2000)
        m.library.add(ClipContent(text: "new"), source: nil)
        try await settle()
        #expect(returnKey() == [])
        try await settle()

        // Straight after a key that scrolls, even from far away.
        try await scroll(to: 0)
        press(m, 125)
        #expect(returnKey() == ["clip 2"])
        try await settle()

        // Straight after typing a search, and at every moment until the list has settled.
        try await scroll(to: 0)
        for query in ["clip", "clip 4", "", "pin 2", ""] {
            m.query = query
            let expected = m.selected!.text.prefix { $0 != "\n" }
            for _ in 0..<60 {
                #expect(returnKey() == [String(expected)])
                try await Task.sleep(for: .milliseconds(2))
            }
        }

        // Straight after opening, with a fresh copy, an old clip copied again, or many new ones.
        for copies in [["fresh"], ["clip 40"], (1...30).map { "more \($0)" }] {
            m.closed(); panel.orderOut(nil)
            try await settle()
            for text in copies { m.library.add(ClipContent(text: text), source: nil) }
            m.open(); panel.showForTest()
            for _ in 0..<60 {
                #expect(returnKey() == [copies.last!])
                try await Task.sleep(for: .milliseconds(2))
            }
        }
    }

    @Test func returnNeedsAReadableClip() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([("P", true), ("a", false), ("tall", false)])
        var pasted = 0
        m.paste = { _, _ in pasted += 1 }
        let ids = m.clips.map(\.id)
        m.heading = 23
        /// The rows are 55, 55 and 600 high. Shows 400 points of the list from `y`.
        func lay(_ y: CGFloat) {
            for (i, (top, height)) in [(0, 55), (55, 55), (110, 600)].enumerated() {
                m.rows[ids[i]] = .init(index: i, count: 3, frame: CGRect(x: 0, y: top, width: 100, height: height))
            }
            m.shown = CGRect(x: 0, y: y, width: 100, height: 400)
        }
        // Not laid out yet: not known, so it pastes.
        #expect(m.isOnScreen(ids[1]) == nil)
        press(m, 36)
        #expect(pasted == 1)
        m.laidOut = ids
        lay(0)
        #expect(m.isOnScreen(ids[1]) == true)
        lay(80); #expect(m.isOnScreen(ids[1]) == true)
        lay(95); #expect(m.isOnScreen(ids[1]) == false)
        // Only its heading shows at the bottom.
        lay(-320); #expect(m.isOnScreen(ids[1]) == false)
        lay(-290); #expect(m.isOnScreen(ids[1]) == true)
        // Part of a tall clip is enough.
        lay(300); #expect(m.isOnScreen(ids[2]) == true)
        lay(680); #expect(m.isOnScreen(ids[2]) == true)
        lay(700); #expect(m.isOnScreen(ids[2]) == false)
        // Holding the key down only scrolls.
        press(m, 36)
        let held = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                    characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: true, keyCode: 36)!
        #expect(m.handle(held))
        #expect(pasted == 1)
        // The other ways to paste don't wait.
        press(m, 18, .command)
        #expect(pasted == 2)
        press(m, 36)
        #expect(pasted == 3)
    }

    @Test func draggingPastTheEdgeScrolls() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model((1...30).map { ("pin \($0)", true) } + (1...60).map { ("clip \($0)", false) })
        let panel = PopupPanel(content: PopupView(model: m))
        panel.showForTest()
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(500))
        let list = try #require(scrollView(in: panel.contentView!))
        let area = panel.convertToScreen(list.convert(list.bounds, to: nil))
        func offset() -> CGFloat { list.contentView.bounds.minY }
        func text(_ i: Int) -> String { m.clips[i].text }
        /// Picks the clip up where it is, then holds the pointer still at `y` on the screen.
        func drag(_ name: String, to y: CGFloat, until done: () -> Bool) async throws {
            let id = try #require(m.clips.first { $0.text == name }?.id)
            let row = try #require(m.rows[id]?.frame)
            var mouse: NSPoint? = NSPoint(x: area.midX, y: area.maxY - (row.midY - m.shown.minY))
            m.pointer = { mouse }
            m.dragging = id
            try await Task.sleep(for: .milliseconds(100))
            #expect(m.clips.first { $0.id == id }?.text == name)
            // Across a few rows first, which animates them.
            let from = mouse!.y
            for step in 1...8 {
                mouse?.y = from + (y - from) * CGFloat(step) / 8
                try await Task.sleep(for: .milliseconds(30))
            }
            for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(50)) }
            // It must stay put once there.
            try await Task.sleep(for: .milliseconds(300))
            #expect(done())
            mouse = nil
            try await Task.sleep(for: .milliseconds(100))
            #expect(m.dragging == nil)
        }

        #expect(offset() > 300)
        // The last pinned clip, to the top, with the pointer over the search field.
        try await drag("pin 30", to: area.maxY + 20) { text(0) == "pin 30" && offset() < 10 }
        #expect(m.clips.dropFirst().prefix(29).map(\.text) == (1...29).map { "pin \($0)" })
        // Back down, just inside the edge. It stops at the last pinned place, without running on.
        try await drag("pin 30", to: area.minY + 5) { text(29) == "pin 30" }
        let stopped = offset()
        #expect(stopped > 300 && stopped < 1500)
        #expect(m.clips.map(\.text) == (1...30).map { "pin \($0)" } + (1...60).map { "clip \($0)" })

        // A recent clip, to the end of the list and back to the first recent place.
        m.select(m.clips[31].id); press(m, 126)
        try await Task.sleep(for: .milliseconds(500))
        try await drag("clip 1", to: area.minY - 60) { text(89) == "clip 1" }
        try await drag("clip 1", to: area.maxY + 60) { text(30) == "clip 1" }
        #expect(m.clips.map(\.text) == (1...30).map { "pin \($0)" } + (1...60).map { "clip \($0)" })
    }

    @Test func draggingOverATallerRowIsStable() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([("small", false), ("tall", false)])
        let small = m.clips[0].id, tall = m.clips[1].id
        func lay() {
            var y: CGFloat = 0
            for (i, clip) in m.clips.enumerated() {
                let height: CGFloat = clip.id == tall ? 200 : 30
                m.rows[clip.id] = .init(index: i, count: 2, frame: CGRect(x: 0, y: y, width: 100, height: height))
                y += height
            }
        }
        lay(); m.dragging = small
        m.drag(to: 100); lay()
        #expect(m.clips[0].id == small)
        for _ in 0..<3 { m.drag(to: 210); lay(); #expect(m.clips[0].id == tall) }
        for _ in 0..<3 { m.drag(to: 20); lay(); #expect(m.clips[0].id == small) }
    }

    @Test func dragScrollSpeed() {
        func speed(_ y: CGFloat, from start: CGFloat = 250) -> CGFloat { DragScroll.speed(at: y, from: start, height: 500) }
        #expect(speed(250) == 0)
        #expect(speed(20) < 0 && speed(-30) < speed(20))
        #expect(speed(480) > 0 && speed(530) > speed(480))
        // Picked up at the edge: no scrolling until it moves that way.
        #expect(speed(480, from: 480) == 0 && speed(470, from: 480) == 0 && speed(490, from: 480) > 0)
    }

    @Test func panelKeepsItsFrame() {
        let screen = NSRect(x: 0, y: 0, width: 1400, height: 900), other = NSRect(x: 1400, y: 0, width: 1400, height: 900)
        let panel = PopupPanel(content: EmptyView())
        #expect(panel.styleMask.contains(.resizable))
        panel.place(in: screen, screens: [screen, other])
        #expect(panel.frame.size == PopupPanel.standardSize)
        let mine = NSRect(x: 1500, y: 100, width: 700, height: 420)
        panel.setFrame(mine, display: false)
        panel.place(in: screen, screens: [screen, other])
        #expect(panel.frame == mine)
        // Its screen was unplugged: come back, with the same size.
        panel.place(in: screen, screens: [screen])
        #expect(screen.contains(panel.frame) && panel.frame.size == mine.size)
    }

    @Test func staysOpenOnlyForSnagitCapture() {
        #expect(AppDelegate.isCaptureTool("com.techsmith.snagit.capturehelper2022"))
        #expect(!AppDelegate.isCaptureTool("com.TechSmith.Snagit2022"))
        #expect(!AppDelegate.isCaptureTool("com.google.Chrome") && !AppDelegate.isCaptureTool(nil))
    }

    @Test func tagEditing() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([("a", false)])
        press(m, 17, .command)
        #expect(m.editingTags)
        m.newTag = "one, two"
        press(m, 36)
        m.newTag = "three"
        press(m, 36); press(m, 51); press(m, 36)
        #expect(m.selected?.tags == ["one", "two"])
        #expect(!m.editingTags)
    }

    @Test func secretsStartMaskedAndKeysChangeThat() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let key = "AKIA" + "EXAMPLEEXAMPLE00"
        let m = try model([(key, false), ("plain", false)])
        #expect(m.clips.map(\.hidden) == [true, false])
        #expect(m.selected?.text == key && m.revealed.isEmpty)
        // Revealing lasts until the popup closes.
        press(m, 15, .command)
        #expect(m.revealed == [m.selection!] && m.selected?.hidden == true)
        m.closed(); m.open()
        #expect(m.revealed.isEmpty)
        // Not hiding it lasts, even when it's copied again as a secret.
        press(m, 4, .command)
        #expect(m.selected?.hidden == false)
        m.library.add(ClipContent(text: key, concealed: true), source: nil)
        #expect(m.clips.map(\.hidden) == [false, false])
        press(m, 4, .command)
        #expect(m.selected?.hidden == true)
    }

    @Test func selectingAnImageKeepsItsSize() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([("a", false)])
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600, pixelsHigh: 600, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        m.library.add(ClipContent(png: bitmap.representation(using: .png, properties: [:])), source: nil)
        let image = try #require(m.clips.first { $0.kind == .image }), text = try #require(m.clips.first { $0.kind != .image })
        // Cached first, so the row is measured with the picture and not its placeholder.
        #expect(await m.library.thumbnail(of: image) != nil)
        let host = NSHostingView(rootView: PopupView(model: m).frame(width: 600, height: 400))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.showForTest()
        defer { window.close() }
        func height(selecting id: UUID) async throws -> CGFloat {
            m.select(id)
            try await Task.sleep(for: .milliseconds(500))
            return try #require(m.rows[image.id]).frame.height
        }
        let before = try await height(selecting: text.id)
        #expect(before >= 90)
        #expect(try await height(selecting: image.id) == before)
    }

    @Test func onlyLargeImagesAreResized() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([])
        var added = Set<UUID>()
        func add(_ width: Int, _ height: Int, scale: Int = 1) async throws -> UUID {
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                          hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            bitmap.size = NSSize(width: width / scale, height: height / scale)
            m.library.add(ClipContent(png: bitmap.representation(using: .png, properties: [:])), source: nil)
            let clip = try #require(m.library.history.clips.first { $0.kind == .image && !added.contains($0.id) })
            added.insert(clip.id)
            let size = try #require(await m.library.thumbnail(of: clip)).size
            #expect(abs(size.width - CGFloat(width / scale)) < 0.5 && abs(size.height - CGFloat(height / scale)) < 0.5)
            return clip.id
        }
        let small = try await add(40, 30), retina = try await add(100, 80, scale: 2), large = try await add(600, 600)
        // The first row also holds the heading, so it isn't an image.
        m.library.add(ClipContent(text: "a"), source: nil)
        let host = NSHostingView(rootView: PopupView(model: m).frame(width: 600, height: 600))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.showForTest()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        // 14 of each row is padding.
        for (id, height) in [(small, 30.0), (retina, 40), (large, 270)] {
            #expect(abs(try #require(m.rows[id]).frame.height - 14 - height) < 0.5)
        }
    }

    @Test(.enabled(if: visibleTestWindows, "Needs keyboard focus. Set NABBO_VISIBLE_TESTS=1."))
    func clickingTheEyeRevealsAndHidesAgain() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([("plain", false), ("AKIA" + "EXAMPLEEXAMPLE00", false)])
        var pastes = 0
        m.paste = { _, _ in pastes += 1 }
        let panel = PopupPanel(content: PopupView(model: m))
        // Clicks on buttons only count in the key window.
        panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(500))
        let secret = m.clips[1]
        #expect(secret.hidden)
        // The eye is left of the row's ⌘2.
        func click(x: CGFloat = 548, count: Int = 1) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                panel.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: panel.frame.height - 118), modifierFlags: [],
                                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                                   context: nil, eventNumber: 0, clickCount: count, pressure: 1)!)
            }
        }
        click()
        try await Task.sleep(for: .milliseconds(600))
        #expect(m.revealed == [secret.id] && m.selection == secret.id)
        // Only until the popup closes: the clip itself stays hidden.
        #expect(m.clips[1].hidden)
        click()
        try await Task.sleep(for: .milliseconds(600))
        #expect(m.revealed.isEmpty)
        // Double-clicking a row pastes it, but not on the eye.
        click(); click(count: 2)
        try await Task.sleep(for: .milliseconds(600))
        #expect(pastes == 0)
        click(x: 300); click(x: 300, count: 2)
        try await Task.sleep(for: .milliseconds(600))
        #expect(pastes == 1)
    }

    @Test(.enabled(if: visibleTestWindows, "Needs keyboard focus. Set NABBO_VISIBLE_TESTS=1."))
    func clickingThePinUnpins() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([("P", true), ("Q", true), ("R", true), ("a", false)])
        var pastes = 0
        m.paste = { _, _ in pastes += 1 }
        let panel = PopupPanel(content: PopupView(model: m))
        panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(500))
        // The pin of the first row, left of its ⌘1. The list starts below the search field.
        let row = try #require(m.rows[m.clips[0].id]).frame
        func click(count: Int = 1) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                panel.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: 548, y: panel.frame.height - 48 - row.maxY + 16), modifierFlags: [],
                                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                                   context: nil, eventNumber: 0, clickCount: count, pressure: 1)!)
            }
        }
        // Double-clicking a row pastes it, but not on the pin.
        click(); click(count: 2)
        try await Task.sleep(for: .milliseconds(600))
        #expect(pastes == 0)
        #expect(m.clips.map(\.pinned) == [true, true, true, false])
        click()
        try await Task.sleep(for: .milliseconds(600))
        #expect(m.clips.map(\.text) == ["Q", "R", "P", "a"])
        #expect(m.clips.map(\.pinned) == [true, true, false, false])
        #expect(m.selected?.text == "P" && pastes == 0)
    }

    @Test func concealedClipsAreSavedButMasked() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let board = NSPasteboard(name: .init("nabbo-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("correct horse", forType: .string)
        #expect(!Clipboard.read(board).concealed)
        board.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        let content = Clipboard.read(board)
        #expect(content == ClipContent(text: "correct horse", concealed: true))
        let m = try model([])
        m.library.add(content, source: nil)
        #expect(m.clips.map(\.text) == ["correct horse"] && m.clips[0].hidden)
    }

    private var payloads: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "payloads").path())) ?? []
    }

    @Test func undoRestoresDeletedClipsInReverseOrder() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([("P", true), ("a", false), ("b", false)])
        m.library.add(ClipContent(png: Data([1, 2])), source: "Test")
        m.library.add(ClipContent(text: "rich", html: Data("<b>rich</b>".utf8)), source: nil)
        m.library.change { h in
            h.setTags(["x", "y"], id: h.clips[1].id); h.setHidden(true, id: h.clips[1].id)
        }
        let before = m.clips
        #expect(payloads.count == 2)
        m.select(before[1].id)
        press(m, 51, .command); press(m, 51, .command)
        m.delete(m.clips[0]) // The pinned one, as from the context menu.
        #expect(m.clips.map(\.text) == ["a", "b"])
        #expect(m.showsUndoHint)
        // The saved index no longer has them, but their payloads wait.
        m.library.saveNow()
        #expect(payloads.count == 2)
        for expected in [before[0], before[2], before[1]] {
            press(m, 6, .command)
            #expect(m.selected == expected)
        }
        #expect(m.clips == before && !m.showsUndoHint)
        #expect(m.library.content(of: before[1]).html == Data("<b>rich</b>".utf8))
        #expect(m.library.content(of: before[2]).png == Data([1, 2]))
        press(m, 6, .command)
        #expect(m.clips == before)
        // Also after closing the popup, but by then without the hint.
        press(m, 51, .command)
        m.closed(); m.open()
        #expect(!m.showsUndoHint)
        press(m, 6, .command)
        #expect(m.clips == before)
    }

    @Test func undoAfterCopyingAgain() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([("a", false)])
        let image = ClipContent(png: Data([1, 2]))
        m.library.add(image, source: nil)
        let old = m.clips[0]
        m.delete(old)
        m.library.add(image, source: nil)
        #expect(payloads.count == 2)
        press(m, 6, .command)
        #expect(m.clips.map(\.id) == [old.id, m.clips[1].id] && m.clips.count == 2)
        #expect(payloads == [old.id.uuidString])
        #expect(m.library.content(of: old) == image)
        // Both the clip and its copy deleted: still one clip.
        m.delete(old)
        m.library.add(image, source: nil)
        m.delete(m.clips[0])
        press(m, 6, .command); press(m, 6, .command)
        #expect(m.clips.count == 2 && m.clips[0].id == old.id)
        #expect(payloads == [old.id.uuidString])
    }

    @Test func deletedPayloadsAreRemovedInTheEnd() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder, key: SymmetricKey(size: .bits256))
        let library = try Library(store: store, limit: 500)
        func addAndDelete(_ byte: UInt8) -> UUID {
            library.add(ClipContent(png: Data([byte])), source: nil)
            let id = library.history.clips[0].id
            library.delete(id)
            return id
        }
        #expect(library.undoTime == .seconds(300))
        // When the time is up. Restoring and deleting again starts a new wait.
        library.undoTime = .milliseconds(300)
        _ = addAndDelete(1)
        #expect(payloads.count == 1)
        try await Task.sleep(for: .milliseconds(700))
        #expect(payloads.isEmpty && library.undoDelete() == nil)
        // On quit.
        library.undoTime = .seconds(300)
        _ = addAndDelete(2)
        library.finish()
        #expect(payloads.isEmpty && library.undoDelete() == nil)
        // At the next start, if Nabbo was stopped without quitting.
        _ = addAndDelete(3)
        library.saveNow()
        #expect(payloads.count == 1)
        #expect(try Library(store: store, limit: 500).history.clips.isEmpty)
        #expect(payloads.isEmpty)
        // Which leaves nothing to restore here.
        #expect(library.undoDelete() == nil && library.history.clips.isEmpty)
    }

    @Test func undoGoesToTheTextOnceItChanges() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([("apple", false), ("apricot", false), ("b", false)])
        // Deleted during a search: ⌘Z restores, until the search changes.
        m.query = "ap"
        m.delete(m.clips[0])
        m.query = "apr"
        #expect(!m.showsUndoHint)
        press(m, 6, .command)
        #expect(m.library.history.clips.count == 2)
        m.query = "ap"
        #expect(m.showsUndoHint)
        press(m, 6, .command)
        #expect(m.clips.map(\.text) == ["apple", "apricot"] && m.selected?.text == "apple")
        // An empty search restores too.
        m.delete(m.clips[0])
        m.query = ""
        press(m, 6, .command)
        #expect(m.clips.count == 3)
        // While editing tags, it's always for the text.
        m.delete(m.clips[0])
        press(m, 17, .command)
        press(m, 6, .command)
        #expect(m.clips.count == 2 && m.editingTags)
        // Deleting from the menu then goes back to the search, so ⌘Z works.
        m.delete(m.clips[0])
        #expect(!m.editingTags && m.showsUndoHint)
        press(m, 6, .command); press(m, 6, .command)
        #expect(m.clips.map(\.text) == ["apple", "apricot", "b"])
    }

    @Test func deleteKeyEditsTheSearch() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([("apple", false), ("b", false)])
        let panel = PopupPanel(content: PopupView(model: m))
        panel.onKey = { m.handle($0) }
        panel.showForTest()
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(300))
        func field(in view: NSView) -> NSTextField? {
            (view as? NSTextField) ?? view.subviews.lazy.compactMap { field(in: $0) }.first
        }
        let search: NSTextField = try #require(field(in: panel.contentView!))
        panel.makeFirstResponder(search)
        let editor = try #require(panel.firstResponder as? NSTextView)
        func send(_ code: Int, repeating: Bool = false) {
            panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                             windowNumber: panel.windowNumber, context: nil, characters: "\u{7f}",
                                             charactersIgnoringModifiers: "\u{7f}", isARepeat: repeating, keyCode: UInt16(code))!)
        }
        editor.insertText("ap", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await Task.sleep(for: .milliseconds(100))
        #expect(m.query == "ap")
        send(51)
        try await Task.sleep(for: .milliseconds(100))
        #expect(m.query.isEmpty && editor.string.isEmpty && m.clips.count == 2)
        // Still held down: no clip goes.
        send(51, repeating: true)
        #expect(m.clips.count == 2)
        // Pressed again, on the empty search.
        send(51)
        #expect(m.clips.map(\.text) == ["b"])
        send(6)
        #expect(m.clips.map(\.text) == ["apple", "b"])
    }

    @Test func permissionNameFollowsMacOS() {
        func name(_ major: Int, _ minor: Int) -> String {
            Clipboard.permissionName(on: .init(majorVersion: major, minorVersion: minor, patchVersion: 0))
        }
        #expect(name(26, 4) == "Accessibility")
        #expect(name(27, 2) == "Device Control and Data Access")
        #expect(name(27, 3) == "System & App Protection Override")
        #expect(name(28, 0) == "System & App Protection Override")
    }

    @Test func pasteRequestOpensSettingsOnlyWhenAccessIsMissing() {
        var opened: [URL] = []
        func open(_ url: URL) -> Bool {
            opened.append(url)
            return true
        }
        #expect(Clipboard.askToPaste(request: { true }, openSettings: open))
        #expect(opened.isEmpty)
        #expect(Clipboard.askToPaste(request: { false }, openSettings: open))
        #expect(opened.map(\.absoluteString) == ["x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"])
        #expect(!Clipboard.askToPaste(request: { false }, openSettings: { _ in false }))
    }

    @Test func clipboardRoundTrip() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let board = NSPasteboard(name: .init("nabbo-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let rich = ClipContent(text: "hi", html: Data("<b>hi</b>".utf8), rtf: Data("{\\rtf1 hi}".utf8))
        Clipboard.write(rich, to: board, plain: false)
        #expect(Clipboard.read(board) == rich)
        Clipboard.write(rich, to: board, plain: true)
        #expect(Clipboard.read(board) == ClipContent(text: "hi"))
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let image = ClipContent(png: bitmap.representation(using: .png, properties: [:]))
        Clipboard.write(image, to: board, plain: false)
        #expect(Clipboard.read(board) == image)
        let files = ClipContent(files: ["/Applications/Safari.app", "/tmp/a b.txt"])
        Clipboard.write(files, to: board, plain: false)
        #expect(Clipboard.read(board).files.count == 2)
        #expect(Clipboard.read(board).files.last == "/tmp/a b.txt")
    }

    @Test func imagesSurviveARestart() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder, key: SymmetricKey(size: .bits256))
        let library = try Library(store: store, limit: 1)
        library.add(ClipContent(png: Data([1, 2])), source: nil)
        library.saveNow()
        let again = try Library(store: store, limit: 1)
        #expect(again.content(of: again.history.clips[0]).png == Data([1, 2]))
        again.add(ClipContent(text: "newer"), source: nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "payloads").path()).isEmpty)
    }
}
