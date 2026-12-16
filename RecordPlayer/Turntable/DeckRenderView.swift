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
    let theme: TurntableTheme
    let lighting: TurntableLighting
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

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        context.coordinator.attach(to: view)
        context.coordinator.show(cameraView, adjustedPoses: adjustedPoses, in: size)
        context.coordinator.show(theme, lighting: lighting)
        context.coordinator.start(model: model, theme: theme, lighting: lighting, onReady: onReady, onShown: onShown, onProgress: onProgress)
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {
        context.coordinator.show(cameraView, adjustedPoses: adjustedPoses, in: size)
        context.coordinator.show(theme, lighting: lighting)
    }

    static func dismantleNSView(_ view: MTKView, coordinator: DeckRenderer) {
        coordinator.stop()
    }
}

/// Draws the scene: RealityKit renders the picture, the depth of field goes on top, and the result is shown.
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
    private var blur: DepthOfFieldPass?
    private var queue: (any MTLCommandQueue)?
    /// RealityKit signals this when a frame's picture is drawn; the blur waits for it.
    private var pictureDrawn: (any MTLSharedEvent)?
    private var frame: UInt64 = 0
    /// The picture as RealityKit draws it, before the blur.
    private var picture: (any MTLTexture)?
    private var lastFrame = CACurrentMediaTime()
    private var restFrames = 0
    private var calmFrames = 0
    private var unseenTimer: Timer?
    /// Wakes the resting view when the place the deck stands in next moves by itself.
    private var placeTimer: Timer?
    private var motion: (any NSObjectProtocol)?
    /// The view, poses and size asked for last. They can arrive while the scene is still being built.
    private var wanted: (view: TurntableCameraView, poses: [TurntableCameraView: CameraPose], size: CGSize)?
    /// The theme asked for last. It can arrive while the scene is still being built.
    private var wantedTheme: TurntableTheme?
    private var wantedLighting: TurntableLighting?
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
            blur = DepthOfFieldPass(device: device, target: Self.pixelFormat)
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
        model: TurntableModel, theme: TurntableTheme, lighting: TurntableLighting, onReady: @escaping @MainActor (TurntableScene) -> Void,
        onShown: @escaping @MainActor () -> Void, onProgress: @escaping @MainActor (Double) -> Void
    ) {
        self.model = model
        self.onShown = onShown
        Task {
            guard let scene = try? await TurntableScene(
                spec: model.spec, theme: wantedTheme ?? theme, lighting: wantedLighting ?? lighting, trackStarts: model.trackStarts, progress: onProgress
            ), let renderer = try? RealityRenderer() else { return }
            renderer.entities.append(scene.root)
            renderer.activeCamera = scene.camera
            renderer.cameraSettings.antialiasing = .multisample4X
            if let wanted {
                scene.adjustedPoses = wanted.poses
                scene.show(wanted.view, in: wanted.size, animated: false)
            }
            if let wantedTheme { scene.show(wantedTheme, lighting: wantedLighting ?? lighting, animated: false) }
            blur?.collect(from: scene.root)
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

    /// Fades the deck to `theme` and `lighting`.
    func show(_ theme: TurntableTheme, lighting: TurntableLighting) {
        guard wantedTheme != theme || wantedLighting != lighting else { return }
        wantedTheme = theme
        wantedLighting = lighting
        guard let scene else { return }
        scene.show(theme, lighting: lighting)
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

        // Without the blur pass, RealityKit draws straight into the window.
        guard let drawable = view.currentDrawable,
              let picture = blur == nil ? drawable.texture : picture(sizedLike: drawable.texture),
              let output = try? RealityRenderer.CameraOutput(.singleProjection(colorTexture: picture)) else { return }
        frame += 1
        do {
            try renderer.updateAndRender(
                deltaTime: elapsed, cameraOutput: output, actionsAfterRender: [.signal(pictureDrawn, value: frame)]
            )
        } catch {
            return
        }
        guard let commands = queue.makeCommandBuffer() else { return }
        commands.encodeWaitForEvent(pictureDrawn, value: frame)
        if let blur {
            blur.encode(
                into: commands, colour: picture, target: drawable.texture, camera: scene.camera,
                lens: .init(
                    verticalFOV: TurntableScene.verticalFOV, near: scene.camera.camera.near, far: scene.camera.camera.far
                ),
                focusDistance: scene.focusDistance, blur: scene.blur
            )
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

    private func picture(sizedLike target: any MTLTexture) -> (any MTLTexture)? {
        if let picture, picture.width == target.width, picture.height == target.height { return picture }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat, width: target.width, height: target.height, mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        picture = target.device.makeTexture(descriptor: descriptor)
        return picture
    }
}
