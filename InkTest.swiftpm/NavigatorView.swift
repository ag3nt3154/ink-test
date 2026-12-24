import SwiftUI

/// The pages, the contents and the AI notes of the open document, at the left side.
struct NavigatorView: View {
    enum Part: String, CaseIterable { case pages = "Pages", contents = "Contents", notes = "AI notes" }

    @ObservedObject var notebook: Notebook
    @State private var part = Part.pages
    @State private var onlyBookmarks = false
    @State private var chapters: [BookText.Chapter] = []
    @State private var words = ""
    @State private var deleting: Page?

    private var document: Document { notebook.library.document }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $part) {
                ForEach(Part.allCases, id: \.self) { part in
                    if part != .contents || document.isPDF { Text(part.rawValue).tag(part) }
                }
            }
            .pickerStyle(.segmented)
            .padding(10)
            switch part {
            case .pages: pages
            case .contents: contents
            case .notes: notes
            }
        }
        .background(Look.bar)
        .task(id: document.id) {
            if !document.isPDF, part == .contents { part = .pages }
            chapters = []
            guard document.isPDF else { return }
            chapters = await BookText.shared.book(document.id, file: notebook.pdfURL(document.id))?.chapters ?? []
        }
        .alert("Delete this page?", isPresented: isSet($deleting), presenting: deleting) { page in
            Button("Delete", role: .destructive) { notebook.deletePage(page.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("You cannot undo this.")
        }
    }

    // MARK: Pages

    private var pages: some View {
        let all = Array(document.pages.enumerated())
        let shown = onlyBookmarks ? all.filter { $0.element.bookmarked == true } : all
        return ScrollViewReader { scroll in
            ScrollView {
                Toggle(isOn: $onlyBookmarks) { Label("Only bookmarks", systemImage: "bookmark").font(.footnote) }
                    .toggleStyle(.button)
                    .tint(Look.ink)
                    .padding(.bottom, 6)
                if shown.isEmpty { empty("There are no bookmarks. Touch and hold a page to add one.") }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 14) {
                    ForEach(shown, id: \.element.id) { number, page in
                        cell(page, number)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 20)
            }
            .onAppear { scroll.scrollTo(document.pages[document.index].id, anchor: .center) }
            .onChange(of: document.index) { _, index in withAnimation { scroll.scrollTo(document.pages[index].id) } }
        }
    }

    private func cell(_ page: Page, _ number: Int) -> some View {
        let open = number == document.index
        return Button { notebook.showPage(number) } label: {
            VStack(spacing: 4) {
                PagePicture(notebook: notebook, page: page, width: 110)
                    .overlay(alignment: .topTrailing) {
                        if page.bookmarked == true {
                            Image(systemName: "bookmark.fill").foregroundStyle(.red).font(.footnote).padding(.trailing, 6)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if let marks = page.marks, !marks.isEmpty {
                            Text("\(marks.count)")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                                .padding(5)
                                .background(Circle().fill(Look.advisor))
                                .padding(4)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(open ? Look.ink : Look.line, lineWidth: open ? 2.5 : 1))
                Text("\(number + 1)")
                    .font(.caption.monospacedDigit())
                    .fontWeight(open ? .bold : .regular)
                    .foregroundStyle(open ? Look.ink : .secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Page \(number + 1)")
        .contextMenu {
            Button(page.bookmarked == true ? "Remove bookmark" : "Bookmark", systemImage: "bookmark") { notebook.toggleBookmark(page.id) }
            if page.pdfPage == nil {
                Button("Duplicate", systemImage: "plus.square.on.square") { notebook.duplicatePage(page.id) }
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = page }
            }
        }
        .draggable(page.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard !document.isPDF, let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
            notebook.movePage(id, to: page.id)
            return true
        }
        .id(page.id)
    }

    // MARK: Contents

    @ViewBuilder private var contents: some View {
        if chapters.isEmpty {
            empty("This PDF has no contents list.")
            Spacer()
        } else {
            let present = chapters.last { $0.page <= document.index }?.id
            List(chapters) { chapter in
                Button { notebook.showPage(chapter.page) } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(chapter.title)
                            .fontWeight(chapter.id == present ? .semibold : .regular)
                            .foregroundStyle(chapter.id == present ? Look.ink : .primary)
                        Spacer()
                        Text("\(chapter.page + 1)").foregroundStyle(.secondary).monospacedDigit()
                    }
                    .font(chapter.level == 0 ? .subheadline : .footnote)
                    .padding(.leading, CGFloat(chapter.level) * 12)
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
        }
    }

    // MARK: AI notes

    private struct Entry: Identifiable {
        let id: UUID
        let title: String
        let text: String
        let number: Int
        let page: UUID
        var mark = false
    }

    private var entries: [Entry] {
        document.pages.enumerated().flatMap { number, page -> [Entry] in
            let sheets = [page] + notebook.library.windows(onPage: page.id).flatMap(\.pages)
            return sheets.flatMap { sheet -> [Entry] in
                let marks = (sheet.marks ?? []).map {
                    Entry(id: $0.id, title: $0.title ?? "Mark", text: $0.text, number: number, page: sheet.id, mark: true)
                }
                let notes = sheet.notes.filter { ($0.printed?.from ?? 0) == 0 }.map {
                    Entry(id: $0.id, title: $0.title ?? "Note", text: $0.text, number: number, page: sheet.id)
                }
                return marks + notes
            }
        }.filter { words.isEmpty || $0.title.localizedCaseInsensitiveContains(words) || $0.text.localizedCaseInsensitiveContains(words) }
    }

    private var notes: some View {
        VStack(spacing: 0) {
            TextField("Search the AI notes", text: $words)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 10)
            let entries = self.entries
            if entries.isEmpty {
                empty(words.isEmpty ? "There are no AI notes here." : "Nothing found.")
                Spacer()
            } else {
                List(entries) { entry in
                    Button { notebook.showPage(entry.page) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline) {
                                if entry.mark { Image(systemName: "exclamationmark.circle.fill").font(.caption) }
                                Text(Markdown.plain(entry.title)).fontWeight(.semibold).lineLimit(1)
                                Spacer()
                                Text("\(entry.number + 1)").foregroundStyle(.secondary).monospacedDigit()
                            }
                            .foregroundStyle(Look.advisor)
                            Text(Markdown.plain(entry.text)).lineLimit(3).foregroundStyle(.secondary)
                        }
                        .font(.footnote)
                    }
                    .listRowBackground(Color.clear)
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            if entry.mark { notebook.removeMark(entry.id, on: entry.page) } else { notebook.deleteNote(entry.id) }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(20)
    }
}

/// A small picture of a page. It is drawn only when it is on the screen.
struct PagePicture: View {
    let notebook: Notebook
    let page: Page
    let width: CGFloat
    @State private var picture: UIImage?

    var body: some View {
        Color.white
            .aspectRatio(page.size.width / page.size.height, contentMode: .fit)
            .overlay {
                if let picture { Image(uiImage: picture).resizable() }
            }
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .task(id: page) { if let new = await notebook.thumbnail(page, width: width) { picture = new } }
    }
}
