import Foundation
import ParqLensCore
import QuickLookUI
import UniformTypeIdentifiers

final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let accessed = request.fileURL.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                request.fileURL.stopAccessingSecurityScopedResource()
            }
        }

        let preview = await QuickLookPreviewBuilder.buildPreview(for: request.fileURL)

        let reply = QLPreviewReply(
            dataOfContentType: .html,
            contentSize: CGSize(width: 920, height: 720)
        ) { _ in
            Data(preview.html.utf8)
        }
        reply.title = request.fileURL.lastPathComponent
        return reply
    }
}
