import SwiftUI
import TurntableCore

/// The turntable seen from above. Drag the tonearm or press the buttons on the plinth.
struct TurntableView: View {
    let model: TurntableModel
    var place: DeckPlace = .initial
    var skin: TurntableSkin = .studio
    var cameraView: TurntableCameraView = .top
    /// Camera poses the user has adjusted, by view.
    var adjustedPoses: [TurntableCameraView: CameraPose] = [:]
    /// Called once, when the first whole picture of the deck is on screen.
    var onShown: @MainActor () -> Void = {}
    /// How far the deck is from its first picture, 0...1.
    var onProgress: @MainActor (Double) -> Void = { _ in }

    @State private var scene: TurntableScene?
    @State private var dragStarted: Bool?

    var body: some View {
        GeometryReader { proxy in
            DeckRenderView(
                model: model, place: place, skin: skin, lighting: .studio, cameraView: cameraView, adjustedPoses: adjustedPoses,
                size: proxy.size,
                onReady: { scene = $0 }, onShown: onShown, onProgress: onProgress
            )
                // The presses are read here, above the Metal view.
                .overlay { Color.clear.contentShape(Rectangle()).gesture(press(in: proxy.size)) }
        }
        .background(.black)
        .ignoresSafeArea()
    }

    /// One gesture for the tonearm and the buttons, read through the camera as it is placed right now, so it
    /// works from every view.
    private func press(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard let scene else { return }
                let spec = model.spec
                let onArmPlane = scene.sceneCamera.tablePoint(
                    for: value.location, in: size, planeHeight: spec.armGrabHeight
                )
                if dragStarted == nil {
                    let onArm = onArmPlane.map { model.beginDrag(at: $0, currentSwing: scene.currentSwing) } ?? false
                    dragStarted = onArm
                    if !onArm, let point = scene.sceneCamera.tablePoint(
                        for: value.location, in: size, planeHeight: spec.buttonHeight
                    ) {
                        model.press(at: point)
                    }
                }
                if dragStarted == true, let onArmPlane {
                    model.drag(to: onArmPlane)
                }
            }
            .onEnded { value in
                if dragStarted == true {
                    model.endDrag()
                } else if let scene, let point = scene.sceneCamera.tablePoint(
                    for: value.location, in: size, planeHeight: model.spec.buttonHeight
                ) {
                    model.release(at: point)
                } else {
                    model.cancelPress()
                }
                dragStarted = nil
            }
    }
}
