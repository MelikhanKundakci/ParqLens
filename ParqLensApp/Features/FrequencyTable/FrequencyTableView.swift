import ParqLensCore
import SwiftUI

struct FrequencyTableView: View {
    @ObservedObject var model: FrequencyTableModel
    let onApply: (FrequencyEntry) -> Void
    let onDismiss: () -> Void
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: 620, height: 520)
        .background(
            KeyCaptureView(
                onUp: { model.moveSelection(by: -1) },
                onDown: { model.moveSelection(by: 1) },
                onConfirm: applySelection,
                onCancel: onDismiss
            )
            .frame(width: 0, height: 0)
        )
        .onExitCommand(perform: onDismiss)
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Frequency: \(model.column.name)")
                    .font(.headline)
                Text(model.column.typeName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.isLoading {
                ProgressView().controlSize(.small)
            }
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.borderless)
            .help("Close (Esc)")
        }
        .padding(12)
        .background(.bar)
    }

    @ViewBuilder
    private var content: some View {
        if let error = model.error {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.orange)
                Text(error.message)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Button("Retry", action: onRetry)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(20)
        } else if model.isLoading {
            ProgressView("Counting distinct values…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.entries.isEmpty {
            ContentUnavailableView("No values", systemImage: "chart.bar")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(model.entries.enumerated()), id: \.element.id) { index, entry in
                            frequencyRow(entry, index: index)
                                .id(index)
                        }
                    }
                }
                .onChange(of: model.selectedIndex) { _, newValue in
                    withAnimation(.easeOut(duration: 0.1)) {
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }
        }
    }

    private func frequencyRow(_ entry: FrequencyEntry, index: Int) -> some View {
        let isSelected = index == model.selectedIndex

        return HStack(spacing: 12) {
            Text(entry.displayValue)
                .font(.system(size: 12, design: entry.isNull ? .default : .monospaced))
                .italic(entry.isNull)
                .foregroundStyle(entry.isNull ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(entry.count.formatted())
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .trailing)

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.16))
                    Capsule()
                        .fill(Color.accentColor.opacity(0.85))
                        .frame(width: max(1, geometry.size.width * CGFloat(max(0, entry.percentage) / 100)))
                }
            }
            .frame(width: 170, height: 7)

            Text(String(format: "%.2f%%", entry.percentage))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectedIndex = index
        }
    }

    private var footer: some View {
        HStack {
            Text("\(model.entries.count) distinct values")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text("j/k or ↑/↓ navigate  •  Enter filter  •  Esc dismiss")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func applySelection() {
        guard let entry = model.selectedEntry else { return }
        onApply(entry)
    }
}
