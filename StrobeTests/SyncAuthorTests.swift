import CloudKit
import Foundation
import Testing
@testable import Strobe

/// A book's author in sync: sending a change, taking one in, both devices
/// changing it, a copy folding into the book that stays, records and
/// ledgers from before authors synced, and the catch-up.
struct SyncAuthorTests {

    private let t0 = Date(timeIntervalSince1970: 1_788_220_800) // 2026-09-01 00:00 UTC

    // IDs in a known order: a < b < c < d < e < f.
    private let a = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    private let b = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
    private let c = UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!
    private let d = UUID(uuidString: "00000000-0000-0000-0000-00000000000D")!
    private let e = UUID(uuidString: "00000000-0000-0000-0000-00000000000E")!
    private let f = UUID(uuidString: "00000000-0000-0000-0000-00000000000F")!

    private var book: CloudRecordKey { CloudRecordKey(.book, a) }

    private var position: ReadingPosition {
        ReadingPosition(currentWordIndex: 0, furthestWordIndex: 0, wordsPerMinute: 300, lastReadDate: nil)
    }

    /// An entry for a book in iCloud whose author there is `syncedAuthor`:
    /// nil for an entry from a build before authors synced.
    private func entry(syncedAuthor: String?, origin: CloudSyncLedger.Entry.Origin? = .importedHere) -> CloudSyncLedger.Entry {
        CloudSyncLedger.Entry(
            hasLocalDocument: true,
            bookSystemFields: Data([1]),
            stateSystemFields: Data([1]),
            syncedTitle: "Book",
            syncedState: StampedReadingPosition(position: position, modifiedAt: t0),
            contentHash: "hash",
            origin: origin,
            bookCreatedAt: t0,
            syncedCover: SyncedCover.noCover,
            syncedAuthor: syncedAuthor
        )
    }

    /// A ledger past its first full fetch, with `a` in iCloud.
    private func makeLedger(syncedAuthor: String?) -> CloudSyncLedger {
        var ledger = CloudSyncLedger()
        ledger.hasFetchedEverything = true
        ledger.entries[a.uuidString] = entry(syncedAuthor: syncedAuthor)
        return ledger
    }

    private func document(_ id: UUID? = nil, author: String?, added: Date? = nil) -> LocalDocumentSnapshot {
        LocalDocumentSnapshot(id: id ?? a, title: "Book", position: position, dateAdded: added ?? t0, author: author)
    }

    private func bookFields(author: String?) -> BookRecordFields {
        BookRecordFields(
            title: "Book",
            fileName: "book.epub",
            dateAdded: t0,
            wordCount: 3,
            chapters: [],
            contentHash: "hash",
            author: author
        )
    }

    // MARK: - Sending

    @Test func changedAuthorQueuesABookSave() {
        var ledger = makeLedger(syncedAuthor: "Old Name")
        let plan = ledger.reconcile([document(author: "New Name")], now: t0)
        #expect(plan.saves == [book])
        #expect(ledger.authorChanged(a, author: "New Name"))
    }

    @Test func addedAndRemovedAuthorsQueueBookSaves() {
        var added = makeLedger(syncedAuthor: SyncedAuthor.noAuthor)
        #expect(added.reconcile([document(author: "Jane Doe")], now: t0).saves == [book])

        var removed = makeLedger(syncedAuthor: "Jane Doe")
        #expect(removed.reconcile([document(author: nil)], now: t0).saves == [book])
    }

    @Test func unchangedAuthorQueuesNothing() {
        var ledger = makeLedger(syncedAuthor: "Jane Doe")
        #expect(ledger.reconcile([document(author: "Jane Doe")], now: t0) == ReconcilePlan())

        var without = makeLedger(syncedAuthor: SyncedAuthor.noAuthor)
        #expect(without.reconcile([document(author: nil)], now: t0) == ReconcilePlan())
    }

    /// An entry from a build before authors synced counts as no author in
    /// iCloud: a library without authors sends nothing on its first launch,
    /// and nothing is uploaded again.
    @Test func olderEntryCountsAsNoAuthor() {
        var ledger = makeLedger(syncedAuthor: nil)
        #expect(!ledger.authorChanged(a, author: "Jane Doe"))
        #expect(ledger.reconcile([document(author: nil)], now: t0) == ReconcilePlan())
        #expect(ledger.entry(for: a)?.syncedAuthor == SyncedAuthor.noAuthor)

        // One set here since is sent, as an update to the book in iCloud.
        var edited = makeLedger(syncedAuthor: nil)
        let plan = edited.reconcile([document(author: "Jane Doe")], now: t0)
        #expect(plan.saves == [book])
        #expect(edited.isInICloud(a))
        #expect(plan.deletes.isEmpty && plan.removals.isEmpty)
    }

