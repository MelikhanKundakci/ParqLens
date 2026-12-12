import XCTest
@testable import ParqLensCore

final class QueryPipelineTests: XCTestCase {
    private var source: DataSource {
        DataSource(url: URL(fileURLWithPath: "/tmp/data.csv"), kind: .csv)
    }

    func testSortTogglesOffOnThirdPress() {
        var pipeline = QueryPipeline(state: QueryState(source: source))

        pipeline.toggleSort(columnName: "name")
        XCTAssertEqual(pipeline.state.sorts, [QuerySort(columnName: "name", ascending: true)])

        pipeline.toggleSort(columnName: "name")
        XCTAssertEqual(pipeline.state.sorts, [QuerySort(columnName: "name", ascending: false)])

        pipeline.toggleSort(columnName: "name")
        XCTAssertEqual(pipeline.state.sorts, [])
    }

    func testUndoRedoRestoresSnapshots() {
        var pipeline = QueryPipeline(state: QueryState(source: source))
        pipeline.setGlobalSearch("Müller")
        pipeline.setSorts([QuerySort(columnName: "id", ascending: false)])

        XCTAssertEqual(pipeline.undoDepth, 2)
        XCTAssertTrue(pipeline.canUndo)

        XCTAssertTrue(pipeline.undo())
        XCTAssertEqual(pipeline.state.globalSearch, "Müller")
        XCTAssertEqual(pipeline.state.sorts, [])

        XCTAssertTrue(pipeline.undo())
        XCTAssertNil(pipeline.state.globalSearch)
        XCTAssertFalse(pipeline.canUndo)

        XCTAssertTrue(pipeline.redo())
        XCTAssertEqual(pipeline.state.globalSearch, "Müller")
        XCTAssertEqual(pipeline.undoDepth, 1)
        XCTAssertEqual(pipeline.redoDepth, 1)
    }

    func testNewChangeClearsRedoStack() {
        var pipeline = QueryPipeline(state: QueryState(source: source))
        pipeline.setGlobalSearch("one")
        XCTAssertTrue(pipeline.undo())
        XCTAssertTrue(pipeline.canRedo)

        pipeline.setGlobalSearch("two")
        XCTAssertFalse(pipeline.canRedo)
    }

    func testNoOpDoesNotPushUndo() {
        var pipeline = QueryPipeline(state: QueryState(source: source))
        pipeline.setGlobalSearch("   ")
        XCTAssertEqual(pipeline.undoDepth, 0)
        XCTAssertNil(pipeline.state.globalSearch)
    }

    func testUndoDepthIsCapped() {
        var pipeline = QueryPipeline(state: QueryState(source: source), maxUndoDepth: 3)
        pipeline.setGlobalSearch("one")
        pipeline.setGlobalSearch("two")
        pipeline.setGlobalSearch("three")
        pipeline.setGlobalSearch("four")

        XCTAssertEqual(pipeline.undoDepth, 3)
        XCTAssertTrue(pipeline.undo())
        XCTAssertEqual(pipeline.state.globalSearch, "three")
        XCTAssertTrue(pipeline.undo())
        XCTAssertEqual(pipeline.state.globalSearch, "two")
        XCTAssertTrue(pipeline.undo())
        XCTAssertEqual(pipeline.state.globalSearch, "one")
        XCTAssertFalse(pipeline.canUndo)
    }

    func testHiddenColumnsAreUndoable() {
        var pipeline = QueryPipeline(state: QueryState(source: source))
        pipeline.toggleColumnVisibility("secret")
        XCTAssertTrue(pipeline.state.hiddenColumns.contains("secret"))
        XCTAssertTrue(pipeline.undo())
        XCTAssertFalse(pipeline.state.hiddenColumns.contains("secret"))
    }
}
