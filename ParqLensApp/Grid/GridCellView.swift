import AppKit
import ParqLensCore

final class GridCellView: NSTableCellView {
    private let valueLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.masksToBounds = true

        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.maximumNumberOfLines = 1
        valueLabel.isSelectable = false
        valueLabel.isEditable = false
        valueLabel.isBezeled = false
        valueLabel.drawsBackground = false
        addSubview(valueLabel)
        textField = valueLabel

        NSLayoutConstraint.activate([
            valueLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            valueLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(column: ColumnSchema, value: CellValue?, isActive: Bool) {
        layer?.borderWidth = isActive ? 1.5 : 0
        layer?.borderColor = isActive ? NSColor.controlAccentColor.cgColor : NSColor.clear.cgColor
        layer?.backgroundColor = isActive
            ? NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor
            : NSColor.clear.cgColor

        let baseFont = column.isNumeric
            ? NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            : NSFont.systemFont(ofSize: 12)
        valueLabel.alignment = column.isNumeric ? .right : .left
        valueLabel.toolTip = nil

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let labelColor = isDark
            ? NSColor(calibratedWhite: 0.93, alpha: 1)
            : NSColor(calibratedWhite: 0.12, alpha: 1)
        let subtleColor = isDark
            ? NSColor(calibratedWhite: 0.70, alpha: 1)
            : NSColor(calibratedWhite: 0.40, alpha: 1)

        guard let value else {
            valueLabel.attributedStringValue = NSAttributedString(
                string: "▁▁▁▁",
                attributes: [
                    .font: baseFont,
                    .foregroundColor: subtleColor.withAlphaComponent(0.65),
                ]
            )
            return
        }

        switch value {
        case .null:
            let italicFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
            valueLabel.attributedStringValue = NSAttributedString(
                string: " NULL ",
                attributes: [
                    .font: italicFont,
                    .foregroundColor: labelColor,
                    .backgroundColor: labelColor.withAlphaComponent(isDark ? 0.12 : 0.07),
                ]
            )
            valueLabel.toolTip = "SQL NULL"

        case .nested(let kind, let preview, let json):
            valueLabel.attributedStringValue = NSAttributedString(
                string: " \(preview) ",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                    .foregroundColor: NSColor.controlAccentColor,
                    .backgroundColor: NSColor.controlAccentColor.withAlphaComponent(0.16),
                ]
            )
            valueLabel.toolTip = "\(kind.rawValue): \(json.prefix(500))"

        case .text(let string):
            if string.isEmpty {
                valueLabel.attributedStringValue = NSAttributedString(
                    string: "\"\"",
                    attributes: [
                        .font: baseFont,
                        .foregroundColor: labelColor,
                        .backgroundColor: labelColor.withAlphaComponent(isDark ? 0.09 : 0.05),
                    ]
                )
                valueLabel.toolTip = "Empty string"
            } else {
                valueLabel.stringValue = string
                valueLabel.font = baseFont
                valueLabel.textColor = .labelColor
                valueLabel.toolTip = string
            }
        }
    }
}