    @Test func confirmedAuthorStopsTheSave() {
        var ledger = makeLedger(syncedAuthor: "Old Name")
        _ = ledger.reconcile([document(author: "New Name")], now: t0)
        // A save that didn't carry the author (a rename sent meanwhile)
        // changes nothing.
        ledger.confirmSaved(book, systemFields: Data([2]), title: "Book", state: nil)
        #expect(ledger.authorChanged(a, author: "New Name"))
        ledger.confirmSaved(book, systemFields: Data([3]), title: "Book", state: nil, author: "New Name")
        #expect(ledger.reconcile([document(author: "New Name")], now: t0) == ReconcilePlan())
    }

    @Test func aRecordICloudNoLongerHasForgetsItsAuthor() {
        var ledger = makeLedger(syncedAuthor: "Jane Doe")
        ledger.forgetServerRecord(book)
        #expect(ledger.entry(for: a)?.syncedAuthor == nil)
    }

    // MARK: - Records

    @Test func authorRoundTripsThroughARecord() {
        for author in ["Jane Doe", "طه حسين", SyncedAuthor.noAuthor, nil] {
            let record = CKRecord(recordType: CloudSyncSchema.RecordType.book, recordID: book.recordID)
            let fields = bookFields(author: author)
            fields.write(to: record)
            #expect(BookRecordFields(record: record) == fields)
            #expect(BookRecordFields.author(in: record) == author)
        }
    }

    @Test func anUpdateSendsOnlyItsKeys() throws {
        let server = CKRecord(recordType: CloudSyncSchema.RecordType.book, recordID: book.recordID)
        bookFields(author: "Old Name").write(to: server)
        let record = try #require(CloudRecordArchive.record(fromSystemFields: CloudRecordArchive.systemFields(of: server)))
        record.encryptedValues[CloudSyncSchema.BookField.title] = "Book"
        BookRecordFields.writeAuthor(nil, to: record)
        #expect(BookRecordFields.author(in: record) == SyncedAuthor.noAuthor)
        let sent: Set<String> = [CloudSyncSchema.BookField.title, CloudSyncSchema.BookField.author]
        #expect(Set(record.changedKeys()).isSubset(of: sent))

        BookRecordFields.writeAuthor("New Name", to: record)
        #expect(BookRecordFields.author(in: record) == "New Name")
    }

    @Test func syncedAuthorStandsForTheDocuments() {
        #expect(SyncedAuthor.of(nil) == SyncedAuthor.noAuthor)
        #expect(SyncedAuthor.of("Jane Doe") == "Jane Doe")
        #expect(SyncedAuthor.documentAuthor(SyncedAuthor.noAuthor) == nil)
        #expect(SyncedAuthor.documentAuthor("Jane Doe") == "Jane Doe")
    }

