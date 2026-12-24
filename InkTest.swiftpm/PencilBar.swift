import PencilKit
import SwiftUI

/// A thin bar with the writing tools, undo and redo. The user can move it to each side of the
/// screen and close it, so that only the present tool shows.
struct PencilBar: View {
    @ObservedObject var notebook: Notebook
    @AppStorage("pencil-bar-side") private var side = Side.bottom
    @AppStorage("pencil-bar-closed") private var closed = false
    @State private var drag = CGSize.zero
    @State private var choosing: Pencil.Kind?
    private static let icons: [Pencil.Kind: String] = [.pen: "pencil.tip", .pencil: "pencil", .highlighter: "highlighter"]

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
                ForEach(Pencil.Kind.allCases, id: \.self) { kind in tool(kind) }
                ForEach(Pencil.Color.allCases, id: \.self) { color in
                    Button { notebook.pencil.select(color) } label: { dot(color) }
                        .accessibilityLabel("Color \(color.rawValue)")
                }
                eraser
                Button { notebook.pencil.mode = .move } label: { icon("lasso", selected: notebook.pencil.mode == .move) }
                    .accessibilityLabel("Move ink")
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

    /// A tap selects the tool. A second tap shows its widths.
    private func tool(_ kind: Pencil.Kind) -> some View {
        let selected = notebook.pencil.mode == .write && notebook.pencil.kind == kind
        return Button {
            if selected { choosing = kind } else { notebook.pencil.select(kind) }
        } label: {
            icon(Self.icons[kind] ?? "pencil", selected: selected)
        }
        .accessibilityLabel(kind.rawValue.capitalized)
        .popover(isPresented: Binding { choosing == kind } set: { if !$0 { choosing = nil } }) {
            HStack(spacing: 6) {
                ForEach(Pencil.Width.allCases, id: \.self) { width in
                    Button {
                        notebook.pencil.widths[kind] = width
                        choosing = nil
                    } label: {
                        Capsule()
                            .fill(Color(uiColor: notebook.pencil.value(notebook.pencil.shownColor)))
                            .frame(width: 34, height: min(16, max(1.5, Pencil.points(of: kind, width) * 0.6)))
                            .frame(width: 58, height: 44)
                            .background(RoundedRectangle(cornerRadius: 9).fill(notebook.pencil.width == width ? Look.ink.opacity(0.12) : .clear))
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(width.rawValue.capitalized)
                }
            }
            .buttonStyle(.plain)
            .padding(10)
            .presentationCompactAdaptation(.popover)
        }
    }

    private var eraser: some View {
        Menu {
            Picker("Eraser", selection: $notebook.pencil.erasesPixels) {
                Text("Erase full strokes").tag(false)
                Text("Erase only what it touches").tag(true)
            }
        } label: {
            icon("eraser", selected: notebook.pencil.mode == .erase)
        } primaryAction: {
            notebook.pencil.mode = .erase
        }
        .accessibilityLabel("Eraser")
    }

    private func dot(_ color: Pencil.Color) -> some View {
        let selected = notebook.pencil.mode == .write && notebook.pencil.shownColor == color
        let value = Color(uiColor: notebook.pencil.value(color))
        return Circle()
            .fill(value)
            .frame(width: 19, height: 19)
            .padding(3.5)
            .overlay(Circle().stroke(value, lineWidth: selected ? 2.5 : 0))
            .frame(width: 34, height: 40)
            .contentShape(Rectangle())
    }

    @ViewBuilder private var toolIcon: some View {
        switch notebook.pencil.mode {
        case .write:
            icon(Self.icons[notebook.pencil.kind] ?? "pencil", color: Color(uiColor: notebook.pencil.value(notebook.pencil.shownColor)))
        case .erase: icon("eraser", selected: true)
        case .selectText: icon("text.cursor", selected: true)
        case .move: icon("lasso", selected: true)
        }
    }

    private func icon(_ name: String, selected: Bool = false, color: Color = Look.ink.opacity(0.85)) -> some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(selected ? Look.ink : color)
            .frame(width: 40, height: 40)
            .background(Circle().fill(selected ? Look.ink.opacity(0.15) : .clear))
            .contentShape(Rectangle())
    }
}
