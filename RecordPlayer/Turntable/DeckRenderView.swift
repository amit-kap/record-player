import MetalKit
import Observation
import RealityKit
import SwiftUI
import TurntableCore

/// The turntable scene in a Metal view the app paces itself. RealityKit's own view redraws at the display's full
/// rate for as long as it is open; this one draws 60 frames a second while something moves fast, 30 while the record only spins,
/// and none while nothing does or the window cannot be seen.
struct DeckRenderView: NSViewRepresentable {
    let model: TurntableModel
    let place: DeckPlace
    let skin: TurntableSkin
    let cameraView: TurntableCameraView
    let adjustedPoses: [TurntableCameraView: CameraPose]
    let size: CGSize
    /// Called once, when the scene is built.
    let onReady: @MainActor (TurntableScene) -> Void
    /// Called once, when the first whole picture of the deck is on screen, so it can be revealed.
    var onShown: @MainActor () -> Void = {}
    /// How far the deck is from its first picture, 0...1, as it is built and dressed.
    var onProgress: @MainActor (Double) -> Void = { _ in }

    func makeCoordinator() -> DeckRenderer { DeckRenderer() }

    func makeNSView(context: Context) -> DeckView {
        let view = DeckView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        context.coordinator.attach(to: view)
        context.coordinator.show(cameraView, adjustedPoses: adjustedPoses, in: size)
        context.coordinator.show(place)
        context.coordinator.show(skin)
        context.coordinator.start(model: model, skin: skin, onReady: onReady, onShown: onShown, onProgress: onProgress)
        return view
    }

    func updateNSView(_ view: DeckView, context: Context) {
        context.coordinator.show(cameraView, adjustedPoses: adjustedPoses, in: size)
        context.coordinator.show(place)
        context.coordinator.show(skin)
    }

    static func dismantleNSView(_ view: DeckView, coordinator: DeckRenderer) {
        coordinator.stop()
    }
}

/// The view the deck is drawn into. On a screen with one pixel to a point the picture is drawn with two and shrunk as
/// it is shown, so edges and the deck's lettering are as smooth there as on a Retina display.
final class DeckView: MTKView {
    /// The largest picture drawn for a smaller screen: a 5K display's.
    private static let largest: CGFloat = 5120 * 2880

    override init(frame: CGRect, device: (any MTLDevice)?) {
        super.init(frame: frame, device: device)
        autoResizeDrawable = false
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("the deck's view is only made in code") }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        fitDrawable()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        fitDrawable()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        fitDrawable()
    }

    private func fitDrawable() {
        let screen = convertToBacking(bounds).size
        guard let window, screen.width >= 1, screen.height >= 1 else { return }
        var finer: CGFloat = 1
        // The graphics of an Intel Mac have no room for it.
        if device?.supportsFamily(.apple7) == true {
            finer = max(1, min(2 / window.backingScaleFactor, sqrt(Self.largest / (screen.width * screen.height))))
        }
        let size = CGSize(width: (screen.width * finer).rounded(), height: (screen.height * finer).rounded())
        if drawableSize != size { drawableSize = size }
    }
}

/// Draws the scene with RealityKit, straight into the window. While the deck moves from one place to another it draws
/// one picture in each and shows them mixed.
@MainActor
final class DeckRenderer: NSObject, MTKViewDelegate {
    /// Frames a second while something moves fast: the arm dragged, the camera gliding, a record changing.
    static let frameRate: Int = {
        #if DEBUG
        // `--fps N` (debug) changes the frame rate, for measuring its cost.
        if let flag = CommandLine.arguments.firstIndex(of: "--fps"), CommandLine.arguments.count > flag + 1,
           let value = Int(CommandLine.arguments[flag + 1]) { return value }
        #endif
        return 60
    }()
    /// Frames a second while the record only spins. It turns slowly enough that the eye can't tell, and the
    /// deck costs about a third less to draw.
    static let spinningFrameRate = 30
    /// Calm frames in a row before drawing slows down, so a pause in a drag doesn't flicker between rates.
    private static let calmBeforeSlowing = 10
    /// Frames drawn after the last movement before drawing stops, so shadows and new textures have settled.
    private static let settleFrames = 20
    /// How often the scene moves on while the window cannot be seen, in seconds. Music keeps playing then, and
    /// the needle and the track shown follow it.
    private static let unseenStep: TimeInterval = 0.25
    private static let pixelFormat = MTLPixelFormat.bgra8Unorm_srgb

