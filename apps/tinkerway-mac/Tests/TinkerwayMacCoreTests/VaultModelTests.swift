import Foundation
import XCTest
import TinkerwayMacCore
@testable import TinkerwayVault

@MainActor
final class VaultModelTests: XCTestCase {
    private func makeModel(vault: FakeVault = FakeVault()) -> VaultModel {
        VaultModel(vaultRoot: URL(fileURLWithPath: "/tmp/tinkerway-test-vault"), opener: { _ in vault })
    }

    func testNodesFromOlderCapturesIndentOutdentAndShowTheirWords() throws {
        // Vaults made before inline typing hold nodes derived from captures.
        let vault = FakeVault()
        let noteID = try vault.capture("  Project  kickoff  2026/12/9\n\nFull original details.")
        let root1 = try vault.convert(noteID)
        let child1 = try vault.addUnder(root1, rawText: "First child task")
        let child2 = try vault.addUnder(root1, rawText: "Second child task")
        let model = makeModel(vault: vault)
        XCTAssertTrue(model.isUnlocked)

        // The sealed capture stays readable under the cleaned-up title.
        XCTAssertEqual(model.treeNode(root1)?.title, "Project kickoff 2026-12-09")
        XCTAssertEqual(model.capturedText(for: root1), "Project  kickoff  2026/12/9\n\nFull original details.")
        XCTAssertNil(model.capturedText(for: child1), "a capture that is all title shows nothing extra")

        // Indent child2 under child1
        XCTAssertFalse(model.indent(nodeID: child1)) // first sibling cannot indent
        XCTAssertTrue(model.indent(nodeID: child2))
        let rowsAfterIndent = model.visibleTreeRows
        XCTAssertEqual(rowsAfterIndent.map(\.depth), [0, 1, 2])
        XCTAssertEqual(rowsAfterIndent.last?.id, child2)

        // Collapse root1 hides children; reveal expands ancestors and selects child2
        model.toggleCollapse(nodeID: root1)
        XCTAssertEqual(model.visibleTreeRows.count, 1)
        model.reveal(nodeID: child2)
        XCTAssertEqual(model.selectedID, child2)
        XCTAssertEqual(model.visibleTreeRows.count, 3)

        // Outdent child2 back under root1, then outdent again to root level
        XCTAssertTrue(model.outdent(nodeID: child2))
        XCTAssertEqual(model.visibleTreeRows.first(where: { $0.id == child2 })?.depth, 1)
        XCTAssertTrue(model.outdent(nodeID: child2))
        XCTAssertEqual(model.visibleTreeRows.first(where: { $0.id == child2 })?.depth, 0)
        XCTAssertFalse(model.outdent(nodeID: child2)) // root cannot outdent
    }

