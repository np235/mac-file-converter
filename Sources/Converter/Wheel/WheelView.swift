import AppKit

/// One file type on the wheel.
struct WheelSlice {
    let title: String
    /// Predicts the size of the result, if that makes sense.
    var estimate: (() async -> String?)?
    let run: ([URL]) -> Void
}

/// The ring of file types. Accepts drops, clicks and arrow keys.
final class WheelView: NSView {
    static let side: CGFloat = 380
    private static let inner: CGFloat = 74
    private static let outer: CGFloat = 176
    /// The round middle, with a clear gap between it and the ring.
    private static let hub: CGFloat = 66
    private var inner: CGFloat { Self.inner }
    private var outer: CGFloat { Self.outer }

    /// Frosted glass in the shape of the ring and its middle.
    static func glass() -> NSVisualEffectView {
        let frame = NSRect(x: 0, y: 0, width: side, height: side)
        let glass = NSVisualEffectView(frame: frame)
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.maskImage = NSImage(size: frame.size, flipped: false) { _ in
            let centre = CGPoint(x: side / 2, y: side / 2)
            func circle(_ radius: CGFloat) -> NSBezierPath {
                NSBezierPath(ovalIn: NSRect(x: centre.x - radius, y: centre.y - radius,
                                            width: radius * 2, height: radius * 2))
            }
            let ring = circle(outer)
            ring.append(circle(inner))
            ring.windingRule = .evenOdd
            NSColor.black.setFill()
            ring.fill()
            circle(hub).fill()
            return true
        }
        return glass
    }