    private weak var view: MTKView?
    private var scene: TurntableScene?
    private var model: TurntableModel?
    private var renderer: RealityRenderer?
    private var placeFade: PlaceFadePass?
    private var queue: (any MTLCommandQueue)?
    /// RealityKit signals this when a picture is drawn; showing it waits for that.
    private var pictureDrawn: (any MTLSharedEvent)?
    private var frame: UInt64 = 0
    /// The pictures of the place the deck leaves and the one it comes to, while one fades into the other.
    private var pictures: [any MTLTexture] = []
    private var lastFrame = CACurrentMediaTime()
    private var restFrames = 0
    private var calmFrames = 0
    private var unseenTimer: Timer?
    /// Wakes the resting view when the place the deck stands in next moves by itself.
    private var placeTimer: Timer?
    private var motion: (any NSObjectProtocol)?
    /// The view, poses and size asked for last. They can arrive while the scene is still being built.
    private var wanted: (view: TurntableCameraView, poses: [TurntableCameraView: CameraPose], size: CGSize)?
    /// The skin asked for last. It can arrive while the scene is still being built.
    private var wantedSkin: TurntableSkin?
    /// The place asked for last. It can arrive while the scene is still being built.
    private var wantedPlace: DeckPlace?
    private var occlusion: (any NSObjectProtocol)?
    /// Whether the window could be seen when last checked.
    private var wasSeen = true
    /// Called once the first whole picture is drawn; nil after.
    private var onShown: (@MainActor () -> Void)?
    /// When the scene was built. The deck is shown once its record is dressed, or after `dressingWait` at most.
    private var builtAt: CFTimeInterval?
    private static let dressingWait: CFTimeInterval = 1.5

