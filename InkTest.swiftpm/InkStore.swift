import PencilKit

/// Owns the canvas and keeps its ink in one file.
@MainActor
final class InkStore: NSObject, ObservableObject, PKCanvasViewDelegate {
    let canvas = InkCanvasView()
    @Published private(set) var status = "New page"

    private let fileURL = URL.documentsDirectory.appending(path: "page.pkdrawing")
    private var pendingSave: Task<Void, Never>?

    override init() {
        super.init()
        load()
        canvas.delegate = self
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--sample-ink") {
            canvas.drawing = Self.sampleDrawing()
            scheduleSave()
        }
        #endif
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        scheduleSave()
    }

    func clear() {
        canvas.drawing = PKDrawing()
        write()
    }

    func saveNow() {
        // No pending save means that the file already matches the canvas.
        guard pendingSave != nil else { return }
        write()
    }

    private func write() {
        pendingSave?.cancel()
        pendingSave = nil
        do {
            try canvas.drawing.dataRepresentation().write(to: fileURL, options: .atomic)
            status = "Saved, \(canvas.drawing.strokes.count) strokes"
        } catch {
            status = "Save failed: \(error.localizedDescription)"
        }
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        status = "Not saved"
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            canvas.drawing = try PKDrawing(data: Data(contentsOf: fileURL))
            status = "Loaded, \(canvas.drawing.strokes.count) strokes"
        } catch {
            // Keep the unreadable file, so that the next save does not destroy it.
            let backup = fileURL.appendingPathExtension("bad-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
            status = "Load failed, old file kept"
        }
    }

    #if targetEnvironment(simulator)
    /// Three waves whose width changes along the stroke, for the automatic test.
    private static func sampleDrawing() -> PKDrawing {
        let colors: [UIColor] = [.black, .systemBlue, .systemRed]
        let strokes = colors.enumerated().map { row, color in
            let points = (0..<120).map { i in
                let x = CGFloat(i)
                let width = 3 + 5 * abs(sin(x / 20))
                return PKStrokePoint(
                    location: CGPoint(x: 100 + x * 5, y: 200 + CGFloat(row) * 150 + 40 * sin(x / 8)),
                    timeOffset: Double(i) / 120,
                    size: CGSize(width: width, height: width),
                    opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2
                )
            }
            return PKStroke(
                ink: PKInk(.pen, color: color),
                path: PKStrokePath(controlPoints: points, creationDate: Date())
            )
        }
        return PKDrawing(strokes: strokes)
    }
    #endif
}
