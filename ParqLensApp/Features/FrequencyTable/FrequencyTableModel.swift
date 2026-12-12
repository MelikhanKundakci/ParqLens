import Combine
import Foundation
import ParqLensCore

@MainActor
final class FrequencyTableModel: ObservableObject, Identifiable {
    let id = UUID()
    let column: ColumnSchema

    @Published var entries: [FrequencyEntry] = []
    @Published var isLoading = true
    @Published var error: EngineError?
    @Published var selectedIndex = 0

    init(column: ColumnSchema) {
        self.column = column
    }

    var selectedEntry: FrequencyEntry? {
        guard selectedIndex >= 0, selectedIndex < entries.count else { return nil }
        return entries[selectedIndex]
    }

    func moveSelection(by delta: Int) {
        guard !entries.isEmpty else { return }
        selectedIndex = min(max(selectedIndex + delta, 0), entries.count - 1)
    }
}
