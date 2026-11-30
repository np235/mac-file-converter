import Foundation

/// A number that moves toward its target the way something on a spring would,
/// which is what makes the wheel feel fluid.
struct Spring {
    var value: CGFloat = 0
    var target: CGFloat = 0
    private var speed: CGFloat = 0
    var stiffness: CGFloat
    /// 1 stops without bouncing. Lower wobbles a little.
    var bounce: CGFloat

    init(stiffness: CGFloat, bounce: CGFloat = 1) {
        self.stiffness = stiffness
        self.bounce = bounce
    }

    var isSettled: Bool { abs(target - value) < 0.001 && abs(speed) < 0.02 }

    /// Jumps straight there.
    mutating func snap(to place: CGFloat? = nil) {
        value = place ?? target
        target = value
        speed = 0
    }

    mutating func advance(_ seconds: CGFloat) {
        let damping = 2 * bounce * stiffness.squareRoot()
        var left = seconds
        // Small steps keep a stiff spring steady.
        while left > 0 {
            let step = min(left, 1 / 480)
            speed += (stiffness * (target - value) - damping * speed) * step
            value += speed * step
            left -= step
        }
        if isSettled { snap(to: target) }
    }
}
