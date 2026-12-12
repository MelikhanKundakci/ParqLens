import AppKit
import ParqLensCore
import SwiftUI

struct GridCommandActions {
    var openFrequencyTable: (() -> Void)?
    var openCommandPalette: (() -> Void)?
    var toggleScratchpad: (() -> Void)?
    var toggleInspector: (() -> Void)?

    init(
        openFrequencyTable: (() -> Void)? = nil,
        openCommandPalette: (() -> Void)? = nil,
        toggleScratchpad: (() -> Void)? = nil,
        toggleInspector: (() -> Void)? = nil
    ) {
        self.openFrequencyTable = openFrequencyTable
        self.openCommandPalette = openCommandPalette
        self.toggleScratchpad = toggleScratchpad
        self.toggleInspector = toggleInspector
    }
}

struct VirtualizedGridView: NSViewRepresentable {
    @ObservedObject var model: GridModel
    var actions = GridCommandActions()

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model, actions: actions)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = CursorTableView()
        tableView.headerView = NSTableHeaderView()
        tableView.rowHeight = 26
        tableView.intercellSpacing = NSSize(width: 2, height: 0)
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.gridStyleMask = [.solidHorizontalGridLineMask]
        tableView.gridColor = NSColor.separatorColor.withAlphaComponent(0.35)
        tableView.selectionHighlightStyle = .none
        tableView.allowsMultipleSelection = true
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = true
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.focusRingType = .none
        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.doubleClickedRow(_:))

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        context.coordinator.attach(tableView: tableView, scrollView: scrollView)
        context.coordinator.applySchema()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.model = model
        context.coordinator.actions = actions
        context.coordinator.refresh()
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var model: GridModel
        var actions: GridCommandActions

        weak var tableView: CursorTableView?
        private let router = KeyboardCommandRouter()

        private var schemaSignature: String?
        private var lastRowCount = -1
        private var lastPageRevision: UInt64 = 0
        private var lastActiveCell: CellAddress?
        private var lastSort: QuerySort?
        private var lastScrollRequest: UInt64? = nil
        private var isSyncingSort = false
        private var isLiveScrolling = false
        private var settleTask: Task<Void, Never>?
        private var commandMonitor: EventMonitorToken?

        init(model: GridModel, actions: GridCommandActions) {
            self.model = model
            self.actions = actions
        }

        deinit {
            settleTask?.cancel()
            NotificationCenter.default.removeObserver(self)
        }

        func attach(tableView: CursorTableView, scrollView: NSScrollView) {
            self.tableView = tableView
            router.model = model
            updateRouterActions()
            router.scrollToActiveCell = { [weak self] in
                self?.scrollToActiveCell()
            }

            tableView.onCellClick = { [weak self] row, column in
                guard let self else { return }
                self.model.setActiveCell(row: row, column: column)
                self.syncActiveCell()
            }
            tableView.onKeyEvent = { [weak self] key, selectedRows in
                guard let self else { return false }
                let handled = self.router.handle(key: key, selectedRows: selectedRows)
                if handled {
                    self.syncActiveCell()
                }
                return handled
            }

            scrollView.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(contentViewBoundsDidChange(_:)),
                name: NSView.boundsDidChangeNotification,
                object: scrollView.contentView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(scrollViewDidLiveScroll(_:)),
                name: NSScrollView.didLiveScrollNotification,
                object: scrollView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(scrollViewDidEndLiveScroll(_:)),
                name: NSScrollView.didEndLiveScrollNotification,
                object: scrollView
            )

            if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
                guard let self else { return event }
                guard event.modifierFlags.contains(.command) else { return event }

                let key = RoutedKey(event: event)
                let handled = MainActor.assumeIsolated { () -> Bool in
                    guard let tableView = self.tableView,
                          tableView.window?.firstResponder === tableView else {
                        return false
                    }
                    let consumed = self.router.handle(
                        key: key,
                        selectedRows: tableView.selectedRowIndexes
                    )
                    if consumed {
                        self.syncActiveCell()
                        self.scrollToActiveCell()
                    }
                    return consumed
                }
                return handled ? nil : event
            }) {
                commandMonitor = EventMonitorToken(token: monitor)
            }

            scheduleViewportRefresh()
        }

        func updateRouterActions() {
            router.openFrequencyTable = actions.openFrequencyTable
            router.openCommandPalette = actions.openCommandPalette
            router.toggleScratchpad = actions.toggleScratchpad
            router.toggleInspector = actions.toggleInspector
        }

        func applySchema() {
            guard let tableView else { return }
            let columns = model.visibleColumns
            let signature = columns
                .map { "\($0.name)|\($0.typeName)|\($0.kind.rawValue)" }
                .joined(separator: "§")

            guard signature != schemaSignature else { return }
            schemaSignature = signature
            lastRowCount = -1

            for tableColumn in tableView.tableColumns {
                tableView.removeTableColumn(tableColumn)
            }

            for (index, column) in columns.enumerated() {
                let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(columnIdentifier(index)))
                tableColumn.title = column.name
                tableColumn.headerToolTip = "\(column.name) — \(column.typeName)"
                tableColumn.width = width(for: column)
                tableColumn.minWidth = 60
                tableColumn.maxWidth = 600
                tableColumn.resizingMask = .userResizingMask
                if model.supportsSorting {
                    tableColumn.sortDescriptorPrototype = NSSortDescriptor(
                        key: columnIdentifier(index),
                        ascending: true
                    )
                }
                tableView.addTableColumn(tableColumn)
            }

            tableView.reloadData()
            syncSortDescriptors()
        }

        func refresh() {
            router.model = model
            updateRouterActions()
            applySchema()
            guard let tableView else { return }

            if model.filteredRowCount != lastRowCount {
                lastRowCount = model.filteredRowCount
                tableView.reloadData()
                scheduleViewportRefresh()
            }

            if model.pageLoadRevision != lastPageRevision {
                lastPageRevision = model.pageLoadRevision
                reloadVisibleRows()
            }

            syncSortDescriptors()
            syncActiveCell()

            if let lastScrollRequest, lastScrollRequest != model.scrollRequest {
                self.lastScrollRequest = model.scrollRequest
                scrollToActiveCell()
            } else if lastScrollRequest == nil {
                lastScrollRequest = model.scrollRequest
            }

            updateViewport(allowPrefetch: !isLiveScrolling)
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            model.filteredRowCount
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn,
                  let columnIndex = columnIndex(from: tableColumn.identifier) else {
                return nil
            }

            let columns = model.visibleColumns
            guard columnIndex >= 0, columnIndex < columns.count else { return nil }

            let reuseIdentifier = NSUserInterfaceItemIdentifier("GridCell")
            let cell: GridCellView
            if let reused = tableView.makeView(withIdentifier: reuseIdentifier, owner: nil) as? GridCellView {
                cell = reused
            } else {
                cell = GridCellView()
                cell.identifier = reuseIdentifier
            }

            let value = model.cellValue(row: row, column: columnIndex)
            let isActive = model.activeCell == CellAddress(row: row, column: columnIndex)
            cell.configure(column: columns[columnIndex], value: value, isActive: isActive)
            return cell
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard model.supportsSorting,
                  !isSyncingSort,
                  let descriptor = tableView.sortDescriptors.first,
                  let key = descriptor.key,
                  let columnIndex = columnIndex(from: key) else {
                return
            }
            model.setSort(columnIndex: columnIndex, ascending: descriptor.ascending)
            lastSort = model.currentSort
        }

        @objc func doubleClickedRow(_ sender: Any?) {
            guard let tableView else { return }
            let row = tableView.clickedRow
            let column = tableView.clickedColumn
            if row >= 0, column >= 0 {
                model.setActiveCell(row: row, column: column)
                syncActiveCell()
            }
            model.showDetailForActiveCell()
        }

        // MARK: - Viewport

        private func updateViewport(allowPrefetch: Bool) {
            guard let tableView, let cache = model.cache else { return }

            let rowCount = model.filteredRowCount
            guard rowCount > 0 else {
                cache.updateViewport(
                    visiblePageIndices: [],
                    totalRowCount: 0,
                    allowPrefetch: false
                )
                return
            }

            let visibleRange = tableView.rows(in: tableView.visibleRect)
            guard visibleRange.location != NSNotFound, visibleRange.length > 0 else {
                return
            }

            let firstPage = max(0, visibleRange.location) / ChunkedRowCache.pageSize
            let lastRow = min(rowCount - 1, visibleRange.location + visibleRange.length - 1)
            let lastPage = max(firstPage, lastRow / ChunkedRowCache.pageSize)
            let pages = Set(firstPage...lastPage)

            cache.updateViewport(
                visiblePageIndices: pages,
                totalRowCount: rowCount,
                allowPrefetch: allowPrefetch && !isLiveScrolling
            )
        }

        private func scheduleViewportRefresh(attempt: Int = 0) {
            let delay: TimeInterval = attempt == 0 ? 0 : 0.05
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, let tableView = self.tableView else { return }
                let range = tableView.rows(in: tableView.visibleRect)
                if range.location != NSNotFound, range.length > 0 {
                    self.updateViewport(allowPrefetch: !self.isLiveScrolling)
                } else if attempt < 20 {
                    self.scheduleViewportRefresh(attempt: attempt + 1)
                }
            }
        }

        @objc private func contentViewBoundsDidChange(_ notification: Notification) {
            updateViewport(allowPrefetch: false)
            if !isLiveScrolling {
                schedulePrefetchAfterSettle()
            }
        }

        @objc private func scrollViewDidLiveScroll(_ notification: Notification) {
            isLiveScrolling = true
            settleTask?.cancel()
            updateViewport(allowPrefetch: false)
        }

        @objc private func scrollViewDidEndLiveScroll(_ notification: Notification) {
            isLiveScrolling = false
            schedulePrefetchAfterSettle()
        }

        private func schedulePrefetchAfterSettle() {
            settleTask?.cancel()
            settleTask = Task { [weak self] in
                do {
                    try await Task.sleep(nanoseconds: 40_000_000)
                } catch {
                    return
                }
                guard !Task.isCancelled, let self else { return }
                self.updateViewport(allowPrefetch: true)
            }
        }

        // MARK: - Helpers

        private func scrollToActiveCell() {
            guard let tableView, let active = model.activeCell else { return }
            tableView.scrollRowToVisible(active.row)
            if active.column >= 0, active.column < tableView.numberOfColumns {
                tableView.scrollColumnToVisible(active.column)
            }
        }

        private func columnIdentifier(_ index: Int) -> String {
            "col-\(index)"
        }

        private func columnIndex(from identifier: NSUserInterfaceItemIdentifier) -> Int? {
            columnIndex(from: identifier.rawValue)
        }

        private func columnIndex(from key: String) -> Int? {
            guard key.hasPrefix("col-") else { return nil }
            return Int(key.dropFirst(4))
        }

        private func width(for column: ColumnSchema) -> CGFloat {
            switch column.kind {
            case .integer, .floatingPoint, .decimal:
                return 120
            case .boolean:
                return 90
            case .date, .timestamp:
                return 170
            case .time:
                return 110
            case .structType, .list, .map, .unionType, .json:
                return 145
            default:
                return 180
            }
        }

        private func syncSortDescriptors() {
            guard let tableView else { return }
            let desired = model.supportsSorting ? model.currentSort : nil
            if desired == lastSort {
                return
            }

            isSyncingSort = true
            defer { isSyncingSort = false }

            if let desired,
               let index = model.visibleColumns.firstIndex(where: { $0.name == desired.columnName }) {
                tableView.sortDescriptors = [
                    NSSortDescriptor(key: columnIdentifier(index), ascending: desired.ascending),
                ]
            } else {
                tableView.sortDescriptors = []
            }
            lastSort = desired
        }

        private func syncActiveCell() {
            guard let tableView else { return }
            let current = model.activeCell
            guard current != lastActiveCell else { return }

            var rows = IndexSet()
            if let previous = lastActiveCell, previous.row >= 0, previous.row < model.filteredRowCount {
                rows.insert(previous.row)
            }
            if let current, current.row >= 0, current.row < model.filteredRowCount {
                rows.insert(current.row)
            }
            lastActiveCell = current

            guard !rows.isEmpty, tableView.numberOfColumns > 0 else { return }
            tableView.reloadData(
                forRowIndexes: rows,
                columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns)
            )
        }

        private func reloadVisibleRows() {
            guard let tableView else { return }
            let visibleRange = tableView.rows(in: tableView.visibleRect)
            guard visibleRange.location != NSNotFound, visibleRange.length > 0 else {
                return
            }

            let rows = IndexSet(
                integersIn: visibleRange.location..<(visibleRange.location + visibleRange.length)
            )
            let columns = IndexSet(integersIn: 0..<tableView.numberOfColumns)
            tableView.reloadData(forRowIndexes: rows, columnIndexes: columns)
        }
    }
}
