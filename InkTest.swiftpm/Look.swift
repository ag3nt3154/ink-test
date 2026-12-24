import SwiftUI

/// The colors of the app. Green is only for the advisor. All other controls are dark blue ink.
enum Look {
    static let ink = Color(red: 0.13, green: 0.23, blue: 0.43)
    static let advisor = Color(cgColor: Typeset.Ink.advisor)
    static let advisorPale = Color(red: 0.90, green: 0.955, blue: 0.94)
    /// The desk below the pages.
    static let desk = Color(red: 0.893, green: 0.905, blue: 0.925)
    static let bar = Color(red: 0.965, green: 0.97, blue: 0.98)
    static let line = Color.black.opacity(0.09)
}

/// Text of the advisor with formulas, code and sketches, in a SwiftUI view.
struct TypesetView: UIViewRepresentable {
    var title: String?
    let text: String
    var size: CGFloat = 16
    var live = false
    /// The words of the user have no Markdown.
    var plain = false

    private func typeset(_ width: CGFloat) -> Typeset {
        let look = Typeset.Look(size: size, width: width, row: (size * 1.5).rounded(), gap: size * 0.5, live: live)
        return plain ? Typeset(plain: text, look: look) : .note(title: title, text: text, look: look)
    }

    func makeUIView(context: Context) -> TypesetDrawing { TypesetDrawing() }

    func updateUIView(_ view: TypesetDrawing, context: Context) {
        view.make = typeset
        view.isAccessibilityElement = true
        view.accessibilityLabel = plain ? text : [title, Markdown.plain(text)].compactMap { $0 }.joined(separator: "\n")
        view.setNeedsDisplay()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TypesetDrawing, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 10 else { return CGSize(width: 280, height: 20) }
        let text = typeset(width)
        return CGSize(width: plain ? min(width, text.width.rounded(.up) + 1) : width, height: max(1, text.height.rounded(.up)))
    }
}

final class TypesetDrawing: UIView {
    var make: ((CGFloat) -> Typeset)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        contentMode = .redraw
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        make?(bounds.width).draw(in: context, at: .zero)
    }
}

/// A round button with only a picture.
struct IconButton: View {
    let title: String
    let icon: String
    var color = Look.ink
    var size: CGFloat = 36
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(color)
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// What the user can do with a mark at the side of the page.
struct MarkCard: View {
    enum Action { case discuss, put, dismiss }

    let mark: Mark
    let run: (Action) -> Void

    private var name: String {
        switch mark.kind {
        case .mistake: "Look here again"
        case .idea: "An idea"
        case .answer: "An answer"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(name, systemImage: MarkView.icons[mark.kind] ?? "circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Look.advisor)
            TypesetView(title: mark.title, text: mark.text)
            HStack(spacing: 18) {
                Button("Discuss", systemImage: "bubble.left.and.text.bubble.right") { run(.discuss) }
                Button("Put on page", systemImage: "text.append") { run(.put) }
                Spacer()
                Button("Dismiss") { run(.dismiss) }
            }
            .font(.subheadline)
            .tint(Look.advisor)
        }
        .padding(16)
        .frame(width: 350)
        .environment(\.colorScheme, .light)
        .background(Color.white)
    }
}

extension View {
    /// A sheet as large as a page. iPadOS 17 has only the small size.
    @ViewBuilder func largeSheet() -> some View {
        if #available(iOS 18, *) { presentationSizing(.page) } else { self }
    }
}
