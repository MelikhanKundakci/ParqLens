import ParqLensCore
import SwiftUI

struct ParseOptionsView: View {
    @ObservedObject var tab: TableTab
    @Environment(\.dismiss) private var dismiss

    @State private var delimiter: DelimiterChoice
    @State private var hasHeader: Bool
    @State private var ignoreErrors: Bool
    @State private var skipRows: Int
    @State private var encoding: TextEncoding

    init(tab: TableTab) {
        self.tab = tab
        _delimiter = State(initialValue: DelimiterChoice(character: tab.parseOptions.delimiter))
        _hasHeader = State(initialValue: tab.parseOptions.hasHeader)
        _ignoreErrors = State(initialValue: tab.parseOptions.ignoreErrors)
        _skipRows = State(initialValue: tab.parseOptions.skipRows)
        _encoding = State(initialValue: tab.parseOptions.encoding)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Parse Options")
                .font(.headline)

            Text(tab.source.displayName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            VStack(alignment: .leading, spacing: 10) {
                optionRow("Delimiter") {
                    Picker("", selection: $delimiter) {
                        ForEach(DelimiterChoice.allCases) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .disabled(isJSONL)
                }

                optionRow("Encoding") {
                    Picker("", selection: $encoding) {
                        ForEach(TextEncoding.allCases) { value in
                            Text(value.displayName).tag(value)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .disabled(isJSONL)
                }

                Toggle("First row is a header", isOn: $hasHeader)
                    .disabled(isJSONL)

                Toggle("Ignore malformed rows", isOn: $ignoreErrors)
            }

            optionRow("Skip rows") {
                HStack(spacing: 6) {
                    Stepper(value: $skipRows, in: 0...100_000) {
                        Text("\(skipRows)")
                            .monospacedDigit()
                    }
                    .disabled(isJSONL)
                }
            }

            if isJSONL {
                Text("JSONL uses DuckDB schema inference. ignore_errors applies to malformed JSON objects.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack {
                Button("Reset to Defaults") {
                    delimiter = .auto
                    hasHeader = true
                    ignoreErrors = false
                    skipRows = 0
                    encoding = .utf8
                }

                Spacer()

                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Apply") {
                    var options = tab.parseOptions
                    options.delimiter = delimiter.character
                    options.hasHeader = hasHeader
                    options.ignoreErrors = ignoreErrors
                    options.skipRows = max(0, skipRows)
                    options.encoding = encoding
                    tab.applyParseOptions(options)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    private var isJSONL: Bool {
        tab.source.kind == .jsonl
    }

    private func optionRow<Content: View>(
        _ label: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .frame(width: 110, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }
}

private enum DelimiterChoice: String, CaseIterable, Identifiable, Hashable {
    case auto
    case comma
    case semicolon
    case tab
    case pipe

    var id: String { rawValue }

    init(character: Character?) {
        switch character {
        case nil: self = .auto
        case ",": self = .comma
        case ";": self = .semicolon
        case "\t": self = .tab
        case "|": self = .pipe
        default: self = .auto
        }
    }

    var character: Character? {
        switch self {
        case .auto: return nil
        case .comma: return ","
        case .semicolon: return ";"
        case .tab: return "\t"
        case .pipe: return "|"
        }
    }

    var label: String {
        switch self {
        case .auto: return "Auto-detect"
        case .comma: return "Comma ( , )"
        case .semicolon: return "Semicolon ( ; )"
        case .tab: return "Tab ( ⇥ )"
        case .pipe: return "Pipe ( | )"
        }
    }
}