    @Test func schemaSeedSetsTheAuthor() throws {
        #expect(CloudSyncSchema.BookField.all.contains(CloudSyncSchema.BookField.author))
        let directory = FileManager.default.temporaryDirectory.appending(path: "SyncAuthorTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let records = try CloudSchemaSeed.records(assetDirectory: directory)
        let seed = try #require(records.first { $0.recordType == CloudSyncSchema.RecordType.book })
        #expect(BookRecordFields(record: seed)?.author == "Strobe")
    }

    // MARK: - Taking changes in

    @Test func authorChangedElsewhereIsTaken() {
        var ledger = makeLedger(syncedAuthor: "Old Name")
        #expect(ledger.receiveAuthor("New Name", for: a, localAuthor: "Old Name") == true)
        #expect(ledger.entry(for: a)?.syncedAuthor == "New Name")
        // Once the document shows it, nothing goes back.
        #expect(ledger.reconcile([document(author: "New Name")], now: t0) == ReconcilePlan())
    }

    @Test func authorRemovedElsewhereIsTaken() {
        var ledger = makeLedger(syncedAuthor: "Jane Doe")
        #expect(ledger.receiveAuthor(SyncedAuthor.noAuthor, for: a, localAuthor: "Jane Doe") == true)
        #expect(ledger.reconcile([document(author: nil)], now: t0) == ReconcilePlan())
    }

    /// Both devices changed it: the one made here and not yet sent wins,
    /// and is sent over iCloud's.
    @Test func authorChangedHereWinsOverAnOlderOneFromICloud() {
        var ledger = makeLedger(syncedAuthor: "Old Name")
        #expect(ledger.receiveAuthor("Their Name", for: a, localAuthor: "My Name") == false)
        #expect(ledger.entry(for: a)?.syncedAuthor == "Their Name")
        #expect(ledger.reconcile([document(author: "My Name")], now: t0).saves == [book])
    }

    @Test func aRecordThatDoesntSayChangesNothing() {
        var ledger = makeLedger(syncedAuthor: "Jane Doe")
        #expect(ledger.receiveAuthor(nil, for: a, localAuthor: "Jane Doe") == false)
        #expect(ledger.receiveAuthor(nil, for: a, localAuthor: nil) == false)
        #expect(ledger.entry(for: a)?.syncedAuthor == "Jane Doe")
    }

    @Test func theSameAuthorIsRecorded() {
        var ledger = makeLedger(syncedAuthor: nil)
        #expect(ledger.receiveAuthor("Jane Doe", for: a, localAuthor: "Jane Doe") == false)
        #expect(ledger.entry(for: a)?.syncedAuthor == "Jane Doe")
    }

    /// With nothing remembered (a ledger that started over), nothing here
    /// counts as changed, so iCloud's is taken.
    @Test func withNothingRememberedICloudsAuthorIsTaken() {
        var ledger = makeLedger(syncedAuthor: nil)
        #expect(ledger.takesAuthor("Jane Doe", for: a, localAuthor: nil))
        #expect(ledger.takesAuthor(SyncedAuthor.noAuthor, for: a, localAuthor: "Jane Doe"))
        #expect(!ledger.takesAuthor(nil, for: a, localAuthor: "Jane Doe"))
    }

    // MARK: - Copies

    /// A copy never uploaded, folding into the same book from iCloud,
    /// hands its author to that book when it has none, and the book sends
    /// it as an update.
    @Test func aMergedCopyHandsItsAuthorToTheBookThatStays() {
        var ledger = CloudSyncLedger()
        ledger.hasFetchedEverything = true
        ledger.entries[b.uuidString] = entry(syncedAuthor: nil, origin: .fromICloud)
        ledger.markMerged(a, into: b)
        let plan = ledger.reconcile([document(a, author: "Jane Doe"), document(b, author: nil)], now: t0)
        #expect(plan.removals == [a])
        #expect(plan.authorHandoffs == [b: a])
        #expect(plan.saves.contains(CloudRecordKey(.book, b)))
        #expect(!plan.saves.contains(CloudRecordKey(.book, a)))

        // A book with its own author keeps it.
        var keeps = CloudSyncLedger()
        keeps.hasFetchedEverything = true
        keeps.entries[b.uuidString] = entry(syncedAuthor: "Other Name", origin: .fromICloud)
        keeps.markMerged(a, into: b)
        let kept = keeps.reconcile([document(a, author: "Jane Doe"), document(b, author: "Other Name")], now: t0)
        #expect(kept.removals == [a])
        #expect(kept.authorHandoffs.isEmpty)
        #expect(!kept.saves.contains(CloudRecordKey(.book, b)))
    }

    /// Identical copies imported on two devices merge whatever their
    /// authors: one imported by a build that didn't keep authors, or edited
    /// since, is still the same book.
    @Test func duplicatesMergeWhateverTheirAuthors() {
        var ledger = CloudSyncLedger()
        ledger.hasFetchedEverything = true
        var mine = entry(syncedAuthor: "Herman Melville", origin: .importedHere)
        mine.bookCreatedAt = t0.addingTimeInterval(600)
        var theirs = entry(syncedAuthor: SyncedAuthor.noAuthor, origin: .fromICloud)
        theirs.bookCreatedAt = t0.addingTimeInterval(660)
        ledger.entries[a.uuidString] = mine
        ledger.entries[b.uuidString] = theirs
        let plan = ledger.reconcile([
            document(a, author: "Herman Melville", added: t0),
            document(b, author: nil, added: t0.addingTimeInterval(60)),
        ], now: t0.addingTimeInterval(1200))
        #expect(plan.removals == [b])
    }

    // MARK: - Catching up after an older build

    @Test func olderLedgerNeedsTheAuthorCatchUpOnce() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "SyncAuthorTests-\(UUID().uuidString)/Ledger.plist")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        // As saved by a build before authors synced: no flag.
        try makeLedger(syncedAuthor: nil).save(to: url)
        var loaded = CloudSyncLedger.load(from: url)
        #expect(loaded.hasFetchedAuthors == nil)
        #expect(loaded.entry(for: a)?.syncedAuthor == nil)
        #expect(loaded.needsAuthorCatchUp)

