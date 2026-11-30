import AppKit

/// One choice on the wheel: a file type, or opening the app.
struct WheelSlice {
    let title: String
    /// Only for choices that aren't a file type.
    var symbol: String?
    /// Predicts the size of the result, if that makes sense.
    var estimate: (() async -> String?)?
    let run: ([URL]) -> Void
}

/// The ring of choices. Accepts drops, clicks and arrow keys.
final class WheelView: NSView {
    private static let inner: CGFloat = 72
    private static let outer: CGFloat = 176
    /// The round middle.
    private static let hub: CGFloat = 63
    /// The width and height of the wheel.
    static let side: CGFloat = outer * 2
    /// Clear space round the glass, for its shadow.
    static let margin: CGFloat = 24
    private var inner: CGFloat { Self.inner }
    private var outer: CGFloat { Self.outer }

    /// The wheel set into a round pane of Apple glass.
    static func onGlass(_ wheel: WheelView) -> NSView {
        let whole = side + margin * 2
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: whole, height: whole))
        let disc = NSRect(x: margin, y: margin, width: side, height: side)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: disc)
            glass.cornerRadius = outer
            glass.contentView = wheel
            holder.addSubview(glass)
        } else {
            let glass = NSVisualEffectView(frame: disc)
            glass.material = .hudWindow
            glass.blendingMode = .behindWindow
            glass.state = .active
            glass.maskImage = NSImage(size: disc.size, flipped: false) { rect in
                NSColor.black.setFill()
                NSBezierPath(ovalIn: rect).fill()
                return true
            }
            wheel.frame = glass.bounds
            glass.addSubview(wheel)
            holder.addSubview(glass)
        }
        return holder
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
    /// Clockwise from the top to the middle of slice 0. Chosen so that the last
    /// slice, "Open app", is always at the bottom.
    private var first: CGFloat { .pi - CGFloat(max(1, slices.count) - 1) * step }

    /// The middle of a slice as a drawing angle (anticlockwise from the right).
    private func middle(of index: Int) -> CGFloat { .pi / 2 - first - CGFloat(index) * step }

    /// Which slice is under a point. They go clockwise.
    func slice(at point: CGPoint) -> Int? {
        let dx = point.x - centre.x, dy = point.y - centre.y
        let distance = hypot(dx, dy)
        guard !slices.isEmpty, distance >= inner, distance <= outer + 8 else { return nil }
        var angle = (atan2(dx, dy) - first + step / 2).truncatingRemainder(dividingBy: 2 * .pi)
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

        // Hairlines between the choices.
        if slices.count > 1 {
            let lines = NSBezierPath()
            for index in slices.indices {
                let edge = middle(of: index) + step / 2
                lines.move(to: point(inner + 8, edge))
                lines.line(to: point(outer - 10, edge))
            }
            NSColor.labelColor.withAlphaComponent(0.14).setStroke()
            lines.lineWidth = 1
            lines.lineCapStyle = .round
            lines.stroke()
        }

        for (index, slice) in slices.enumerated() {
            let chosen = index == selected
            if chosen { highlight(index) }
            let spot = point((inner + outer) / 2, middle(of: index))
            let colour: NSColor = chosen ? .white : .labelColor
            if let symbol = slice.symbol {
                let tint: NSColor = chosen ? .white : .brand
                let look = NSImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
                    .applying(.init(paletteColors: [tint]))
                if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(look) {
                    icon.draw(in: NSRect(x: spot.x - icon.size.width / 2, y: spot.y + 1,
                                         width: icon.size.width, height: icon.size.height))
                }
                write(slice.title, size: 12, weight: .semibold, colour: colour,
                      in: NSRect(x: spot.x - 44, y: spot.y - 19, width: 88, height: 18))
            } else {
                write(slice.title, size: 17, weight: .bold, colour: colour,
                      in: NSRect(x: spot.x - 40, y: spot.y - 14, width: 80, height: 28))
            }
        }

        let middle = circle(Self.hub)
        NSColor.white.withAlphaComponent(dark ? 0.08 : 0.45).setFill()
        middle.fill()
        NSColor.white.withAlphaComponent(dark ? 0.22 : 0.8).setStroke()
        middle.lineWidth = 1
        middle.stroke()

        let chosen = selected.map { slices[$0] }
        let title = chosen.map { $0.symbol == nil ? "To \($0.title)" : $0.title } ?? heading
        write(title, size: 13, weight: .semibold, colour: .labelColor,
              in: NSRect(x: centre.x - 54, y: centre.y - 6, width: 108, height: 36))
        let detail = selected.flatMap { estimates[$0] } ?? "Esc to close"
        write(detail, size: 11, weight: .regular, colour: .secondaryLabelColor,
              in: NSRect(x: centre.x - 52, y: centre.y - 34, width: 104, height: 26))
    }

    /// A rounded blue shape filling the chosen slice.
    private func highlight(_ index: Int) {
        let corner: CGFloat = 9
        let near = inner + 3 + corner, far = outer - 7 - corner
        let path: NSBezierPath
        if slices.count == 1 {
            path = circle(far)
            path.append(circle(near))
            path.windingRule = .evenOdd
        } else {
            let at = middle(of: index)
            // Narrower in angle further in, so the gaps between slices stay even.
            let wide = step / 2 - (corner + 3) / far, narrow = step / 2 - (corner + 3) / near
            path = NSBezierPath()
            path.appendArc(withCenter: centre, radius: far, startAngle: degrees(at + wide),
                           endAngle: degrees(at - wide), clockwise: true)
            path.appendArc(withCenter: centre, radius: near, startAngle: degrees(at - narrow),
                           endAngle: degrees(at + narrow), clockwise: false)
            path.close()
        }
        NSColor.brand.setFill()
        NSColor.brand.setStroke()
        path.fill()
        path.lineWidth = corner * 2
        path.lineJoinStyle = .round
        path.stroke()
    }

    private func degrees(_ radians: CGFloat) -> CGFloat { radians * 180 / .pi }

    private func point(_ radius: CGFloat, _ angle: CGFloat) -> CGPoint {
        CGPoint(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle))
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
