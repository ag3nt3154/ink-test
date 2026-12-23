import PencilKit
import SwiftUI

/// What the Pencil does now: it writes in one of three colors, erases, or selects PDF text.
struct Pencil: Equatable {
    enum Color: String, CaseIterable {
        case black, blue, red

        var value: UIColor {
            switch self {
            case .black: .black
            case .blue: UIColor(red: 0.03, green: 0.18, blue: 0.62, alpha: 1)
            case .red: UIColor(red: 0.70, green: 0.04, blue: 0.07, alpha: 1)
            }
        }
    }

    static let ink = PKInkingTool.InkType.pencil

    /// The normal width of Apple was too thin and light for the user. A wider pencil also puts
    /// more grains on the paper, so it looks darker.
    static let width: CGFloat = {
        let range = ink.validWidthRange
        return min(max(ink.defaultWidth * 1.5, range.lowerBound), range.upperBound)
    }()

    enum Mode { case write, erase, selectText }

    var color = Color.black
    var mode = Mode.write

    var tool: PKTool {
        // The eraser removes full strokes.
        mode == .erase ? PKEraserTool(.vector) : PKInkingTool(Self.ink, color: color.value, width: Self.width)
    }
}

/// A thin bar with the pencil, the eraser, undo and redo. The user can move it to each side of
/// the screen and close it, so that only the present tool shows.
struct PencilBar: View {
    @ObservedObject var notebook: Notebook
    @AppStorage("pencil-bar-side") private var side = Side.bottom
    @AppStorage("pencil-bar-closed") private var closed = false
    @State private var drag = CGSize.zero

    enum Side: String {
        case top, bottom, leading, trailing

        var alignment: Alignment {
            switch self {
            case .top: .top
            case .bottom: .bottom
            case .leading: .leading
            case .trailing: .trailing
            }
        }

        static func nearest(to point: CGPoint, in size: CGSize) -> Side {
            let distances: [(Side, CGFloat)] = [
                (.top, point.y), (.bottom, size.height - point.y),
                (.leading, point.x), (.trailing, size.width - point.x)
            ]
            return distances.min { $0.1 < $1.1 }?.0 ?? .bottom
        }
    }

    private var upright: Bool { side == .leading || side == .trailing }

    var body: some View {
        GeometryReader { area in
            bar(area.size)
                .offset(drag)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side.alignment)
        }
        .coordinateSpace(name: "pages")
    }

    private func bar(_ size: CGSize) -> some View {
        let layout = upright ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        return layout {
            if closed {
                Button { closed = false } label: { toolIcon }
                    .accessibilityLabel("Open the pencil bar")
            } else {
                grip(size)
                ForEach(Pencil.Color.allCases, id: \.self) { color in
                    Button { notebook.pencil = Pencil(color: color) } label: { dot(color) }
                        .accessibilityLabel("Pencil, \(color.rawValue)")
                }
                Button { notebook.pencil.mode = .erase } label: {
                    icon("eraser", selected: notebook.pencil.mode == .erase)
                }
                .accessibilityLabel("Eraser")
                if notebook.library.document.isPDF {
                    Button { notebook.pencil.mode = .selectText } label: {
                        icon("text.cursor", selected: notebook.pencil.mode == .selectText)
                    }
                    .accessibilityLabel("Select text")
                }
                Button { notebook.undo() } label: { icon("arrow.uturn.backward") }
                    .disabled(!notebook.canUndo)
                    .accessibilityLabel("Undo")
                Button { notebook.redo() } label: { icon("arrow.uturn.forward") }
                    .disabled(!notebook.canRedo)
                    .accessibilityLabel("Redo")
                Button { closed = true } label: { icon("xmark", color: .secondary) }
                    .accessibilityLabel("Close the pencil bar")
            }
        }
        .buttonStyle(.plain)
        .padding(2)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(.black.opacity(0.08)))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }

    /// The user pulls this to move the bar.
    private func grip(_ size: CGSize) -> some View {
        Capsule()
            .fill(.secondary.opacity(0.5))
            .frame(width: upright ? 20 : 4, height: upright ? 4 : 20)
            .frame(width: upright ? 40 : 24, height: upright ? 24 : 40)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(coordinateSpace: .named("pages"))
                    .onChanged { drag = $0.translation }
                    .onEnded {
                        side = .nearest(to: $0.location, in: size)
                        drag = .zero
                    }
            )
            .accessibilityLabel("Move the pencil bar")
    }

    private func dot(_ color: Pencil.Color) -> some View {
        let selected = notebook.pencil == Pencil(color: color)
        return Circle()
            .fill(Color(uiColor: color.value))
            .frame(width: 20, height: 20)
            .padding(4)
            .overlay(Circle().stroke(Color(uiColor: color.value), lineWidth: selected ? 2.5 : 0))
            .frame(width: 40, height: 40)
            .contentShape(Rectangle())
    }

    @ViewBuilder private var toolIcon: some View {
        switch notebook.pencil.mode {
        case .write: dot(notebook.pencil.color)
        case .erase: icon("eraser", selected: true)
        case .selectText: icon("text.cursor", selected: true)
        }
    }

    private func icon(_ name: String, selected: Bool = false, color: Color = .primary) -> some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(selected ? Color.accentColor : color)
            .frame(width: 40, height: 40)
            .background(Circle().fill(selected ? Color.accentColor.opacity(0.15) : .clear))
            .contentShape(Rectangle())
    }
}