    func testTypingInlineBuildsTheOutline() throws {
        let model = makeModel()

        // New project opens an empty row; Return with no text saves nothing.
        model.startProject()
        let firstDraft = try XCTUnwrap(model.draft)
        XCTAssertEqual(model.selectedID, firstDraft.id)
        model.insertRow(after: firstDraft.id, text: "   ")
        XCTAssertTrue(model.forest.isEmpty)

        // Typing then Return saves the row and opens the next one below it.
        model.insertRow(after: firstDraft.id, text: "Launch")
        let launch = try XCTUnwrap(model.forest.first?.id)
        XCTAssertEqual(model.selectedID, model.draft?.id)
        XCTAssertTrue(model.streamItems.isEmpty, "typing makes outline nodes, not captures")
        XCTAssertNil(model.draft?.parentID)
        XCTAssertEqual(model.draft?.index, 1)

        // Tab nests the empty row under Launch; typing fills Launch's children in order.
        model.indentRow(try XCTUnwrap(model.draft?.id), text: "")
        XCTAssertEqual(model.draft?.parentID, launch)
        model.insertRow(after: try XCTUnwrap(model.draft?.id), text: "Write copy")
        model.insertRow(after: try XCTUnwrap(model.draft?.id), text: "Ship")
        XCTAssertEqual(model.visibleTreeRows.map(\.title), ["Launch", "Write copy", "Ship", ""])
        XCTAssertEqual(model.visibleTreeRows.map(\.depth), [0, 1, 1, 1])
        let copy = try XCTUnwrap(model.visibleTreeRows[1].id)
        let ship = try XCTUnwrap(model.visibleTreeRows[2].id)

        // Return on a row whose children show opens its first child, and the
        // earlier empty row goes away.
        model.insertRow(after: launch, text: "Launch")
        XCTAssertEqual(model.visibleTreeRows.map(\.isDraft), [false, true, false, false])
        XCTAssertEqual(model.draft?.parentID, launch)

        // ↓ from the empty row drops it; ↓ again saves a retitled row.
        model.moveCursor(from: try XCTUnwrap(model.draft?.id), text: "", by: 1)
        XCTAssertNil(model.draft)
        XCTAssertEqual(model.selectedID, copy)
        model.moveCursor(from: copy, text: "Write launch copy ", by: 1)
        XCTAssertEqual(model.treeNode(copy)?.title, "Write launch copy")
        XCTAssertEqual(model.selectedID, ship)

        // Tab then Shift-Tab: Ship comes back right after its old parent,
        // ahead of a later sibling, not at the end.
        let celebrate = try XCTUnwrap(model.createNode(title: "Celebrate", under: launch))
        model.indentRow(ship, text: "Ship")
        XCTAssertEqual(model.treeNode(copy)?.children.map(\.id), [ship])
        model.outdentRow(ship, text: "Ship")
        XCTAssertEqual(model.treeNode(launch)?.children.map(\.id), [copy, ship, celebrate])
        XCTAssertEqual(model.selectedID, ship)

        // ⌫ in an emptied row removes it and moves up; a row with children stays.
        model.removeEmptyRow(ship)
        XCTAssertEqual(model.treeNode(launch)?.children.map(\.id), [copy, celebrate])
        XCTAssertEqual(model.selectedID, copy)
        model.removeEmptyRow(launch)
        XCTAssertNotNil(model.treeNode(launch))

        // A cleared title never saves, and a late edit from an old row is ignored.
        XCTAssertEqual(model.commitTitle(copy, "  "), copy)
        XCTAssertEqual(model.treeNode(copy)?.title, "Write launch copy")
        XCTAssertNil(model.commitTitle(firstDraft.id, "Stale"))
        XCTAssertEqual(model.forest.map(\.id), [launch])

        // Esc in an empty row drops it and clears the cursor.
        model.insertRow(after: celebrate, text: "Celebrate")
        let lastDraft = try XCTUnwrap(model.draft)
        XCTAssertEqual(lastDraft.index, 2)
        model.endEditing(lastDraft.id, text: "", deselect: true)
        XCTAssertNil(model.draft)
        XCTAssertNil(model.selectedID)
    }

    func testProjectOutlineEditing() throws {
        let model = makeModel()
        let alpha = try XCTUnwrap(model.createNode(title: "Alpha"))
        let beta = try XCTUnwrap(model.createNode(title: "Beta"))
        let spec = try XCTUnwrap(model.createNode(title: "Spec", under: alpha))
        let call = try XCTUnwrap(model.createNode(title: "Call the printer", under: beta))
        let book = try XCTUnwrap(model.createNode(title: "Book venue", under: beta))
        XCTAssertNil(model.createNode(title: "   "))
        XCTAssertEqual(model.selectedID, book)
        XCTAssertTrue(model.streamItems.isEmpty, "outline nodes capture nothing")

        // Reorder siblings: Book venue up, then Alpha down below Beta.
        XCTAssertTrue(model.moveUp(nodeID: book))
        XCTAssertEqual(model.visibleTreeRows.filter { $0.parentID == beta }.map(\.id), [book, call])
        XCTAssertFalse(model.moveUp(nodeID: book), "already first")
        XCTAssertTrue(model.moveDown(nodeID: alpha))
        XCTAssertEqual(model.forest.map(\.id), [beta, alpha])
        XCTAssertFalse(model.moveDown(nodeID: alpha), "already last")

        // Move to: a node's own subtree is never offered as a destination.
        XCTAssertEqual(model.moveDestinations(for: beta).map(\.title), ["Alpha", "Spec"])
        XCTAssertTrue(model.move(nodeID: book, to: spec))
        XCTAssertEqual(model.visibleTreeRows.first { $0.id == book }?.depth, 2)

        XCTAssertTrue(model.rename(nodeID: beta, to: "  Beta launch "))
        XCTAssertEqual(model.treeNode(beta)?.title, "Beta launch")
        XCTAssertFalse(model.rename(nodeID: beta, to: ""))

        // Delete Beta: its child takes its place.
        XCTAssertTrue(model.delete(nodeID: beta))
        XCTAssertEqual(model.forest.map(\.id), [call, alpha])
        XCTAssertTrue(model.delete(nodeID: spec))
        XCTAssertEqual(model.selectedID, alpha, "deleting moves the cursor to the row above")
        XCTAssertEqual(model.forest.last?.children.map(\.id), [book])
    }

