import AppKit

/// One choice on the wheel: a file type, opening the app, or a file action.
struct WheelSlice {
    let title: String
    /// Only for choices that aren't a file type.
    var symbol: String?
    /// Shown in the middle while this slice is highlighted.
    var detail: String?
    /// The likeliest choice for these files. Its highlight is a lighter blue.
    var isSuggested = false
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
    /// What the round middle does, such as opening the app. nil if nothing.
    private var centreChoice: WheelSlice?
    /// The pointer is on the middle.
    private var onCentre = false
    private var heading = ""
    private var urls: [URL] = []
    private var selected: Int?
    private var estimates: [Int: String] = [:]
    private var guessing: Task<Void, Never>?
    var close: () -> Void = {}

    // The moving parts. Angles are clockwise from the top.
    /// The two edges of the blue highlight. The front one is quicker than the
    /// back one, so it stretches like liquid as it moves.
    private var low = Spring(stiffness: 260, bounce: 0.85)
    private var high = Spring(stiffness: 260, bounce: 0.85)
    private var strength = Spring(stiffness: 320)
    /// 0 is the ordinary blue, 1 the lighter blue of the suggested choice.
    private var lightness = Spring(stiffness: 280)
    /// The highlight swells toward the pointer.
    private var swell = Spring(stiffness: 240, bounce: 0.65)
    /// A soft light that trails the pointer.
    private var glowX = Spring(stiffness: 300)
    private var glowY = Spring(stiffness: 300)
    private var glow = Spring(stiffness: 200)
    /// Fades in the words in the middle.
    private var words = Spring(stiffness: 260)
    /// 1 while a slice is being pressed: the blue sinks in a little.
    private var press = Spring(stiffness: 900, bounce: 0.55)
    /// 1 while the pointer is on the middle: it fills with blue.
    private var centreLight = Spring(stiffness: 300, bounce: 0.7)
    /// A choice has been made and the wheel is about to close.
    private var choosing = false
    private var pointer: CGPoint?
    /// Until when the highlight is snapping across after letting go.
    private var snapping = Date.distantPast
    private var timer: Timer?
    private var lastFrame = Date()

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .URL])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("File wheel")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ slices: [WheelSlice], heading: String, urls: [URL], label: String = "File wheel",
              centre: WheelSlice? = nil) {
        guessing?.cancel()
        centreChoice = centre
        onCentre = false
        centreLight.snap(to: 0)
        setAccessibilityLabel(label)
        choosing = false
        press.snap(to: 0)
        self.slices = slices
        self.heading = heading
        self.urls = urls
        selected = nil
        estimates = [:]
        pointer = nil
        strength.snap(to: 0)
        glow.snap(to: 0)
        lightness.snap(to: 0)
        swell.snap(to: 0)
        words.snap(to: 1)
        needsDisplay = true
    }

    private var centre: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
    private var step: CGFloat { 2 * .pi / CGFloat(max(1, slices.count)) }
    /// Clockwise from the top to the middle of slice 0. Chosen so that the last
    /// slice, "Open app", is always at the bottom.
    private var first: CGFloat { .pi - CGFloat(max(1, slices.count) - 1) * step }

    /// The middle of a slice as a drawing angle (anticlockwise from the right).
    private func middle(of index: Int) -> CGFloat { .pi / 2 - first - CGFloat(index) * step }

    /// Whether a point is on the round middle, and the middle does something.
    func isOnCentre(_ point: CGPoint) -> Bool {
        centreChoice != nil && hypot(point.x - centre.x, point.y - centre.y) < inner - 3
    }

    /// The pointer arrived on the middle, or left it.
    private func setCentre(_ on: Bool) {
        guard on != onCentre, !choosing else { return }
        onCentre = on
        centreLight.target = on ? 1 : 0
        if on {
            select(nil, quiet: true)
            Feedback.play(.wheelHover)
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: centreChoice?.title ?? "", .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
        animate()
    }

    /// The middle is lit, for tests.
    var centreIsLit: Bool { onCentre }

    /// Which slice is under a point. They go clockwise.
    func slice(at point: CGPoint) -> Int? {
        let dx = point.x - centre.x, dy = point.y - centre.y
        let distance = hypot(dx, dy)
        guard !slices.isEmpty, distance >= inner, distance <= outer + 8 else { return nil }
        var angle = (atan2(dx, dy) - first + step / 2).truncatingRemainder(dividingBy: 2 * .pi)
        if angle < 0 { angle += 2 * .pi }
        return Int(angle / step) % slices.count
    }

    /// How far past its edge the highlighted slice holds on before letting go.
    /// About a quarter of the next slice: enough to feel it pull, not enough to
    /// make the next one hard to reach.
    private var hold: CGFloat { min(step * 0.27, 0.3) }

    /// The angle from the middle of a slice to a point, clockwise.
    private func offset(of point: CGPoint, from index: Int) -> CGFloat {
        turn(from: first + CGFloat(index) * step, to: atan2(point.x - centre.x, point.y - centre.y))
    }

    /// Like `slice(at:)`, but the highlighted slice holds on a little past its edge,
    /// so it feels sticky and doesn't flicker on the line between two.
    func stickySlice(at point: CGPoint) -> Int? {
        guard let raw = slice(at: point) else { return nil }
        guard let selected, raw != selected, slices.count > 1 else { return raw }
        return abs(offset(of: point, from: selected)) <= step / 2 + hold ? selected : raw
    }

    private func select(_ index: Int?, quiet: Bool = false) {
        // Holds still once a choice is made.
        guard index != selected, !choosing || quiet else { return }
        if selected != nil, index != nil, high.value - low.value > step * 1.08 {
            snapping = Date().addingTimeInterval(0.3)
        }
        selected = index
        words.snap(to: 0)
        words.target = 1
        aim()
        guessing?.cancel()
        guard let index else { return }
        if !quiet { Feedback.play(.wheelHover) }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: slices[index].title + (slices[index].isSuggested ? ", suggested" : ""), .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
        guard estimates[index] == nil, let estimate = slices[index].estimate else { return }
        guessing = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let text = await estimate(), !Task.isCancelled else { return }
            self?.estimates[index] = text
            self?.needsDisplay = true
        }
    }

    // MARK: - Moving

    /// The shortest way round from one angle to another.
    private func turn(from: CGFloat, to: CGFloat) -> CGFloat {
        (to - from).remainder(dividingBy: 2 * .pi)
    }

    /// Points the springs at the chosen slice, leaning a little toward the pointer.
    private func aim() {
        guard let selected else {
            strength.target = 0
            return animate()
        }
        let now = (low.value + high.value) / 2
        // The near way round, even across the bottom of the wheel.
        let goal = now + turn(from: now, to: first + CGFloat(selected) * step)
        var back = goal - step / 2, front = goal + step / 2
        if let pointer, stickySlice(at: pointer) == selected, slices.count > 1 {
            // Held on: the near edge stays put while the far edge stretches after the
            // pointer, like pulling a piece of soft glass, until it lets go.
            let off = offset(of: pointer, from: selected)
            let reach = abs(off)
            let lean = off * 0.12
            let pull = max(0, reach - step * 0.22) * 0.62
            if off >= 0 {
                back += lean * 0.5
                front += lean + pull
            } else {
                back += lean - pull
                front += lean * 0.5
            }
        }
        if strength.value < 0.05 {
            // Appears as a drop that spreads out.
            low.snap(to: goal - step * 0.12)
            high.snap(to: goal + step * 0.12)
            lightness.snap(to: slices[selected].isSuggested ? 1 : 0)
        }
        lightness.target = slices[selected].isSuggested ? 1 : 0
        let forward = goal >= now
        if Date() < snapping {
            // Just let go of a stretched slice: the edge left behind snaps across
            // quickly and the front settles, so it lands with a little bounce.
            low.stiffness = forward ? 620 : 300
            high.stiffness = forward ? 300 : 620
        } else if pointer != nil, abs(goal - now) < step * 0.3 {
            // Following the pointer within a slice: both edges keep up.
            low.stiffness = 480
            high.stiffness = 480
        } else {
            // Gliding to another slice: the front is quicker, so it flows like liquid.
            low.stiffness = forward ? 190 : 430
            high.stiffness = forward ? 430 : 190
        }
        low.target = back
        high.target = front
        strength.target = 1
        animate()
    }

    /// The pointer moved over the wheel, or left it.
    func pointerMoved(to point: CGPoint?) {
        pointer = point
        if let point, hypot(point.x - centre.x, point.y - centre.y) <= outer {
            if glow.value < 0.02 {
                glowX.snap(to: point.x)
                glowY.snap(to: point.y)
            }
            glowX.target = point.x
            glowY.target = point.y
            glow.target = 1
            let depth = (hypot(point.x - centre.x, point.y - centre.y) - (inner + outer) / 2)
                / ((outer - inner) / 2)
            swell.target = max(-1, min(1, depth)) * 3
        } else {
            glow.target = 0
            swell.target = 0
        }
        aim()
    }

    private var springs: [ReferenceWritableKeyPath<WheelView, Spring>] {
        [\.low, \.high, \.strength, \.lightness, \.swell, \.glowX, \.glowY, \.glow, \.words, \.press,
         \.centreLight]
    }

    /// Where the highlight is now, for tests.
    var highlightEdges: (low: CGFloat, high: CGFloat, strength: CGFloat) {
        (low.value, high.value, strength.value)
    }

    /// The highlighted slice, for tests.
    var selectedIndex: Int? { selected }

    var isSettled: Bool { springs.allSatisfy { self[keyPath: $0].isSettled } }

    /// Moves everything on by one moment.
    func advance(_ seconds: CGFloat) {
        for spring in springs { self[keyPath: spring].advance(seconds) }
        needsDisplay = true
    }

    /// Redraws many times a second, but only while something is moving.
    private func animate() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for spring in springs { self[keyPath: spring].snap() }
        }
        needsDisplay = true
        guard timer == nil, !isSettled else { return }
        lastFrame = Date()
        let timer = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.frameTick() }
        }
        // Keeps going while a file is being dragged.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func frameTick() {
        let now = Date()
        advance(min(1 / 30, CGFloat(now.timeIntervalSince(lastFrame))))
        lastFrame = now
        if isSettled { stopAnimating() }
    }

    func stopAnimating() {
        timer?.invalidate()
        timer = nil
    }

    /// Presses the slice in, then closes and does it.
    private func choose(_ index: Int, urls: [URL]) {
        // The wheel may have changed in the moment since the drop.
        guard slices.indices.contains(index), !choosing else { return }
        choosing = true
        guessing?.cancel()
        select(index, quiet: true)
        Feedback.play(.wheelChoose)
        let slice = slices[index]
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        press.target = 1
        animate()
        DispatchQueue.main.asyncAfter(deadline: .now() + (still ? 0 : 0.07)) { [weak self] in
            self?.press.target = 0
            self?.animate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (still ? 0.01 : 0.15)) { [weak self] in
            self?.close()
            slice.run(urls)
        }
    }

    /// Lights the middle, then closes and does what it does.
    private func chooseCentre(urls: [URL]) {
        guard let action = centreChoice, !choosing else { return }
        choosing = true
        guessing?.cancel()
        Feedback.play(.wheelChoose)
        centreLight.target = 1
        animate()
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        DispatchQueue.main.asyncAfter(deadline: .now() + (still ? 0.01 : 0.12)) { [weak self] in
            self?.close()
            action.run(urls)
        }
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(bounds)
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua

        drawGlow(context, dark: dark)

        drawTiles(dark: dark)

        drawHighlight(context)

        for (index, slice) in slices.enumerated() {
            // How much the blue is under this label: it grows and turns white as the blue arrives.
            let under = coverage(index)
            let spot = point((inner + outer) / 2 + 5 * under, middle(of: index))
            context.saveGState()
            context.translateBy(x: spot.x, y: spot.y)
            let size = 1 + 0.17 * under - 0.07 * under * max(0, press.value)
            context.scaleBy(x: size, y: size)
            if let symbol = slice.symbol {
                let tint = mix(.brand, .white, under)
                let look = NSImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
                    .applying(.init(paletteColors: [tint]))
                if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(look) {
                    icon.draw(in: NSRect(x: -icon.size.width / 2, y: 1,
                                         width: icon.size.width, height: icon.size.height))
                }
                write(slice.title, size: 12, weight: .semibold, colour: mix(.labelColor, .white, under),
                      in: NSRect(x: -44, y: -19, width: 88, height: 18))
            } else {
                write(slice.title, size: 17, weight: .bold, colour: mix(.labelColor, .white, under),
                      in: NSRect(x: -40, y: -14, width: 80, height: 28))
            }
            context.restoreGState()
        }

        let lit = max(0, min(1, centreLight.value))
        let middle = circle(Self.hub + 2 * max(0, centreLight.value))
        mix(NSColor.white.withAlphaComponent(dark ? 0.08 : 0.45), Self.blue, lit).setFill()
        if lit > 0.01 {
            NSGraphicsContext.current?.cgContext.saveGState()
            NSGraphicsContext.current?.cgContext.setShadow(offset: .zero, blur: 14 * lit,
                                                           color: Self.blue.withAlphaComponent(0.7 * lit).cgColor)
            middle.fill()
            NSGraphicsContext.current?.cgContext.restoreGState()
        } else {
            middle.fill()
        }
        mix(.white.withAlphaComponent(dark ? 0.22 : 0.8), .brand, max(strength.value * 0.8, lit)).setStroke()
        middle.lineWidth = 1 + strength.value * 0.5
        middle.stroke()

        if lit > 0.5, let action = centreChoice {
            // The middle's own choice, in white on the blue.
            let fade = (lit - 0.5) * 2
            if let symbol = action.symbol {
                let look = NSImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
                    .applying(.init(paletteColors: [NSColor.white.withAlphaComponent(fade)]))
                if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(look) {
                    icon.draw(in: NSRect(x: centre.x - icon.size.width / 2, y: centre.y + 4,
                                         width: icon.size.width, height: icon.size.height))
                }
            }
            write(action.title, size: 14, weight: .bold, colour: NSColor.white.withAlphaComponent(fade),
                  in: NSRect(x: centre.x - 54, y: centre.y - 24, width: 108, height: 22))
            return
        }

        let chosen = selected.map { slices[$0] }
        let title = chosen.map { $0.symbol == nil ? "To \($0.title)" : $0.title } ?? heading
        let fade = max(0, min(1, words.value)) * (1 - lit * 2)
        let rise = (1 - fade) * 5
        write(title, size: 13, weight: .semibold, colour: NSColor.labelColor.withAlphaComponent(fade),
              in: NSRect(x: centre.x - 54, y: centre.y - 6 - rise, width: 108, height: 36))
        let detail = selected.flatMap { estimates[$0] ?? slices[$0].detail }
            ?? (centreChoice != nil ? "The middle opens the app" : "Click away to close")
        write(detail, size: 11, weight: .regular,
              colour: NSColor.secondaryLabelColor.withAlphaComponent(0.8 * fade),
              in: NSRect(x: centre.x - 52, y: centre.y - 36 - rise, width: 104, height: 28))
    }

    /// Each choice sits on its own pale tile, with clear space round it. No colour:
    /// blue only comes with the pointer.
    private func drawTiles(dark: Bool) {
        let fill = dark ? NSColor.white.withAlphaComponent(0.07) : NSColor.white.withAlphaComponent(0.42)
        let edge = dark ? NSColor.white.withAlphaComponent(0.13) : NSColor.black.withAlphaComponent(0.07)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for index in 0..<max(1, slices.count) {
            let at = first + CGFloat(index) * step
            let tile = drop(from: at - step / 2, to: at + step / 2)
            context.saveGState()
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            // A hairline round the edge: drawn a touch bigger, then the tile replaces
            // all but its outer rim.
            tile.lineWidth = Self.corner * 2 + 1.5
            edge.setStroke()
            tile.stroke()
            context.setBlendMode(.copy)
            tile.lineWidth = Self.corner * 2
            fill.setFill()
            fill.setStroke()
            tile.fill()
            tile.stroke()
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    private func coverage(_ index: Int) -> CGFloat {
        let shown = max(0, min(1, strength.value))
        if slices.count == 1 { return shown }
        let at = first + CGFloat(index) * step
        let away = abs(turn(from: (low.value + high.value) / 2, to: at))
        let reach = (high.value - low.value) / 2
        return max(0, min(1, (reach - away) / (step * 0.45) + 0.5)) * shown
    }

    private func mix(_ from: NSColor, _ to: NSColor, _ amount: CGFloat) -> NSColor {
        guard let a = from.usingColorSpace(.sRGB), let b = to.usingColorSpace(.sRGB) else { return from }
        return a.blended(withFraction: max(0, min(1, amount)), of: b) ?? from
    }

    /// A soft light on the glass that follows the pointer.
    private func drawGlow(_ context: CGContext, dark: Bool) {
        let shown = max(0, min(1, glow.value))
        guard shown > 0.01 else { return }
        context.saveGState()
        let ring = circle(outer)
        ring.append(circle(Self.hub))
        ring.windingRule = .evenOdd
        ring.addClip()
        let at = CGPoint(x: glowX.value, y: glowY.value)
        let light = NSColor.brand.blended(withFraction: 0.5, of: .white) ?? .white
        NSGradient(starting: light.withAlphaComponent((dark ? 0.30 : 0.40) * shown),
                   ending: light.withAlphaComponent(0))?
            .draw(fromCenter: at, radius: 0, toCenter: at, radius: 95, options: [])
        context.restoreGState()
    }

    /// The two blues: the ordinary one, and a lighter one for the suggested choice.
    // Nothing marks the suggested choice until the pointer is on it.
    private static let blue = NSColor(srgbRed: 0.0, green: 0.40, blue: 0.90, alpha: 1)
    private static let lightBlue = NSColor(srgbRed: 0.34, green: 0.72, blue: 1.0, alpha: 1)
    private static let corner: CGFloat = 11
    /// Half the clear space between two tiles.
    private static let gap: CGFloat = 5

    /// A slice-shaped drop. Angles are clockwise from the top. Stroke it with a
    /// round line twice the corner size wide to round it off.
    private func drop(from start: CGFloat, to end: CGFloat, swelling: CGFloat = 0,
                      thinning: CGFloat = 0) -> NSBezierPath {
        let corner = Self.corner
        let near = inner + 4 + corner + thinning * 0.4
        let far = min(outer - 4 - corner, outer - 8 - corner + swelling) - thinning * 0.6
        let path: NSBezierPath
        if slices.count <= 1 {
            path = circle(far)
            path.append(circle(near))
            path.windingRule = .evenOdd
        } else {
            let at = .pi / 2 - (start + end) / 2
            let half = max(0, end - start) / 2
            // Narrower in angle further in, so the gaps between slices stay even.
            let wide = max(0.002, half - (corner + Self.gap) / far)
            let narrow = max(0.001, half - (corner + Self.gap) / near)
            path = NSBezierPath()
            path.appendArc(withCenter: centre, radius: far, startAngle: degrees(at + wide),
                           endAngle: degrees(at - wide), clockwise: true)
            path.appendArc(withCenter: centre, radius: near, startAngle: degrees(at - narrow),
                           endAngle: degrees(at + narrow), clockwise: false)
            path.close()
        }
        path.lineWidth = corner * 2
        path.lineJoinStyle = .round
        return path
    }

    /// Fills and rounds a drop in one go, so a fading drop doesn't double up.
    private func paint(_ path: NSBezierPath, _ colour: NSColor, alpha: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setAlpha(alpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        colour.setFill()
        colour.setStroke()
        path.fill()
        path.stroke()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// The rounded blue drop that slides between the choices. It is the same blue
    /// all round the wheel, and turns lighter only while on the suggested choice.
    private func drawHighlight(_ context: CGContext) {
        let shown = max(0, min(1, strength.value))
        guard shown > 0.01, !slices.isEmpty else { return }
        let pressed = max(0, press.value)
        // Pressed in: a little smaller and deeper blue, with a tighter glow.
        let colour = mix(mix(Self.blue, Self.lightBlue, lightness.value), .black, 0.14 * pressed)
        let squeeze = step * 0.03 * pressed
        // Stretched longer than a slice, it gets thinner, like pulled toffee.
        let stretch = max(0, (high.value - low.value) / step - 1)
        let thinning = min(14, stretch * 26)
        context.saveGState()
        context.setShadow(offset: .zero, blur: 16 - 7 * pressed, color: colour.withAlphaComponent(0.75).cgColor)
        paint(drop(from: low.value + squeeze, to: high.value - squeeze, swelling: swell.value - 6 * pressed,
                   thinning: thinning),
              colour, alpha: shown)
        context.restoreGState()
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
    override func draggingExited(_ sender: NSDraggingInfo?) {
        select(nil)
        pointerMoved(to: nil)
    }

    private func dragging(_ sender: NSDraggingInfo) -> NSDragOperation {
        let point = convert(sender.draggingLocation, from: nil)
        setCentre(isOnCentre(point))
        if !onCentre { select(stickySlice(at: point)) }
        pointerMoved(to: point)
        guard selected != nil || onCentre else { return [] }
        // Held keys limit what the other app allows. Never "move", so files stay put.
        let allowed = sender.draggingSourceOperationMask
        return [NSDragOperation.copy, .generic, .link].first { allowed.contains($0) } ?? []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let point = convert(sender.draggingLocation, from: nil)
        let dropped = DragWatcher.urls(on: sender.draggingPasteboard)
        let files = dropped.isEmpty ? urls : dropped
        if isOnCentre(point) {
            DispatchQueue.main.async { self.chooseCentre(urls: files) }
            return true
        }
        guard let index = stickySlice(at: point) else { return false }
        // Lets the drag finish before doing anything slow.
        DispatchQueue.main.async { self.choose(index, urls: files) }
        return true
    }

    // MARK: - Mouse and keyboard

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways], owner: self))
        super.updateTrackingAreas()
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        setCentre(isOnCentre(point))
        if !onCentre, let index = stickySlice(at: point) { select(index) }
        pointerMoved(to: point)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard !isOnCentre(point), let index = stickySlice(at: point) else { return }
        select(index)
        // Sinks in while held, and does it on release.
        press.target = 1
        animate()
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        setCentre(isOnCentre(point))
        if !onCentre, let index = stickySlice(at: point) { select(index) }
        pointerMoved(to: point)
    }

    override func mouseExited(with event: NSEvent) { pointerMoved(to: nil) }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if isOnCentre(point) {
            chooseCentre(urls: urls)
        } else if let index = stickySlice(at: point) {
            choose(index, urls: urls)
        } else {
            press.target = 0
            animate()
            if hypot(point.x - centre.x, point.y - centre.y) < inner { close() }
        }
    }

    override func keyDown(with event: NSEvent) {
        pointer = nil
        // The slices in turn, then the middle (if it does something), then round again.
        let stops = slices.count + (centreChoice == nil ? 0 : 1)
        let at = onCentre ? slices.count : selected
        func go(_ stop: Int) {
            if stop == slices.count {
                setCentre(true)
            } else {
                setCentre(false)
                select(stop)
            }
        }
        switch event.keyCode {
        case 124, 125 where stops > 0: go(((at ?? -1) + 1) % stops)              // right, down
        case 123, 126 where stops > 0: go(((at ?? 0) + stops - 1) % stops)       // left, up
        case 36, 76:                                                              // Return, Enter
            if onCentre { chooseCentre(urls: urls) } else if let selected { choose(selected, urls: urls) }
        case 53: close()                                                          // Escape
        default: super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) { close() }
}
