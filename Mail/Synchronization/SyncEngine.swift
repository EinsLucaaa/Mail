import Foundation
import OSLog
import SwiftMail
public struct SyncResult: Sendable {
    public var inserted: [MailMessage] = []
    public var errors: [String] = []
    public init() {}
}
public actor SyncEngine {
    public typealias TransportFactory = @Sendable (Account) -> any MailTransport
    private let repository: MailRepository
    private let factory: TransportFactory
    private var active: Set<String> = []
    private var idleTasks: [String: Task<Void, Never>] = [:]
    private let logger = Logger(subsystem: "local.Mail", category: "Synchronization")
    public init(repository: MailRepository, factory: @escaping TransportFactory = { IMAPTransport(account: $0) }) { self.repository = repository; self.factory = factory }
    public func synchronize(account: Account, progress: @escaping @Sendable () async -> Void = {}) async -> SyncResult {
        guard active.insert(account.id).inserted else { return SyncResult() }
        defer { active.remove(account.id) }
        let transport = factory(account); var result = SyncResult()
        do {
            try await transport.connect()
            let folders = try await transport.folders(); try await repository.saveFolders(folders)
            try await repository.recoverMissingSentCopies(account: account)
            for operation in try await repository.pending(accountID: account.id) where !operation.blocked {
                guard let folder = folders.first(where: { $0.id == operation.folderID }) else {
                    try await repository.fail(operation, error: "The source folder no longer exists.", blocked: true); continue
                }
                do { try await transport.apply(operation: operation, folder: folder); try await repository.acknowledge(operation) }
                catch {
                    let moving: Bool = switch try operation.action { case .move, .delete: true; default: false }
                    let blocked = moving || (error as? MailError) != nil
                    try await repository.fail(operation, error: error.localizedDescription, blocked: blocked)
                    result.errors.append(error.localizedDescription)
                    if !blocked { break }
                }
            }
            for copy in try await repository.sentCopies(accountID: account.id) where !copy.blocked {
                do {
                    guard let folder = folders.first(where: { $0.role == .sent }) else { throw MailError.missingFolder }
                    try await transport.saveSentCopy(draft: copy.draft, folder: folder)
                    try await repository.finishSentCopy(copy.id)
                } catch {
                    // APPEND may have completed before disconnection. Retry requires explicit review.
                    try await repository.failSentCopy(copy.id, error: error.localizedDescription, blocked: true)
                    result.errors.append("Sent copy: " + error.localizedDescription)
                }
            }
            // Newest first for fast first launch, complete headers in bounded batches.
            for folder in folders.sorted(by: { $0.role == .inbox && $1.role != .inbox }) {
                try Task.checkCancellation()
                do {
                    let snapshot = try await transport.snapshot(folder: folder)
                    try await repository.setValidity(folderID: folder.id, validity: snapshot.validity)
                    let cached = try await repository.cachedUIDs(folderID: folder.id)
                    let missing = snapshot.flags.keys.filter { !cached.contains($0) }.sorted(by: >)
                    for start in stride(from: 0, to: missing.count, by: 50) {
                        try Task.checkCancellation()
                        let batch = Array(missing[start..<min(start + 50, missing.count)])
                        let messages = try await transport.headers(folder: folder, uids: batch, validity: snapshot.validity)
                        try await repository.upsert(messages)
                        if folder.role == .inbox && !cached.isEmpty { result.inserted.append(contentsOf: messages.filter { !$0.isRead }) }
                        await progress()
                    }
                    try await repository.reconcile(folderID: folder.id, serverFlags: snapshot.flags)
                    // Cache recent text/HTML for offline reading; attachments remain on demand.
                    let recent = try await repository.messages(scope: .folder(folder.id), limit: 30)
                    for message in recent where try await repository.body(message.id) == nil {
                        try Task.checkCancellation()
                        let body = try await transport.body(message: message, folder: folder)
                        try await repository.saveBody(body, id: message.id)
                    }
                    await progress()
                } catch is CancellationError { throw CancellationError() }
                catch { result.errors.append("\(folder.displayName): \(error.localizedDescription)") }
            }
        } catch is CancellationError { }
        catch { result.errors.append("\(account.email): \(error.localizedDescription)"); logger.error("Synchronization failed: \(error.localizedDescription, privacy: .private)") }
        await transport.disconnect(); return result
    }
    public func loadBody(message: MailMessage, folder: Folder, account: Account) async throws -> MessageBody {
        if let cached = try await repository.body(message.id) { return cached }
        let transport = factory(account)
        do {
            try await transport.connect(); let body = try await transport.body(message: message, folder: folder)
            try await repository.saveBody(body, id: message.id); await transport.disconnect(); return body
        } catch { await transport.disconnect(); throw error }
    }
    public func loadAttachment(message: MailMessage, folder: Folder, account: Account, attachmentID: String) async throws -> Data {
        if let cached = try await repository.body(message.id)?.attachments.first(where: { $0.id == attachmentID })?.data { return cached }
        let transport = factory(account)
        do {
            try await transport.connect()
            let data = try await transport.attachment(message: message, folder: folder, id: attachmentID)
            if var body = try await repository.body(message.id), let index = body.attachments.firstIndex(where: { $0.id == attachmentID }) {
                body.attachments[index].data = data; body.attachments[index].size = data.count; try await repository.saveBody(body, id: message.id)
            }
            await transport.disconnect(); return data
        } catch { await transport.disconnect(); throw error }
    }
    public func startIdle(account: Account, changed: @escaping @Sendable () async -> Void) {
        guard idleTasks[account.id] == nil else { return }
        idleTasks[account.id] = Task {
            let transport = IMAPTransport(account: account)
            do {
                try await transport.connect()
                if let session = try await transport.watchInbox() {
                    for await _ in session.events {
                        if Task.isCancelled { break }; await changed()
                    }
                    try? await session.done()
                }
            } catch { logger.debug("IDLE unavailable; periodic synchronization remains active") }
            await transport.disconnect()
            idleTasks[account.id] = nil
        }
    }
    public func stopIdle(accountID: String) { idleTasks.removeValue(forKey: accountID)?.cancel() }
}
