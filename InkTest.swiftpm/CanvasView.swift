import PencilKit
import SwiftUI

/// A canvas that shows the system tool picker as soon as it is on screen.
final class InkCanvasView: PKCanvasView {
    private let toolPicker = PKToolPicker()

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        toolPicker.setVisible(true, forFirstResponder: self)
        toolPicker.addObserver(self)
        becomeFirstResponder()
    }
}

struct CanvasView: UIViewRepresentable {
    let canvas: InkCanvasView
    let fingerDraws: Bool

    func makeUIView(context: Context) -> InkCanvasView {
        canvas
    }

    func updateUIView(_ view: InkCanvasView, context: Context) {
        view.drawingPolicy = fingerDraws ? .anyInput : .pencilOnly
    }
}