    func testZoomShowsOneBranchAndKeepsEditsInsideIt() throws {
        let model = makeModel()
        let launch = try XCTUnwrap(model.createNode(title: "Launch"))
        let copy = try XCTUnwrap(model.createNode(title: "Write copy", under: launch))
        let draftCopy = try XCTUnwrap(model.createNode(title: "Draft", under: copy))
        let ship = try XCTUnwrap(model.createNode(title: "Ship", under: launch))
        let home = try XCTUnwrap(model.createNode(title: "Home"))

        // Zooming into Launch: its children are the top rows, Home is gone,
        // and the cursor lands on the first child.
        model.zoom(into: launch)
        XCTAssertEqual(model.visibleTreeRows.map(\.id), [copy, draftCopy, ship])
        XCTAssertEqual(model.visibleTreeRows.map(\.depth), [0, 1, 0])
        XCTAssertEqual(model.selectedID, copy)
        XCTAssertTrue(model.zoomPath.isEmpty)

        // Shift-Tab can't leave the zoomed node; one level deeper it can.
        XCTAssertFalse(model.outdent(nodeID: ship))
        XCTAssertTrue(model.outdent(nodeID: draftCopy))
        XCTAssertEqual(model.treeNode(launch)?.children.map(\.id), [copy, draftCopy, ship])

        // New rows land inside the zoomed node, first or last.
        model.startProject()
        model.insertRow(after: try XCTUnwrap(model.draft?.id), text: "Celebrate")
        XCTAssertEqual(model.treeNode(launch)?.children.last?.title, "Celebrate")
        XCTAssertEqual(model.draft?.parentID, launch)
        model.outdentRow(try XCTUnwrap(model.draft?.id), text: "")
        XCTAssertEqual(model.draft?.parentID, launch, "an empty row can't leave the zoom either")
        model.insertFirstChild(title: "Launch day")
        XCTAssertEqual(model.treeNode(launch)?.title, "Launch day")
        XCTAssertEqual(model.draft?.index, 0)

        // Zooming into an empty node opens a row to type into; the breadcrumb
        // lists its parents, and zooming out puts the cursor on it.
        model.zoom(into: ship)
        XCTAssertEqual(model.zoomPath.map(\.id), [launch])
        XCTAssertEqual(model.draft?.parentID, ship)
        XCTAssertEqual(model.selectedID, model.draft?.id)
        model.zoomOut()
        XCTAssertEqual(model.zoomID, launch)
        XCTAssertNil(model.draft)
        XCTAssertEqual(model.selectedID, ship)

        // Deleting the zoomed node falls back to its closest parent.
        model.zoom(into: copy)
        XCTAssertTrue(model.delete(nodeID: copy))
        XCTAssertEqual(model.zoomID, launch)

        // Revealing a node outside the zoom shows the whole outline.
        model.reveal(nodeID: home)
        XCTAssertNil(model.zoomID)
        XCTAssertEqual(model.selectedID, home)
    }

    func testUnlockFailureIsReportedCleanly() {
        let failedModel = VaultModel(
            vaultRoot: URL(fileURLWithPath: "/tmp/missing-key-vault"),
            opener: { _ in throw VaultError.keystore("missing master key in Keychain") }
        )
        XCTAssertFalse(failedModel.isUnlocked)
        if case .failed(let message) = failedModel.loadState {
            XCTAssertTrue(message.contains("missing master key"), message)
        } else {
            XCTFail("expected failed loadState")
        }
    }
}