    private var slices: [WheelSlice] = []
    private var heading = ""
    private var urls: [URL] = []
    private var selected: Int?
    private var estimates: [Int: String] = [:]
    private var guessing: Task<Void, Never>?
    var close: () -> Void = {}

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .URL])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("File wheel")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ slices: [WheelSlice], heading: String, urls: [URL]) {
        guessing?.cancel()
        self.slices = slices
        self.heading = heading
        self.urls = urls
        selected = nil
        estimates = [:]
        needsDisplay = true
    }

    private var centre: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
    private var step: CGFloat { 2 * .pi / CGFloat(max(1, slices.count)) }

    /// Slice 0 is at the top; they go clockwise.
    func slice(at point: CGPoint) -> Int? {
        let dx = point.x - centre.x, dy = point.y - centre.y
        let distance = hypot(dx, dy)
        guard !slices.isEmpty, distance >= inner, distance <= outer + 8 else { return nil }
        var angle = atan2(dx, dy) + step / 2
        if angle < 0 { angle += 2 * .pi }
        return Int(angle / step) % slices.count
    }

    private func select(_ index: Int?) {
        guard index != selected else { return }
        selected = index
        needsDisplay = true
        guessing?.cancel()
        guard let index else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: slices[index].title, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
        guard estimates[index] == nil, let estimate = slices[index].estimate else { return }
        guessing = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let text = await estimate(), !Task.isCancelled else { return }
            self?.estimates[index] = text
            self?.needsDisplay = true
        }
    }

    private func choose(_ index: Int, urls: [URL]) {
        // The wheel may have changed in the moment since the drop.
        guard slices.indices.contains(index) else { return }
        guessing?.cancel()
        let slice = slices[index]
        close()
        slice.run(urls)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(bounds)
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        // A thin wash over the glass keeps words readable on busy backgrounds.
        let wash = dark ? NSColor.black.withAlphaComponent(0.16) : NSColor.white.withAlphaComponent(0.28)
        let line = NSColor.white.withAlphaComponent(dark ? 0.16 : 0.6)

        for (index, slice) in slices.enumerated() {
            let middle = .pi / 2 - CGFloat(index) * step
            let from = (middle + step / 2) * 180 / .pi
            let to = (middle - step / 2) * 180 / .pi
            let path = NSBezierPath()
            path.appendArc(withCenter: centre, radius: outer, startAngle: from, endAngle: to, clockwise: true)
            path.appendArc(withCenter: centre, radius: inner, startAngle: to, endAngle: from, clockwise: false)
            path.close()
            let chosen = index == selected
            if chosen {
                NSGradient(starting: NSColor.brand.withAlphaComponent(0.95),
                           ending: NSColor.brand.withAlphaComponent(0.7))?.draw(in: path, angle: -90)
            } else {
                wash.setFill()
                path.fill()
            }
            line.setStroke()
            path.lineWidth = 1
            path.stroke()

            let radius = (inner + outer) / 2
            let spot = CGPoint(x: centre.x + radius * cos(middle), y: centre.y + radius * sin(middle))
            write(slice.title, size: 17, weight: .bold, colour: chosen ? .white : .labelColor,
                  in: NSRect(x: spot.x - 40, y: spot.y - 14, width: 80, height: 28))
        }

        let middle = circle(Self.hub - 0.5)
        wash.setFill()
        middle.fill()
        (selected == nil ? line : NSColor.brand).setStroke()
        middle.lineWidth = selected == nil ? 1 : 2
        middle.stroke()

        let title = selected.map { "To \(slices[$0].title)" } ?? heading
        write(title, size: 13, weight: .semibold, colour: .labelColor,
              in: NSRect(x: centre.x - 56, y: centre.y - 6, width: 112, height: 36))
        let detail = selected.flatMap { estimates[$0] } ?? "Esc to close"
        write(detail, size: 11, weight: .regular, colour: .secondaryLabelColor,
              in: NSRect(x: centre.x - 54, y: centre.y - 34, width: 108, height: 26))
    }

    private func circle(_ radius: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: centre.x - radius, y: centre.y - radius,
                                    width: radius * 2, height: radius * 2))
    }

    private func write(_ text: String, size: CGFloat, weight: NSFont.Weight, colour: NSColor, in box: NSRect) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byWordWrapping
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: colour, .paragraphStyle: style,
        ])
        // Centres the text vertically in its box.
        let height = min(box.height, string.boundingRect(
            with: box.size, options: .usesLineFragmentOrigin).height.rounded(.up))
        string.draw(with: NSRect(x: box.minX, y: box.midY - height / 2, width: box.width, height: height),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    // MARK: - Dropping

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dragging(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { dragging(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { select(nil) }

    private func dragging(_ sender: NSDraggingInfo) -> NSDragOperation {
        select(slice(at: convert(sender.draggingLocation, from: nil)))
        guard selected != nil else { return [] }
        // Held keys limit what the other app allows. Never "move", so files stay put.
        let allowed = sender.draggingSourceOperationMask
        return [NSDragOperation.copy, .generic, .link].first { allowed.contains($0) } ?? []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let index = slice(at: convert(sender.draggingLocation, from: nil)) else { return false }
        let dropped = DragWatcher.urls(on: sender.draggingPasteboard)
        let files = dropped.isEmpty ? urls : dropped
        // Lets the drag finish before doing anything slow.
        DispatchQueue.main.async { self.choose(index, urls: files) }
        return true
    }

    // MARK: - Mouse and keyboard

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways], owner: self))
        super.updateTrackingAreas()
    }

    override func mouseMoved(with event: NSEvent) {
        if let index = slice(at: convert(event.locationInWindow, from: nil)) { select(index) }
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = slice(at: point) {
            choose(index, urls: urls)
        } else if hypot(point.x - centre.x, point.y - centre.y) < inner {
            close()
        }
    }

    override func keyDown(with event: NSEvent) {
        guard !slices.isEmpty else { return }
        switch event.keyCode {
        case 124, 125: select(((selected ?? -1) + 1) % slices.count)             // right, down
        case 123, 126: select(((selected ?? 0) + slices.count - 1) % slices.count) // left, up
        case 36, 76: if let selected { choose(selected, urls: urls) }            // Return, Enter
        case 53: close()                                                          // Escape
        default: super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) { close() }
}
