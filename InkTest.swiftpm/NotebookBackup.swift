import PencilKit

/// Copies the pages to the PC, and gets them back after a new install.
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
            let known = try await client.backupPages()
            for id in backupQueue.uploads(local: pages.map(\.id), known: known) {
                // The user can delete or change pages during the upload.
                guard let page = pages.first(where: { $0.id == id }) else { continue }
                let revision = backupQueue.changed[id]
                let ink = id == pages[index].id ? canvas.drawing : loadInk(id)
                let pdf = PageRenderer.pdf(drawing: ink, notes: page.notes)
                do {
                    try await client.backUp(page, ink: ink.dataRepresentation(), pdf: pdf)
                    backupQueue.uploaded(id, revision: revision)
                } catch PCClient.Failure.refused(let message) {
                    // One bad page must not stop the backup of the other pages.
                    problem = PCClient.Failure.refused(message)
                }
            }
            let deleted = backupQueue.deleted
            try await client.setBackupOrder(pages.map(\.id), deleted: Array(deleted))
            backupQueue.sentDeleted(deleted)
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
        if !backupQueue.isEmpty { backupSoon(after: problem == nil ? 10 : 120) }
    }

    /// iPadOS gives a short time to finish work after the app leaves the screen.
    func backupInBackground() {
        guard !backupQueue.isEmpty, connection.isComplete, backgroundTask == .invalid else { return }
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

    /// Adds the pages that are not on this iPad. It never changes a page that is here.
    func restore() async {
        guard connection.isComplete else {
            needsConnection = true
            return
        }
        guard !restoring else { return }
        restoring = true
        defer { restoring = false }
        let client = connection.client
        var restored: [Page] = []
        var failed = 0
        do {
            let here = Set(pages.map(\.id))
            for id in try await client.backupPages() where !here.contains(id) {
                let copy = try await client.backupPage(id)
                if (try? PKDrawing(data: copy.ink)) != nil, write(copy.ink, to: inkURL(id)) {
                    restored.append(copy.page)
                } else {
                    failed += 1
                }
            }
        } catch {
            message = error.localizedDescription
        }
        if restored.isEmpty {
            if message == nil {
                message = failed == 0 ? "All pages in the backup are already on this iPad."
                    : "The app could not read \(failed) pages from the backup."
            }
            return
        }
        addRestored(restored)
        if message == nil {
            message = "Restored pages: \(restored.count)." + (failed == 0 ? "" : " Not readable: \(failed).")
        }
    }
}
