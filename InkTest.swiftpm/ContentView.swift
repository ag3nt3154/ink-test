import SwiftUI

struct ContentView: View {
    @StateObject private var store = InkStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var fingerDraws = false
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            CanvasView(canvas: store.canvas, fingerDraws: fingerDraws)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Ink Test")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Text(store.status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Toggle("Finger draws", isOn: $fingerDraws)
                        Button("Clear", role: .destructive) {
                            confirmClear = true
                        }
                    }
                }
                .alert("Clear all ink?", isPresented: $confirmClear) {
                    Button("Clear", role: .destructive) { store.clear() }
                    Button("Cancel", role: .cancel) {}
                }
        }
        .onChange(of: scenePhase) { _, phase in
            // The system can stop the app at any time after it leaves the screen.
            if phase != .active { store.saveNow() }
        }
    }
}
