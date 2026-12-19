import Carbon.HIToolbox
import Foundation
import XCTest
import TinkerwayMacCore
@testable import TinkerwayVault

@MainActor
final class VaultModelTests: XCTestCase {
    private func makeModel(vault: FakeVault = FakeVault()) -> VaultModel {
        let suiteName = "tinkerway.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
        }
        return VaultModel(
            vaultRoot: URL(fileURLWithPath: "/tmp/tinkerway-test-vault"),
            shortcutStore: ShortcutStore(defaults: defaults),
            opener: { _ in vault }
        )
    }

    func testCaptureConvertAddUnderIndentOutdentAndDetailFlow() throws {
        let model = makeModel()
        XCTAssertTrue(model.isUnlocked)
        XCTAssertTrue(model.streamItems.isEmpty)

        // Capture a thought into Stream as Queued
        XCTAssertTrue(model.capture("  Project  kickoff  2026/12/9\n\nFull original details."))
        XCTAssertEqual(model.streamItems.count, 1)
        XCTAssertEqual(model.queuedCount, 1)
        let firstNoteID = model.streamItems[0].id
        XCTAssertTrue(model.streamItems[0].isQueued)

        // Open original detail before converting
        model.openOriginal(noteID: firstNoteID)
        XCTAssertEqual(model.selectedDetail?.rawText, "  Project  kickoff  2026/12/9\n\nFull original details.")
        XCTAssertNil(model.selectedDetail?.nodeID)

        // Convert to root node
        let root1 = try XCTUnwrap(model.convert(noteID: firstNoteID))
        XCTAssertEqual(model.queuedCount, 0)
        XCTAssertEqual(model.streamItems[0].nodeID, root1)
        XCTAssertEqual(model.streamItems[0].nodeTitle, "Project kickoff 2026-12-09")

        // Aim compose at root1 ("Add under") and submit
        model.aimCompose(at: root1)
        XCTAssertEqual(model.aimedParentTitle, "Project kickoff 2026-12-09")
        model.composeText = "First child task"
        XCTAssertTrue(model.submitCompose())
        XCTAssertNil(model.aimedParentID)
        XCTAssertEqual(model.composeText, "")

        let child1 = try XCTUnwrap(model.visibleTreeRows.first(where: { $0.title == "First child task" })?.id)
        let child2 = try XCTUnwrap(model.addUnder(parentID: root1, rawText: "Second child task"))

        // Indent child2 under child1
        XCTAssertFalse(model.indent(nodeID: child1)) // first sibling cannot indent
        XCTAssertTrue(model.indent(nodeID: child2))
        let rowsAfterIndent = model.visibleTreeRows
        XCTAssertEqual(rowsAfterIndent.map(\.depth), [0, 1, 2])
        XCTAssertEqual(rowsAfterIndent.last?.id, child2)

        // Collapse root1 hides children; showInTree expands ancestors and selects child2
        model.toggleCollapse(nodeID: root1)
        XCTAssertEqual(model.visibleTreeRows.count, 1)
        model.showInTree(nodeID: child2)
        XCTAssertEqual(model.selectedLayer, .tree)
        XCTAssertEqual(model.selection, .node(child2))
        XCTAssertEqual(model.visibleTreeRows.count, 3)
        XCTAssertEqual(
            model.selectedDetail?.breadcrumb,
            ["Project kickoff 2026-12-09", "First child task", "Second child task"]
        )
        XCTAssertEqual(model.selectedDetail?.rawText, "Second child task")

        // Outdent child2 back under root1, then outdent again to root level
        XCTAssertTrue(model.outdent(nodeID: child2))
        XCTAssertEqual(model.visibleTreeRows.first(where: { $0.id == child2 })?.depth, 1)
        XCTAssertTrue(model.outdent(nodeID: child2))
        XCTAssertEqual(model.visibleTreeRows.first(where: { $0.id == child2 })?.depth, 0)
        XCTAssertFalse(model.outdent(nodeID: child2)) // root cannot outdent
    }

    func testProjectOutlineEditingAndAimedQuickCapture() throws {
        let model = makeModel()
        XCTAssertEqual(model.selectedLayer, .tree, "the app lands on the outline")

        let alpha = try XCTUnwrap(model.createNode(title: "Alpha"))
        let beta = try XCTUnwrap(model.createNode(title: "Beta"))
        let spec = try XCTUnwrap(model.createNode(title: "Spec", under: alpha))
        XCTAssertNil(model.createNode(title: "   "))
        XCTAssertEqual(model.selection, .node(spec))
        XCTAssertTrue(model.streamItems.isEmpty, "direct nodes capture nothing")

        // Quick Capture aimed at Beta files under Beta; without a target it queues in Stream.
        model.quickCaptureTargetID = beta
        XCTAssertEqual(model.quickCaptureTargetTitle, "Beta")
        XCTAssertTrue(model.quickCapture("Call the printer"))
        XCTAssertTrue(model.quickCapture("Book venue"))
        let call = try XCTUnwrap(model.visibleTreeRows.first { $0.title == "Call the printer" })
        XCTAssertEqual(call.parentID, beta)
        XCTAssertEqual(model.queuedCount, 0)

        // Reorder siblings: Book venue up, then Alpha down below Beta.
        let book = try XCTUnwrap(model.visibleTreeRows.first { $0.title == "Book venue" }?.id)
        XCTAssertTrue(model.moveUp(nodeID: book))
        XCTAssertEqual(model.visibleTreeRows.filter { $0.parentID == beta }.map(\.id), [book, call.id])
        XCTAssertFalse(model.moveUp(nodeID: book), "already first")
        XCTAssertTrue(model.moveDown(nodeID: alpha))
        XCTAssertEqual(model.forest.map(\.id), [beta, alpha])
        XCTAssertFalse(model.moveDown(nodeID: alpha), "already last")

        // Move to: a node's own subtree is never offered as a destination.
        XCTAssertEqual(model.moveDestinations(for: beta).map(\.title), ["Alpha", "Spec"])
        XCTAssertTrue(model.move(nodeID: book, to: spec))
        XCTAssertEqual(model.visibleTreeRows.first { $0.id == book }?.depth, 2)

        XCTAssertTrue(model.rename(nodeID: beta, to: "  Beta launch "))
        XCTAssertEqual(model.quickCaptureTargetTitle, "Beta launch")
        XCTAssertFalse(model.rename(nodeID: beta, to: ""))

        // Delete Beta: its child takes its place, the target clears, and the
        // capture behind a deleted derived node goes back to Queued.
        XCTAssertTrue(model.delete(nodeID: beta))
        XCTAssertEqual(model.forest.map(\.id), [call.id, alpha])
        XCTAssertNil(model.quickCaptureTargetID)
        XCTAssertTrue(model.delete(nodeID: call.id))
        XCTAssertEqual(model.queuedCount, 1)
        XCTAssertTrue(model.delete(nodeID: spec))
        XCTAssertEqual(model.selection, .node(alpha), "deleting selects the parent")
        XCTAssertEqual(model.forest.first?.children.map(\.id), [book])
        XCTAssertTrue(model.quickCapture("Loose thought"))
        XCTAssertEqual(model.queuedCount, 2)
    }

    func testEmptyCaptureIsIgnoredAndUnlockFailureIsReportedCleanly() {
        let model = makeModel()
        XCTAssertFalse(model.capture("   \n\t  "))
        XCTAssertTrue(model.streamItems.isEmpty)
        XCTAssertNil(model.lastActionError)

        let suiteName = "tinkerway.fail.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
        }
        let failedModel = VaultModel(
            vaultRoot: URL(fileURLWithPath: "/tmp/missing-key-vault"),
            shortcutStore: ShortcutStore(defaults: defaults),
            opener: { _ in throw VaultError.keystore("missing master key in Keychain") }
        )
        XCTAssertFalse(failedModel.isUnlocked)
        if case .failed(let message) = failedModel.loadState {
            XCTAssertTrue(message.contains("missing master key"), message)
        } else {
            XCTFail("expected failed loadState")
        }
    }

    func testShortcutDefaultsPersistenceAndFormatting() {
        XCTAssertEqual(HotKeyShortcut.defaultQuickCapture.displayString, "⌥Space")

        let custom = HotKeyShortcut(
            keyCode: UInt32(kVK_Space),
            carbonModifiers: UInt32(controlKey | optionKey)
        )
        XCTAssertEqual(custom.displayString, "⌃⌥Space")

        let suiteName = "tinkerway.shortcut.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
        }
        let store = ShortcutStore(defaults: defaults)
        XCTAssertEqual(store.load(), .defaultQuickCapture)

        store.save(custom)
        XCTAssertEqual(store.load(), custom)

        let reset = store.reset()
        XCTAssertEqual(reset, .defaultQuickCapture)
        XCTAssertEqual(store.load(), .defaultQuickCapture)
    }

    func testDirectNodeDetailHasNilNoteIDAndIsReadable() throws {
        let vault = FakeVault()
        let projectID = try vault.createNode(title: "Tinkerway", under: nil)
        let model = makeModel(vault: vault)

        XCTAssertEqual(model.visibleTreeRows.count, 1)
        XCTAssertNil(model.visibleTreeRows[0].sourceNoteID)

        model.openNodeDetail(nodeID: projectID)
        let detail = try XCTUnwrap(model.selectedDetail)
        XCTAssertEqual(detail.heading, "Tinkerway")
        XCTAssertEqual(detail.subtitle, "Outline node")
        XCTAssertNil(detail.noteID)
        XCTAssertEqual(detail.nodeID, projectID)
        XCTAssertTrue(detail.isReadable)
        XCTAssertEqual(detail.rawText, "")
    }
}
