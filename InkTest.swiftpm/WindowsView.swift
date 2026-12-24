import SwiftUI

/// The small notebooks that float above a PDF.
struct WindowsView: View {
    @ObservedObject var notebook: Notebook
    let fingerDraws: Bool

    var body: some View {
        GeometryReader { area in
            // Only the windows take touches. The space between them belongs to the PDF.
            ForEach(notebook.openWindows) { document in
                if let view = notebook.windowViews[document.id] {
                    NotebookWindow(
                        notebook: notebook, document: document, view: view, area: area.size, fingerDraws: fingerDraws
                    )
                }
            }
        }
        .coordinateSpace(name: "windows")
        .clipped()
    }
}

private struct NotebookWindow: View {
    @ObservedObject var notebook: Notebook
    let document: Document
    let view: PagesView
    let area: CGSize
    let fingerDraws: Bool
    @State private var move = CGSize.zero
    @State private var grow = CGSize.zero
    @State private var confirmDelete = false

    private static let smallest = CGSize(width: 300, height: 220)

    /// The window always stays on the screen, also after a turn of the iPad.
    private var frame: CGRect {
        let saved = document.window?.frame ?? CGRect(x: 12, y: 60, width: 440, height: 520)
        let width = min(max(saved.width + grow.width, Self.smallest.width), max(Self.smallest.width, area.width - 16))
        let height = min(max(saved.height + grow.height, Self.smallest.height), max(Self.smallest.height, area.height - 16))
        return CGRect(
            x: min(max(0, saved.minX + move.width), max(0, area.width - width)),
            y: min(max(0, saved.minY + move.height), max(0, area.height - height)),
            width: width, height: height
        )
    }

    var body: some View {
        let frame = self.frame
        VStack(spacing: 0) {
            header
            CanvasView(view: view, fingerDraws: fingerDraws).id(ObjectIdentifier(view))
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.black.opacity(0.15)))
        .overlay(alignment: .bottomTrailing) { corner }
        .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
        .frame(width: frame.width, height: frame.height)
        .offset(x: frame.minX, y: frame.minY)
        .alert("Delete this window?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { notebook.deleteDocument(document.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All notes in it are deleted. You cannot undo this.")
        }
    }

    private var header: some View {
        HStack(spacing: 2) {
            button("Close to a dot", "minus") { notebook.toggleWindow(document.id) }
            Text(document.name)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity)
            if notebook.asking {
                button("Stop", "stop.circle", Look.advisor) { notebook.stopAsking() }
            } else {
                button("Help me continue", "sparkles", Look.advisor) { notebook.ask(.continue, on: document.pages[document.index].id) }
            }
            button("New page", "plus") { notebook.addPage(toWindow: document.id) }
            Menu {
                Button("Circle and ask", systemImage: "lasso.and.sparkles") { notebook.pickArea() }
                Button("Copy as text", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = document.pages.map(\.words).joined(separator: "\n\n")
                }
                Button("Delete window", systemImage: "trash", role: .destructive) { confirmDelete = true }
            } label: {
                Image(systemName: "ellipsis").frame(width: 38, height: 38).contentShape(Rectangle())
            }
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 4)
        .frame(height: 40)
        .background(Look.bar)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(coordinateSpace: .named("windows"))
                .onChanged { move = $0.translation }
                .onEnded { _ in save() }
        )
        .simultaneousGesture(TapGesture().onEnded { notebook.bringToFront(document.id) })
    }

    /// The user pulls this to change the size.
    private var corner: some View {
        Image(systemName: "arrow.down.right")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.secondary)
            .frame(width: 36, height: 36)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(coordinateSpace: .named("windows"))
                    .onChanged { grow = $0.translation }
                    .onEnded { _ in save() }
            )
            .accessibilityLabel("Change the size of the window")
    }

    private func save() {
        let new = frame
        (move, grow) = (.zero, .zero)
        notebook.moveWindow(document.id, to: new)
        notebook.bringToFront(document.id)
    }

    private func button(_ title: String, _ icon: String, _ color: Color = Look.ink, action: @escaping () -> Void) -> some View {
        IconButton(title: title, icon: icon, color: color, size: 38, action: action)
    }
}
