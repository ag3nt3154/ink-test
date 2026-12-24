import PencilKit

/// Copies the documents to the PC, and gets them back after a new install.
extension Notebook {
    func backupSoon(after seconds: Double = 10) {
        backupTimer?.cancel()
        backupTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            // A new task, because the next edit cancels the timer but must not stop an upload.
            Task { await self?.backupNow() }
        }
    }

    func backupNow() async {
        guard connection.isComplete, !backingUp else { return }
        backingUp = true
        defer { backingUp = false }
        let client = connection.client
        var problem: Error?
        do {
            let known = try await client.backupList()
            // First the documents, so that the PC knows the place of each page.
            let documents = documentQueue.uploads(
                local: library.documents.map(\.id), known: known.documents ?? library.documents.map(\.id)
            )
            let revisions = documentQueue.changed
            if known.documents != nil {
                for id in documents {
                    guard let document = library.documents.first(where: { $0.id == id }) else { continue }
                    try await client.backUp(document)
                }
            }
            let local = library.documents.flatMap(pagesWithContent).map(\.id)
            for id in backupQueue.uploads(local: local, known: known.pages) {
                // The user can delete or change pages during the upload.
                guard let page = library[page: id], let content = self.content(ofPage: id) else { continue }
                let revision = backupQueue.changed[id]
                let pdf = PageRenderer.pdf(content)
                do {
                    let pictures = (page.pictures ?? []).compactMap { picture in
                        (try? Data(contentsOf: pictureURL(picture.id))).map { (picture.id.uuidString, $0) }
                    }
                    try await client.backUp(
                        page, ink: content.ink.dataRepresentation(), pdf: pdf, pictures: Dictionary(uniqueKeysWithValues: pictures)
                    )
                    backupQueue.uploaded(id, revision: revision)
                } catch PCClient.Failure.refused(let message) {
                    // One bad page must not stop the backup of the other pages.
                    problem = PCClient.Failure.refused(message)
                }
            }
            let deleted = backupQueue.deleted
            let deletedDocuments = documentQueue.deleted
            try await client.setBackupOrder(
                library.documents.flatMap(pagesWithContent).map(\.id), deleted: deleted,
                documents: library.documents.map(\.id), deletedDocuments: deletedDocuments
            )
            backupQueue.sentDeleted(deleted)
            if let pdfs = known.pdfs {
                documentQueue.sentDeleted(deletedDocuments)
                // The PDF files are large, so they are the last.
                for document in library.documents where document.isPDF && !pdfs.contains(document.id) {
                    try await client.backUpPDF(document.id, file: pdfURL(document.id))
                }
                for id in documents { documentQueue.uploaded(id, revision: revisions[id]) }
            } else {
                problem = PCClient.Failure.refused("The ink server on the PC is old. Start it again.")
            }
        } catch {
            problem = error
        }
        switch problem {
        case nil:
            backupStatus = "Backup: \(Date().formatted(date: .omitted, time: .shortened))"
        case PCClient.Failure.notReached?:
            backupStatus = "Backup waits for the PC"
        case let error?:
            backupStatus = "Backup failed: \(error.localizedDescription)"
        }
        if !backupQueue.isEmpty || !documentQueue.isEmpty { backupSoon(after: problem == nil ? 10 : 120) }
    }

    /// iPadOS gives a short time to finish work after the app leaves the screen.
    func backupInBackground() {
        guard !backupQueue.isEmpty || !documentQueue.isEmpty, connection.isComplete, backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            self?.endBackgroundTask()
        }
        Task {
            await backupNow()
            endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// Adds the documents and pages that are not on this iPad. It never changes a page that is here.
    func restore() async {
        guard connection.isComplete else {
            needsConnection = true
            return
        }
        guard !restoring else { return }
        restoring = true
        defer { restoring = false }
        let client = connection.client
        var restored: [Document] = []
        var count = 0
        var failed = 0
        do {
            let list = try await client.backupList()
            let here = Set(library.documents.map(\.id))
            var missing = Set(list.pages).subtracting(library.documents.flatMap(\.pages).map(\.id))

            func load(_ id: UUID) async throws -> Page? {
                let copy = try await client.backupPage(id)
                missing.remove(id)
                guard (try? PKDrawing(data: copy.ink)) != nil, write(copy.ink, to: inkURL(id)) else {
                    failed += 1
                    return nil
                }
                for (name, data) in copy.pictures ?? [:] {
                    if let id = UUID(uuidString: name) { write(data, to: pictureURL(id)) }
                }
                count += 1
                return copy.page
            }

            for id in list.documents ?? [] where !here.contains(id) {
                var document = try await client.backupDocument(id)
                // A window needs its PDF page. Without it, its pages come back below.
                if let page = document.window?.page, library[page: page] == nil,
                   !restored.contains(where: { $0.pages.contains { $0.id == page } }) { continue }
                if document.isPDF {
                    // The PDF is possibly not on the PC yet. Its pages then come back below.
                    guard list.pdfs?.contains(id) == true else { continue }
                    try await client.backupPDF(id, to: pdfURL(id))
                }
                for i in document.pages.indices where missing.contains(document.pages[i].id) {
                    if let page = try await load(document.pages[i].id) { document.pages[i] = page }
                }
                restored.append(document)
            }
            // Pages that are in no document, for example from an old version of this app.
            var others: [Page] = []
            for id in list.pages where missing.contains(id) {
                if var page = try await load(id) {
                    page.pdfPage = nil
                    page.small = nil
                    others.append(page)
                }
            }
            if !others.isEmpty { restored.append(Document(name: "Restored pages", pages: others)) }
        } catch {
            message = error.localizedDescription
        }
        if restored.isEmpty {
            if message == nil {
                message = failed == 0 ? "All documents in the backup are already on this iPad."
                    : "The app could not read \(failed) pages from the backup."
            }
            return
        }
        addRestored(restored)
        if message == nil {
            message = "Restored documents: \(restored.count), pages: \(count)." + (failed == 0 ? "" : " Not readable: \(failed).")
        }
    }
}
