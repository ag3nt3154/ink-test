import SwiftUI

/// The open document, and a second one beside it or below it. The user moves the line between them.
struct Workspace: View {
    @ObservedObject var notebook: Notebook
    let fingerDraws: Bool
    @AppStorage("split-part") private var part = 0.5
    @State private var startPart: Double?

    var body: some View {
        GeometryReader { area in
            let size = area.size
            let wide = size.width > size.height * 0.9
            let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            let other = notebook.library.companion.flatMap { id in notebook.windowViews[id].map { (id, $0) } }
            let length = (wide ? size.width : size.height) - (other == nil ? 0 : 14)
            let first = other == nil ? length : length * part
            layout {
                CanvasView(view: notebook.view, fingerDraws: fingerDraws)
                    .frame(width: wide ? max(0, first) : nil, height: wide ? nil : max(0, first))
                if let (id, view) = other {
                    handle(wide, length)
                    VStack(spacing: 0) {
                        header(id)
                        CanvasView(view: view, fingerDraws: fingerDraws).id(ObjectIdentifier(view))
                    }
                }
            }
            .overlay { WindowsView(notebook: notebook, fingerDraws: fingerDraws) }
            .onAppear { notebook.workspace = area.frame(in: .global) }
            .onChange(of: area.frame(in: .global)) { _, frame in notebook.workspace = frame }
        }
        .coordinateSpace(name: "split")
    }

    private func handle(_ wide: Bool, _ length: CGFloat) -> some View {
        Look.bar
            .frame(width: wide ? 14 : nil, height: wide ? nil : 14)
            .overlay(Capsule().fill(.secondary.opacity(0.5)).frame(width: wide ? 4 : 40, height: wide ? 40 : 4))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("split"))
                    .onChanged { drag in
                        let start = startPart ?? part
                        startPart = start
                        let move = wide ? drag.translation.width : drag.translation.height
                        part = min(0.75, max(0.25, start + move / max(1, length)))
                    }
                    .onEnded { _ in startPart = nil }
            )
            .accessibilityLabel("Move the line between the documents")
    }

    private func header(_ id: UUID) -> some View {
        let document = notebook.library[document: id]
        return HStack(spacing: 4) {
            Label(document?.name ?? "", systemImage: document?.icon ?? "doc").lineLimit(1)
            Text("\((document?.index ?? 0) + 1) of \(document?.pages.count ?? 1)").monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            if document?.isPDF == false {
                IconButton(title: "New page", icon: "plus", size: 34) { notebook.addPage(toWindow: id) }
            }
            IconButton(title: "Change the places", icon: "arrow.left.arrow.right", size: 34) { notebook.swapCompanion() }
            IconButton(title: "Close the second document", icon: "xmark", size: 34) { notebook.setCompanion(nil) }
        }
        .font(.subheadline)
        .padding(.leading, 12)
        .frame(height: 36)
        .background(Look.bar)
    }
}
