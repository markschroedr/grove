import MetalKit
import simd

private final class Playground: MTKView, MTKViewDelegate {
    let sim: Engine
    var keys = Set<UInt16>()
    var kind = ThrowKind.metal
    var pending = false
    var repeatAt = 0.0
    var eye = V(0.7, 2.92, 10.4)
    var yaw: Float = -0.062
    var pitch: Float = -0.072
    var hold = false, waiting = true, resetRequested = false
    var pointer = SIMD2<Float>.zero
    var elapsed = 0.0, lastTime = 0.0
    let slots = DispatchSemaphore(value: 2)
    private lazy var meter = Performance(sim.device.name)
    private let readout = CALayer()

    private func showTiming(_ ms: Double, bodies: Int) {
        guard let strip = meter.measure(ms, bodies: bodies, refresh: 20) else { return }
        let scale = bounds.width / 1920
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        readout.contents = strip
        readout.frame = CGRect(
            x: 30 * scale, y: 30 * scale, width: CGFloat(strip.width) * scale,
            height: CGFloat(strip.height) * scale)
        CATransaction.commit()
    }

    init(_ sim: Engine) {
        self.sim = sim
        super.init(frame: NSRect(x: 0, y: 0, width: 1152, height: 648), device: sim.device)
        framebufferOnly = false
        autoResizeDrawable = false
        drawableSize = CGSize(width: 1920, height: 1080)
        preferredFramesPerSecond = 60
        layer?.addSublayer(readout)
        delegate = self
    }
    required init(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        keys.insert(event.keyCode)
        guard !event.isARepeat else { return }
        switch event.keyCode {
        case 3, 18, 19, 20, 21, 23, 22:  // F, 1...6
            if let index = [18, 19, 20, 21, 23, 22].firstIndex(of: event.keyCode) {
                guard index < 4 || sim.cloth != nil else { return }
                kind = ThrowKind.allCases[index]
            }
            pending = true
            waiting = false
            hold = false
        case 37: sim.spotlight.toggle()
        case 49: waiting.toggle()
        case 15:
            resetRequested = true
            waiting = true
        case 53: NSApp.terminate(nil)
        default: break
        }
    }
    override func keyUp(with event: NSEvent) { keys.remove(event.keyCode) }
    override func rightMouseDragged(with event: NSEvent) {
        yaw += Float(event.deltaX) * 0.004
        pitch = max(-1.54, min(1.54, pitch - Float(event.deltaY) * 0.004))
    }
    override func mouseDown(with event: NSEvent) {
        hold = true
        waiting = false
        mouseDragged(with: event)
    }
    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        pointer = SIMD2(Float(p.x / bounds.width - 0.5) * 32 / 9, Float(p.y / bounds.height - 0.5) * 2)
    }
    override func mouseUp(with event: NSEvent) { hold = false }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard let drawable = currentDrawable else { return }
        let now = CACurrentMediaTime()
        let dt = min(0.1, now - lastTime)
        lastTime = now
        let d = V(sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))
        let right = unit(cross(d, up))
        func key(_ k: UInt16) -> Float { keys.contains(k) ? 1 : 0 }
        let speed: Float = (NSEvent.modifierFlags.contains(.shift) ? 45 : 6) * sqrt(sim.bodyScale)
        let motion = d * (key(13) - key(1)) + right * (key(2) - key(0)) + up * (key(14) - key(12))
        eye += motion * (Float(dt) * speed)
        if resetRequested {
            slots.wait()
            slots.wait()
            sim.reset(sim.original)
            resetRequested = false
            hold = false
            pending = false
            elapsed = 0
            slots.signal()
            slots.signal()
        }
        let camera = Camera(from: eye, to: eye + d)
        let aim = unit(d * 1.95 + pointer.x * right + pointer.y * cross(right, d))
        slots.wait()
        let cb = sim.queue.makeCommandBuffer()!
        if !waiting {
            if pending || (keys.contains(3) && now >= repeatAt && !hold) {
                sim.toss(cb, camera, kind)
                repeatAt = now + 0.28
                pending = false
            }
            elapsed += dt
            let tick = Double(sim.params.dt)
            while elapsed >= tick {
                sim.drag(cb, eye, aim, hold)
                sim.step(cb)
                elapsed -= tick
            }
        }
        sim.render(cb, drawable.texture, camera)
        cb.present(drawable)
        let count = sim.count
        cb.addCompletedHandler { [weak self, slots] buffer in
            slots.signal()
            let ms = (buffer.gpuEndTime - buffer.gpuStartTime) * 1000
            DispatchQueue.main.async { [weak self] in self?.showTiming(ms, bodies: count) }
        }
        cb.commit()
    }
}

func play(_ engine: Engine, start: Camera?) {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let view = Playground(engine)
    if let start {
        view.eye = V(start.eye.x, start.eye.y, start.eye.z)
        let d = unit(V(start.forward.x, start.forward.y, start.forward.z))
        view.yaw = atan2(d.x, -d.z)
        view.pitch = asin(d.y)
    }
    let window = NSWindow(
        contentRect: view.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered, defer: false)
    window.contentAspectRatio = NSSize(width: 16, height: 9)
    window.isReleasedWhenClosed = false
    window.title =
        "Grove  ·  F / 1–\(engine.cloth == nil ? 4 : 6): throw   L: light   Space: pause   R: reset   WASD QE: fly   Right: look   Left: grab   ·   Inspired by Olivier St-Laurent"
    window.contentView = view
    window.center()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(view)
    app.activate(ignoringOtherApps: true)
    let token = NotificationCenter.default.addObserver(
        forName: NSWindow.willCloseNotification, object: window, queue: .main
    ) { _ in NSApp.terminate(nil) }
    withExtendedLifetime((window, token)) { app.run() }
}
