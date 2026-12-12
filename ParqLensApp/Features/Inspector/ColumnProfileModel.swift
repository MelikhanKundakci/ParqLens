import Combine
import Foundation
import ParqLensCore

@MainActor
final class ColumnProfileModel: ObservableObject, Identifiable {
    let id = UUID()
    let column: ColumnSchema

    @Published var profile: ColumnProfile?
    @Published var isLoading = true
    @Published var error: EngineError?

    init(column: ColumnSchema) {
        self.column = column
    }
}
