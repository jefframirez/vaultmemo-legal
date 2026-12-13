import Combine
import StoreKit
import StoreKitTest
import XCTest
@testable import VaultMemo

final class VaultMemoTests: XCTestCase {
    func testMarkdownFormatsAndEmptyTranscript() throws {
        let epoch = Date(timeIntervalSince1970: 0)
        let input = "First  thought. Second idea!\n\nBuy milk"
        let header = "---\ndate: 1970-01-01T00:00:00Z\nsource: VaultMemo\ntags: [voice-capture, inbox]\n---\n\n"
        for (tasks, marker) in [(false, "- "), (true, "- [ ] ")] {
            let note = try MarkdownNote.render(input, tasks: tasks, date: epoch)
            XCTAssertEqual(note, header + ["First thought.", "Second idea!", "Buy milk"]
                .map { marker + $0 + "\n" }.joined())
        }
        XCTAssertThrowsError(try MarkdownNote.render("  \n", tasks: true, date: epoch))
    }

    func testTwoExportsInOneSecondPreserveBothFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let date = Date()
        let first = try VaultFolder.write("- First\n", to: folder, date: date)
        let second = try VaultFolder.write("- Second\n", to: folder, date: date)
        XCTAssertNotEqual(first, second)
        for (name, expected) in [(first, "- First\n"), (second, "- Second\n")] {
            XCTAssertTrue(name.hasSuffix(".md"))
            XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8), expected)
        }
    }

    @MainActor
    func testFreeLimitAndDraftSurviveRelaunch() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let access = ProAccess(defaults: defaults)
        for remaining in (1...5).reversed() {
            XCTAssertEqual(access.remaining, remaining)
            XCTAssertTrue(access.canSave)
            access.recordFreeSave()
        }
        XCTAssertFalse(ProAccess(defaults: defaults).canSave)
        let capture = VoiceCapture(defaults: defaults)
        capture.text = "Keep my draft"
        XCTAssertEqual(VoiceCapture(defaults: defaults).text, "Keep my draft")
        capture.text = ""
        XCTAssertEqual(VoiceCapture(defaults: defaults).text, "")
    }

    @MainActor
    func testStoreProductsPurchaseAndRevocation() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "VaultMemo", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }
        // On a fresh simulator StoreKit can still be switching to the local catalog.
        let deadline = ContinuousClock.now + .seconds(10)
        var products = try await Product.products(for: ProAccess.products)
        while products.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(200))
            products = try await Product.products(for: ProAccess.products)
        }
        XCTAssertEqual(products.count, 2)
        let monthly = try XCTUnwrap(products.first { $0.id == ProAccess.monthly })
        let annual = try XCTUnwrap(products.first { $0.id == ProAccess.annual })
        XCTAssertEqual(monthly.price, Decimal(string: "5.99"))
        XCTAssertEqual(annual.price, Decimal(string: "39.99"))
        XCTAssertEqual(PlanComparisonStyle.annualSavingsPercent(monthly: monthly.price, annual: annual.price), 44)
        XCTAssertNil(PlanComparisonStyle.annualSavingsPercent(monthly: monthly.price, annual: monthly.price * 12))
        XCTAssertEqual(monthly.subscription?.subscriptionPeriod.unit, .month)
        XCTAssertEqual(annual.subscription?.subscriptionPeriod.unit, .year)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let access = ProAccess(defaults: defaults)
        for _ in 0..<5 { access.recordFreeSave() }
        let purchased = expectation(description: "StoreKit delivers the purchase to the app")
        let purchaseObservation = access.$isPro.first(where: { $0 }).sink { _ in purchased.fulfill() }
        defer { purchaseObservation.cancel() }
        let transaction = try await session.buyProduct(identifier: monthly.id)
        await fulfillment(of: [purchased], timeout: 10)
        XCTAssertTrue(access.canSave)
        let relaunched = ProAccess(defaults: defaults)
        await relaunched.refresh()
        XCTAssertTrue(relaunched.isPro)
        let revoked = expectation(description: "StoreKit delivers the refund to the app")
        let observation = access.$isPro.first(where: { !$0 }).sink { _ in revoked.fulfill() }
        defer { observation.cancel() }
        try session.refundTransaction(identifier: UInt(transaction.id))
        await fulfillment(of: [revoked], timeout: 10)
        XCTAssertFalse(access.canSave)
    }
}