        loaded.hasFetchedAuthors = true
        try loaded.save(to: url)
        #expect(!CloudSyncLedger.load(from: url).needsAuthorCatchUp)

        // Not before a full fetch.
        var unfetched = CloudSyncLedger()
        #expect(!unfetched.needsAuthorCatchUp)
        unfetched.hasFetchedEverything = true
        #expect(unfetched.needsAuthorCatchUp)
        #expect(loaded.startingOver().hasFetchedAuthors == nil)
    }

    @Test func catchUpReadsOnlyBookAuthors() throws {
        let record = CKRecord(recordType: CloudSyncSchema.RecordType.book, recordID: book.recordID)
        BookRecordFields.writeAuthor("Jane Doe", to: record)
        let fetched = try #require(SyncedAuthor.fetched(from: record))
        #expect(fetched.documentID == a)
        #expect(fetched.author == "Jane Doe")

        let removed = CKRecord(recordType: CloudSyncSchema.RecordType.book, recordID: book.recordID)
        BookRecordFields.writeAuthor(nil, to: removed)
        #expect(SyncedAuthor.fetched(from: removed)?.author == SyncedAuthor.noAuthor)

        // A record that doesn't say, and records that aren't books.
        let silent = CKRecord(recordType: CloudSyncSchema.RecordType.book, recordID: book.recordID)
        bookFields(author: nil).write(to: silent)
        #expect(SyncedAuthor.fetched(from: silent) == nil)
        let state = CKRecord(recordType: CloudSyncSchema.RecordType.readingState, recordID: CloudRecordKey(.state, a).recordID)
        state.encryptedValues[CloudSyncSchema.BookField.author] = "Jane Doe"
        #expect(SyncedAuthor.fetched(from: state) == nil)
    }

    /// The catch-up takes authors in as a fetched change does: one changed
    /// here and waiting wins, the same one is recorded, and books not here,
    /// leaving, not in iCloud, or being deleted are passed over.
    @Test func catchUpTakesAuthorsInLikeAFetchedChange() {
        var ledger = makeLedger(syncedAuthor: SyncedAuthor.noAuthor)
        // b: in iCloud with an author changed here, waiting to be sent.
        ledger.entries[b.uuidString] = entry(syncedAuthor: SyncedAuthor.noAuthor)
        // c: leaving.
        var leaving = entry(syncedAuthor: SyncedAuthor.noAuthor)
        leaving.removal = .mergedInto(a)
        ledger.entries[c.uuidString] = leaving
        // d: not in iCloud yet.
        var unsent = entry(syncedAuthor: nil)
        unsent.bookSystemFields = nil
        ledger.entries[d.uuidString] = unsent
        // e: deleted here, the deletion on its way.
        ledger.entries[e.uuidString] = entry(syncedAuthor: SyncedAuthor.noAuthor)
        ledger.pendingDeletes.insert(e.uuidString)
        // f: no entry and no document here.

        let fetched = [a: "Jane Doe", b: "Their Name", c: "X Y", d: "X Y", e: "X Y", f: "X Y"]
        let local = [
            a: SyncedAuthor.noAuthor, b: "My Name", c: SyncedAuthor.noAuthor,
            d: SyncedAuthor.noAuthor, e: SyncedAuthor.noAuthor,
        ]
        let toTake = ledger.receiveCaughtUpAuthors(fetched, localAuthors: local)
        #expect(toTake == [a: "Jane Doe"])
        #expect(ledger.entry(for: a)?.syncedAuthor == "Jane Doe")
        // Recorded as iCloud's, so the change here is sent over it.
        #expect(ledger.entry(for: b)?.syncedAuthor == "Their Name")
        #expect(ledger.authorChanged(b, author: "My Name"))
        #expect(ledger.entry(for: c)?.syncedAuthor == SyncedAuthor.noAuthor)
        #expect(ledger.entry(for: d)?.syncedAuthor == nil)
        #expect(ledger.entry(for: f) == nil)
    }
}