    func attach(to view: MTKView) {
        self.view = view
        view.colorPixelFormat = Self.pixelFormat
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = Self.frameRate
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.delegate = self
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        if let device = view.device {
            queue = device.makeCommandQueue()
            pictureDrawn = device.makeSharedEvent()
            placeFade = PlaceFadePass(device: device, target: Self.pixelFormat)
        }
        occlusion = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.seenMayHaveChanged() }
        }
        // With Reduce Motion the place stands still; turning it off again must wake a resting view.
        motion = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let scene = self.scene else { return }
                scene.placeMayMove = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                self.wake()
            }
        }
    }

    func start(
        model: TurntableModel, skin: TurntableSkin, onReady: @escaping @MainActor (TurntableScene) -> Void,
        onShown: @escaping @MainActor () -> Void, onProgress: @escaping @MainActor (Double) -> Void
    ) {
        self.model = model
        self.onShown = onShown
        Task {
            guard let scene = try? await TurntableScene(
                spec: model.spec, skin: wantedSkin ?? skin, place: wantedPlace ?? .initial,
                trackStarts: model.trackStarts, progress: onProgress
            ), let renderer = try? RealityRenderer() else { return }
            renderer.entities.append(scene.root)
            renderer.activeCamera = scene.camera
            renderer.cameraSettings.antialiasing = .multisample4X
            if let wanted {
                scene.adjustedPoses = wanted.poses
                scene.show(wanted.view, in: wanted.size, animated: false)
            }
            if let wantedSkin { scene.show(wantedSkin, animated: false) }
            if let wantedPlace { scene.show(wantedPlace) }
            scene.placeFollowsWallClock()
            scene.placeMayMove = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            self.scene = scene
            self.renderer = renderer
            builtAt = CACurrentMediaTime()
            onProgress(0.9)
            onReady(scene)
            wake()
        }
    }

    func show(_ cameraView: TurntableCameraView, adjustedPoses: [TurntableCameraView: CameraPose], in size: CGSize) {
        // SwiftUI asks again on every update of the views around this one; only a real change draws.
        if let wanted, wanted.view == cameraView, wanted.poses == adjustedPoses, wanted.size == size { return }
        wanted = (cameraView, adjustedPoses, size)
        guard let scene else { return }
        if scene.adjustedPoses != adjustedPoses { scene.adjustedPoses = adjustedPoses }
        scene.show(cameraView, in: size)
        wake()
    }

    /// Fades the deck to `skin`.
    func show(_ skin: TurntableSkin) {
        guard wantedSkin != skin else { return }
        wantedSkin = skin
        guard let scene else { return }
        scene.show(skin)
        wake()
    }

    /// Moves the deck to `place`, once it is built.
    func show(_ place: DeckPlace) {
        guard wantedPlace != place else { return }
        wantedPlace = place
        guard let scene else { return }
        scene.show(place)
        wake()
    }

    func stop() {
        unseenTimer?.invalidate()
        unseenTimer = nil
        placeTimer?.invalidate()
        placeTimer = nil
        if let occlusion { NotificationCenter.default.removeObserver(occlusion) }
        if let motion { NSWorkspace.shared.notificationCenter.removeObserver(motion) }
        occlusion = nil
        view?.isPaused = true
    }

    // MARK: Pacing

    private var isSeen: Bool {
        #if DEBUG
        // `--draw-unseen` keeps drawing behind other windows, so the picture can be checked from the command line.
        if CommandLine.arguments.contains("--draw-unseen") { return true }
        #endif
        guard let window = view?.window else { return true }
        return window.occlusionState.contains(.visible)
    }

    /// Every window reports when it is covered or uncovered; only a change to this one matters.
    private func seenMayHaveChanged() {
        let seen = isSeen
        guard seen != wasSeen else { return }
        wasSeen = seen
        wake()
    }

    /// Starts drawing again. With the window out of sight the scene only moves on, a few times a second.
    private func wake() {
        placeTimer?.invalidate()
        placeTimer = nil
        restFrames = 0
        calmFrames = 0
        view?.preferredFramesPerSecond = Self.frameRate
        guard let view, scene != nil else { return }
        wasSeen = isSeen
        scene?.isDrawn = wasSeen
        if wasSeen {
            unseenTimer?.invalidate()
            unseenTimer = nil
            if view.isPaused {
                // As if the last frame had just been drawn, so nothing jumps.
                lastFrame = CACurrentMediaTime() - 1 / Double(Self.frameRate)
                view.isPaused = false
            }
        } else {
            view.isPaused = true
            guard unseenTimer == nil else { return }
            unseenTimer = Timer.scheduledTimer(withTimeInterval: Self.unseenStep, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.moveOnUnseen() }
            }
        }
    }

    private func moveOnUnseen() {
        guard let scene, let model else { return }
        if isSeen { return wake() }
        scene.update(deltaTime: Float(Self.unseenStep), model: model)
        if scene.isAtRest(for: model) { rest() }
    }

    /// Stops drawing until the turntable is asked to do something.
    private func rest() {
        view?.isPaused = true
        unseenTimer?.invalidate()
        unseenTimer = nil
        // A place that moves by itself gets one wake-up, when it next does. A covered window gets none; uncovering
        // it wakes the view.
        placeTimer?.invalidate()
        placeTimer = nil
        if isSeen, let wait = scene?.untilPlaceMoves {
            placeTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.wake() }
            }
        }
        guard let model else { return }
        withObservationTracking {
            _ = model.targetSwing
            _ = model.isNeedleDown
            _ = model.isCueing
            _ = model.isMotorOn
            _ = model.isDragging
            _ = model.pressedControl
            _ = model.change
            _ = model.record
            _ = model.currentTrack
        } onChange: { [weak self] in
            Task { @MainActor in self?.wake() }
        }
    }

    // MARK: Drawing

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        wake()
    }

    func draw(in view: MTKView) {
        guard let scene, let model, let renderer, let queue, let pictureDrawn else { return }
        guard isSeen else { return wake() }
        let now = CACurrentMediaTime()
        let elapsed = min(now - lastFrame, 0.1)
        lastFrame = now
        scene.update(deltaTime: Float(elapsed), model: model)
        // The first whole picture: the camera glides in as the deck fades up, or with reduced motion it only fades.
        // Read after an update, which is what starts the label's load.
        let showsFirst = onShown != nil && (scene.isDressed || now - (builtAt ?? now) >= Self.dressingWait)
        if showsFirst, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { scene.settleIn() }

        guard let drawable = view.currentDrawable, let commands = queue.makeCommandBuffer() else { return }
        /// Draws the scene as it stands into `texture`; what `commands` does next waits for it.
        func draw(into texture: any MTLTexture, after dt: TimeInterval) -> Bool {
            frame += 1
            guard let output = try? RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture)),
                  (try? renderer.updateAndRender(
                      deltaTime: dt, cameraOutput: output, actionsAfterRender: [.signal(pictureDrawn, value: frame)]
                  )) != nil else { return false }
            commands.encodeWaitForEvent(pictureDrawn, value: frame)
            return true
        }
        if let amount = scene.placeFade, let placeFade, let (from, to) = pictures(sizedLike: drawable.texture) {
            scene.setScene(for: .leaving)
            guard draw(into: from, after: elapsed) else { return }
            scene.setScene(for: .arriving)
            guard draw(into: to, after: 0) else { return }
            placeFade.encode(into: commands, from: from, to: to, amount: amount, target: drawable.texture)
        } else {
            pictures = []
            if scene.placeFade != nil { scene.setScene(for: .arriving) }
            guard draw(into: drawable.texture, after: elapsed) else { return }
        }
        commands.present(drawable)
        commands.commit()
        if showsFirst, let onShown {
            self.onShown = nil
            onShown()
        }

        calmFrames = scene.isOnlySpinning(for: model) ? calmFrames + 1 : 0
        let deckRate = calmFrames >= Self.calmBeforeSlowing ? min(Self.spinningFrameRate, Self.frameRate) : Self.frameRate
        // A place that moves keeps a resting deck drawing, at the slower rate; anything faster on the deck wins.
        let placeMoves = scene.placeIsMoving
        let rate = placeMoves && scene.isAtRest(for: model) ? min(Self.spinningFrameRate, Self.frameRate) : deckRate
        if view.preferredFramesPerSecond != rate { view.preferredFramesPerSecond = rate }

        if scene.isAtRest(for: model) {
            restFrames += 1
            if restFrames >= Self.settleFrames, !placeMoves { rest() }
        } else {
            restFrames = 0
        }
    }

    private func pictures(sizedLike target: any MTLTexture) -> (any MTLTexture, any MTLTexture)? {
        if pictures.count != 2 || pictures[0].width != target.width || pictures[0].height != target.height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: Self.pixelFormat, width: target.width, height: target.height, mipmapped: false
            )
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            pictures = (0..<2).compactMap { _ in target.device.makeTexture(descriptor: descriptor) }
        }
        return pictures.count == 2 ? (pictures[0], pictures[1]) : nil
    }
}
