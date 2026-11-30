import AppKit

/// One choice on the wheel.
struct WheelSlice {
    let title: String
    let symbol: String
    /// Predicts the size of the result, if that makes sense.
    var estimate: (() async -> String?)?
    let run: ([URL]) -> Void
}

/// The ring of choices. Accepts drops, clicks and arrow keys.
final class WheelView: NSView {
    static let side: CGFloat = 460
    private let inner: CGFloat = 80
    private let outer: CGFloat = 216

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

        // A soft disc so text is readable over anything.
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -4), blur: 14,
                          color: NSColor.black.withAlphaComponent(0.35).cgColor)
        NSColor.windowBackgroundColor.withAlphaComponent(0.9).setFill()
        circle(outer + 6).fill()
        context.restoreGState()

        for (index, slice) in slices.enumerated() {
            let middle = .pi / 2 - CGFloat(index) * step
            let gap: CGFloat = slices.count > 1 ? 0.014 : 0
            let path = NSBezierPath()
            let from = (middle + step / 2 - gap) * 180 / .pi
            let to = (middle - step / 2 + gap) * 180 / .pi
            path.appendArc(withCenter: centre, radius: outer, startAngle: from, endAngle: to, clockwise: true)
            path.appendArc(withCenter: centre, radius: inner, startAngle: to, endAngle: from, clockwise: false)
            path.close()
            let chosen = index == selected
            (chosen ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.07)).setFill()
            path.fill()

            let colour: NSColor = chosen ? .white : .labelColor
            let radius = (inner + outer) / 2
            let spot = CGPoint(x: centre.x + radius * cos(middle), y: centre.y + radius * sin(middle))
            let configuration = NSImage.SymbolConfiguration(pointSize: 22, weight: .regular)
                .applying(.init(paletteColors: [chosen ? .white : .controlAccentColor]))
            if let icon = NSImage(systemSymbolName: slice.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) {
                icon.draw(in: NSRect(x: spot.x - icon.size.width / 2, y: spot.y + 6,
                                     width: icon.size.width, height: icon.size.height))
            }
            let width: CGFloat = slices.count > 6 ? 92 : 112
            write(slice.title, size: 12, weight: .semibold, colour: colour,
                  in: NSRect(x: spot.x - width / 2, y: spot.y - 30, width: width, height: 32))
        }

        NSColor.windowBackgroundColor.setFill()
        circle(inner - 6).fill()
        let title = selected.map { slices[$0].title } ?? heading
        write(title, size: 13, weight: .semibold, colour: .labelColor,
              in: NSRect(x: centre.x - 62, y: centre.y - 4, width: 124, height: 40))
        let detail = selected.flatMap { estimates[$0] } ?? "Esc to close"
        write(detail, size: 11, weight: .regular, colour: .secondaryLabelColor,
              in: NSRect(x: centre.x - 60, y: centre.y - 36, width: 120, height: 28))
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
