import AppKit
import SwiftUI

struct CellDetailView: View {
    let detail: CellDetail

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail.columnName)
                        .font(.headline)
                    HStack(spacing: 6) {
                        Text(detail.typeName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if detail.isJSON {
                            Text("JSON")
                                .font(.system(size: 9, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule().fill(Color.accentColor.opacity(0.14))
                                )
                                .foregroundStyle(Color.accentColor)
                        }
                        if detail.isNull {
                            Text("NULL")
                                .font(.system(size: 9, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule().fill(Color.secondary.opacity(0.14))
                                )
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer()

                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(detail.content, forType: .string)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("Copy value")
            }
            .padding(12)

            Divider()

            ScrollView([.vertical, .horizontal]) {
                Text(detail.content)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(width: 580, height: 340)
            .background(Color(nsColor: .textBackgroundColor))
        }
        .frame(width: 600)
    }
}
