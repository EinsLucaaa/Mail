import Foundation
import GRDB

public actor MailRepository {
    private let pool: DatabasePool
    public init(path: String) throws {
        var configuration = Configuration(); configuration.foreignKeysEnabled = true
        pool = try DatabasePool(path: path, configuration: configuration)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
            CREATE TABLE accounts (id TEXT PRIMARY KEY, name TEXT NOT NULL, email TEXT NOT NULL, username TEXT NOT NULL, imapHost TEXT NOT NULL, imapPort INTEGER NOT NULL, imapSecurity TEXT NOT NULL, smtpHost TEXT NOT NULL, smtpPort INTEGER NOT NULL, smtpSecurity TEXT NOT NULL, authentication TEXT NOT NULL, notifications BOOLEAN NOT NULL);
            CREATE TABLE folders (id TEXT PRIMARY KEY, accountID TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, name TEXT NOT NULL, delimiter TEXT, role TEXT NOT NULL, uidValidity INTEGER NOT NULL DEFAULT 0, lastSync DOUBLE);
            CREATE INDEX folders_account ON folders(accountID, role);
            CREATE TABLE messages (id TEXT PRIMARY KEY, accountID TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, folderID TEXT NOT NULL REFERENCES folders(id) ON DELETE CASCADE, uid INTEGER NOT NULL, uidValidity INTEGER NOT NULL, sender TEXT NOT NULL, recipients TEXT NOT NULL, cc TEXT NOT NULL, replyTo TEXT NOT NULL, subject TEXT NOT NULL, timestamp DOUBLE NOT NULL, messageID TEXT NOT NULL, threadID TEXT NOT NULL, preview TEXT NOT NULL, isRead BOOLEAN NOT NULL, isStarred BOOLEAN NOT NULL, hasAttachments BOOLEAN NOT NULL, hidden BOOLEAN NOT NULL DEFAULT 0, snoozedUntil DOUBLE);
            CREATE UNIQUE INDEX messages_uid ON messages(folderID, uidValidity, uid);
            CREATE INDEX messages_folder_date ON messages(folderID, hidden, timestamp DESC);
            CREATE INDEX messages_unread ON messages(isRead, hidden, timestamp DESC);
            CREATE INDEX messages_thread ON messages(threadID, timestamp);
            CREATE TABLE bodies (messageID TEXT PRIMARY KEY REFERENCES messages(id) ON DELETE CASCADE, payload BLOB NOT NULL, text TEXT NOT NULL);
            CREATE TABLE operations (id TEXT PRIMARY KEY, messageID TEXT NOT NULL, accountID TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, folderID TEXT NOT NULL, uid INTEGER NOT NULL, uidValidity INTEGER NOT NULL, payload BLOB NOT NULL, created DOUBLE NOT NULL, error TEXT, blocked BOOLEAN NOT NULL DEFAULT 0);
            CREATE INDEX operations_queue ON operations(accountID, created);
            CREATE TABLE drafts (id TEXT PRIMARY KEY, accountID TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, payload BLOB NOT NULL, updated DOUBLE NOT NULL, status TEXT NOT NULL);
            CREATE TABLE signatures (id TEXT PRIMARY KEY, accountID TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, payload BLOB NOT NULL);
            CREATE VIRTUAL TABLE messageSearch USING fts5(id UNINDEXED, sender, recipients, subject, body, tokenize='unicode61 remove_diacritics 2');
            CREATE TRIGGER messages_search_insert AFTER INSERT ON messages BEGIN
                INSERT INTO messageSearch(id,sender,recipients,subject,body) VALUES(new.id,new.sender,new.recipients,new.subject,new.preview);
            END;
            CREATE TRIGGER messages_search_update AFTER UPDATE ON messages BEGIN
                DELETE FROM messageSearch WHERE id = old.id;
                INSERT INTO messageSearch(id,sender,recipients,subject,body) VALUES(new.id,new.sender,new.recipients,new.subject,coalesce((SELECT text FROM bodies WHERE messageID=new.id),new.preview));
            END;
            CREATE TRIGGER messages_search_delete AFTER DELETE ON messages BEGIN DELETE FROM messageSearch WHERE id = old.id; END;
            CREATE TRIGGER bodies_search_insert AFTER INSERT ON bodies BEGIN UPDATE messageSearch SET body=new.text WHERE id=new.messageID; END;
            CREATE TRIGGER bodies_search_update AFTER UPDATE ON bodies BEGIN UPDATE messageSearch SET body=new.text WHERE id=new.messageID; END;
            """)
        }
        migrator.registerMigration("v2_sent_copies") { db in
            try db.execute(sql: "ALTER TABLE accounts ADD COLUMN saveSentCopy BOOLEAN NOT NULL DEFAULT 1")
            try db.execute(sql: "CREATE TABLE sentCopies (id TEXT PRIMARY KEY, accountID TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, payload BLOB NOT NULL, error TEXT, blocked BOOLEAN NOT NULL DEFAULT 0)")
        }
        migrator.registerMigration("v3_ai_cache") { db in
            try db.execute(sql: """
            CREATE TABLE aiCache(messageID TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE, kind TEXT NOT NULL, hash TEXT NOT NULL, payload BLOB NOT NULL, requiresReply BOOLEAN NOT NULL DEFAULT 0, category TEXT, PRIMARY KEY(messageID,kind));
            CREATE INDEX ai_reply ON aiCache(kind, requiresReply);
            CREATE TRIGGER ai_header_change AFTER UPDATE ON messages WHEN old.sender!=new.sender OR old.recipients!=new.recipients OR old.cc!=new.cc OR old.subject!=new.subject OR old.timestamp!=new.timestamp BEGIN DELETE FROM aiCache WHERE messageID=new.id; END;
            CREATE TRIGGER ai_body_change AFTER UPDATE ON bodies WHEN old.payload!=new.payload BEGIN DELETE FROM aiCache WHERE messageID=new.messageID; END;
            CREATE TRIGGER ai_body_delete AFTER DELETE ON bodies BEGIN DELETE FROM aiCache WHERE messageID=old.messageID; END;
            """)
        }
        migrator.registerMigration("v4_confirmed_sent_copies") { db in
            try db.execute(sql: "CREATE TABLE confirmedSentCopies (id TEXT PRIMARY KEY REFERENCES drafts(id) ON DELETE CASCADE)")
        }
        try migrator.migrate(pool)
        // The process may have died after DATA was transmitted. Never automatically resend.
        try pool.write { db in try db.execute(sql: "UPDATE drafts SET status='uncertain' WHERE status='sending'") }
    }
    public func aiCache(messageID: String, kind: String, hash: String) async throws -> Data? {
        try await pool.read { db in try Data.fetchOne(db, sql: "SELECT payload FROM aiCache WHERE messageID=? AND kind=? AND hash=?", arguments: [messageID, kind, hash]) }
    }
    public func saveAICache(messageID: String, kind: String, hash: String, payload: Data, expectedContentHash: String, requiresReply: Bool = false, category: String? = nil) async throws {
        try await pool.write { db in
            guard let message = try MailMessage.fetchOne(db, key: messageID),
                  let bodyData = try Data.fetchOne(db, sql: "SELECT payload FROM bodies WHERE messageID=?", arguments: [messageID]) else { throw AIError.notCached }
            let body = try JSONDecoder().decode(MessageBody.self, from: bodyData)
            guard AIEmailContext(message: message, body: body).hash == expectedContentHash else { throw AIError.sourceChanged }
            try db.execute(sql: "INSERT INTO aiCache(messageID,kind,hash,payload,requiresReply,category) VALUES(?,?,?,?,?,?) ON CONFLICT(messageID,kind) DO UPDATE SET hash=excluded.hash,payload=excluded.payload,requiresReply=excluded.requiresReply,category=excluded.category", arguments: [messageID,kind,hash,payload,requiresReply,category])
        }
    }
    public func clearAICache() async throws { try await pool.write { db in try db.execute(sql: "DELETE FROM aiCache") } }
    public func accounts() async throws -> [Account] { try await pool.read { db in try Account.fetchAll(db, sql: "SELECT * FROM accounts ORDER BY name") } }
    public func saveAccount(_ account: Account) async throws { try account.validate(); try await pool.write { db in try account.save(db) } }
    public func removeAccount(_ id: String) async throws { try await pool.write { db in _ = try Account.deleteOne(db, key: id) } }
    public func folders() async throws -> [Folder] { try await pool.read { db in try Folder.fetchAll(db, sql: "SELECT * FROM folders ORDER BY accountID, name COLLATE NOCASE") } }
    public func saveFolders(_ folders: [Folder]) async throws {
        try await pool.write { db in
            for var folder in folders {
                if let old = try Folder.fetchOne(db, key: folder.id) { folder.uidValidity = old.uidValidity; folder.lastSync = old.lastSync }
                try folder.save(db)
            }
        }
    }
    public func setValidity(folderID: String, validity: Int64) async throws {
        try await pool.write { db in
            let old = try Folder.fetchOne(db, key: folderID)
            if let old, old.uidValidity != 0 && old.uidValidity != validity {
                try db.execute(sql: "UPDATE operations SET blocked=1, error=? WHERE folderID=?", arguments: [MailError.staleUID.localizedDescription, folderID])
                try db.execute(sql: "DELETE FROM messages WHERE folderID=?", arguments: [folderID])
            }
            try db.execute(sql: "UPDATE folders SET uidValidity=? WHERE id=?", arguments: [validity, folderID])
        }
    }
    public func cachedUIDs(folderID: String) async throws -> Set<Int64> {
        try await pool.read { db in Set(try Int64.fetchAll(db, sql: "SELECT uid FROM messages WHERE folderID=?", arguments: [folderID])) }
    }
    public func upsert(_ messages: [MailMessage]) async throws {
        try await pool.write { db in
            for var message in messages {
                if let existing = try MailMessage.fetchOne(db, key: message.id) {
                    message.preview = existing.preview; message.hidden = existing.hidden; message.snoozedUntil = existing.snoozedUntil
                    let pending = try PendingOperation.fetchAll(db, sql: "SELECT * FROM operations WHERE messageID=? ORDER BY created", arguments: [message.id])
                    for operation in pending {
                        switch try operation.action {
                        case .read(let value): message.isRead = value
                        case .star(let value): message.isStarred = value
                        default: break
                        }
                    }
                }
                try message.save(db)
            }
        }
    }
    public func reconcile(folderID: String, serverFlags: [Int64: (Bool, Bool)]) async throws {
        try await pool.write { db in
            let cached = try MailMessage.fetchAll(db, sql: "SELECT * FROM messages WHERE folderID=?", arguments: [folderID])
            for var message in cached {
                guard let flags = serverFlags[message.uid] else {
                    let count = try Int.fetchOne(db, sql: "SELECT count(*) FROM operations WHERE messageID=?", arguments: [message.id]) ?? 0
                    if count > 0 { try db.execute(sql: "UPDATE operations SET blocked=1,error=? WHERE messageID=?", arguments: ["The server removed this message. The queued operation was preserved.", message.id]) }
                    else { _ = try message.delete(db) }
                    continue
                }
                let pending = try PendingOperation.fetchAll(db, sql: "SELECT * FROM operations WHERE messageID=? ORDER BY created", arguments: [message.id])
                message.isRead = flags.0; message.isStarred = flags.1
                for operation in pending {
                    switch try operation.action {
                    case .read(let value): message.isRead = value
                    case .star(let value): message.isStarred = value
                    default: break
                    }
                }
                try message.update(db)
            }
            try db.execute(sql: "UPDATE folders SET lastSync=? WHERE id=?", arguments: [Date().timeIntervalSince1970, folderID])
        }
    }
    public func messages(scope: MailScope, search: String = "", limit: Int = 100, offset: Int = 0, oldestFirst: Bool = false, unreadOnly: Bool = false, allowedAccounts: Set<String>? = nil) async throws -> [MailMessage] {
        let query = SearchQuery(search)
        return try await pool.read { db in
            var predicates = ["m.hidden=0"]; var args: [DatabaseValue] = []
            func add(_ sql: String, _ value: some DatabaseValueConvertible) { predicates.append(sql); args.append(value.databaseValue) }
            if let allowedAccounts {
                guard !allowedAccounts.isEmpty else { return [] }
                let accounts = allowedAccounts.sorted()
                predicates.append("m.accountID IN (" + accounts.map { _ in "?" }.joined(separator: ",") + ")")
                args.append(contentsOf: accounts.map(\.databaseValue))
            }
            if search.isEmpty {
                switch scope {
                case .allInboxes: predicates.append("f.role='inbox'")
                case .unread: predicates.append("m.isRead=0")
                case .starred: predicates.append("m.isStarred=1")
                case .snoozed: predicates.append("m.snoozedUntil IS NOT NULL")
                case .role(let role): add("f.role=?", role.rawValue)
                case .folder(let id): add("m.folderID=?", id)
                case .account(let id): add("m.accountID=?", id)
                }
                if scope != .snoozed { predicates.append("(m.snoozedUntil IS NULL OR m.snoozedUntil <= strftime('%s','now'))") }
            }
            if unreadOnly { predicates.append("m.isRead=0") }
            for (key, value) in query.filters {
                let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
                switch key {
                case "from": add("m.sender LIKE ? ESCAPE '\\'", "%\(escaped)%")
                case "to": add("(m.recipients || ' ' || m.cc) LIKE ? ESCAPE '\\'", "%\(escaped)%")
                case "subject": add("m.subject LIKE ? ESCAPE '\\'", "%\(escaped)%")
                case "account": add("(a.email || ' ' || a.name) LIKE ? ESCAPE '\\'", "%\(escaped)%")
                case "after": if let date = SearchQuery.date(value) { add("m.timestamp>=?", date) }
                case "before": if let date = SearchQuery.date(value) { add("m.timestamp<?", date) }
                case "has":
                    if value == "attachment" { predicates.append("m.hasAttachments=1") }
                    if value == "pdf" { predicates.append("EXISTS (SELECT 1 FROM bodies b, json_each(CAST(b.payload AS TEXT),'$.attachments') item WHERE b.messageID=m.id AND (lower(json_extract(item.value,'$.mimeType'))='application/pdf' OR lower(json_extract(item.value,'$.filename')) LIKE '%.pdf'))") }
                case "is:unread": predicates.append("m.isRead=0")
                case "is:starred": predicates.append("m.isStarred=1")
                case "is:needsreply": predicates.append("EXISTS (SELECT 1 FROM aiCache c WHERE c.messageID=m.id AND c.kind='analysis.v1' AND c.requiresReply=1)")
                default: break
                }
            }
            if !query.ftsExpression.isEmpty { add("m.id IN (SELECT id FROM messageSearch WHERE messageSearch MATCH ?)", query.ftsExpression) }
            args.append(limit.databaseValue); args.append(offset.databaseValue)
            let order = oldestFirst ? "ASC" : "DESC"
            return try MailMessage.fetchAll(db, sql: "SELECT m.* FROM messages m JOIN folders f ON f.id=m.folderID JOIN accounts a ON a.id=m.accountID WHERE \(predicates.joined(separator: " AND ")) ORDER BY m.timestamp \(order),m.id LIMIT ? OFFSET ?", arguments: StatementArguments(args))
        }
    }
    public func message(_ id: String) async throws -> MailMessage? { try await pool.read { db in try MailMessage.fetchOne(db, key: id) } }
    public func conversation(_ threadID: String) async throws -> [MailMessage] {
        guard !threadID.isEmpty else { return [] }
        return try await pool.read { db in try MailMessage.fetchAll(db, sql: "SELECT * FROM messages WHERE threadID=? AND hidden=0 ORDER BY timestamp LIMIT 100", arguments: [threadID]) }
    }
    public func unreadCounts() async throws -> [String: Int] {
        try await pool.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT folderID,count(*) AS count FROM messages WHERE isRead=0 AND hidden=0 GROUP BY folderID")
            return Dictionary(uniqueKeysWithValues: rows.map { ($0["folderID"] as String, $0["count"] as Int) })
        }
    }
    public func body(_ id: String) async throws -> MessageBody? {
        try await pool.read { db in
            guard let data = try Data.fetchOne(db, sql: "SELECT payload FROM bodies WHERE messageID=?", arguments: [id]) else { return nil }
            return try JSONDecoder().decode(MessageBody.self, from: data)
        }
    }
    public func saveBody(_ body: MessageBody, id: String) async throws {
        let data = try JSONEncoder().encode(body)
        try await pool.write { db in
            try db.execute(sql: "INSERT INTO bodies(messageID,payload,text) VALUES(?,?,?) ON CONFLICT(messageID) DO UPDATE SET payload=excluded.payload,text=excluded.text", arguments: [id, data, body.text])
            let preview = String(body.text.replacingOccurrences(of: "\n", with: " ").prefix(240))
            try db.execute(sql: "UPDATE messages SET preview=? WHERE id=?", arguments: [preview, id])
        }
    }
    public func enqueue(ids: [String], action: MessageAction) async throws {
        try await pool.write { db in
            for id in ids {
                guard var message = try MailMessage.fetchOne(db, key: id) else { continue }
                switch action {
                case .read(let value): message.isRead = value
                case .star(let value): message.isStarred = value
                case .move, .delete: message.hidden = true
                case .snooze(let date): message.snoozedUntil = date
                }
                try message.update(db)
                if case .snooze = action { continue }
                let operation = try PendingOperation(message: message, action: action); try operation.insert(db)
            }
        }
    }
    public func pending(accountID: String? = nil) async throws -> [PendingOperation] {
        try await pool.read { db in
            if let accountID { return try PendingOperation.fetchAll(db, sql: "SELECT * FROM operations WHERE accountID=? ORDER BY created,rowid", arguments: [accountID]) }
            return try PendingOperation.fetchAll(db, sql: "SELECT * FROM operations ORDER BY created,rowid")
        }
    }
    public func acknowledge(_ operation: PendingOperation) async throws {
        let action = try operation.action
        try await pool.write { db in
            _ = try PendingOperation.deleteOne(db, key: operation.id)
            switch action { case .move, .delete: _ = try MailMessage.deleteOne(db, key: operation.messageID); default: break }
        }
    }
    public func fail(_ operation: PendingOperation, error: String, blocked: Bool) async throws {
        try await pool.write { db in try db.execute(sql: "UPDATE operations SET error=?,blocked=? WHERE id=?", arguments: [error, blocked, operation.id]) }
    }
    public func retryOperation(_ id: String) async throws { try await pool.write { db in try db.execute(sql: "UPDATE operations SET blocked=0,error=NULL WHERE id=?", arguments: [id]) } }
    public func cancelOperation(_ id: String) async throws {
        try await pool.write { db in
            if let op = try PendingOperation.fetchOne(db, key: id) {
                try db.execute(sql: "UPDATE messages SET hidden=0 WHERE id=?", arguments: [op.messageID]); _ = try op.delete(db)
            }
        }
    }
    public func saveDraft(_ draft: Draft) async throws {
        let data = try JSONEncoder().encode(draft)
        try await pool.write { db in try db.execute(sql: "INSERT INTO drafts(id,accountID,payload,updated,status) VALUES(?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET accountID=excluded.accountID,payload=excluded.payload,updated=excluded.updated,status=excluded.status", arguments: [draft.id, draft.accountID, data, Date().timeIntervalSince1970, draft.status]) }
    }
    public func drafts() async throws -> [Draft] {
        try await pool.read { db in
            try Row.fetchAll(db, sql: "SELECT payload,status FROM drafts ORDER BY updated DESC").map { row in
                let data: Data = row["payload"]; var draft = try JSONDecoder().decode(Draft.self, from: data); draft.status = row["status"]; return draft
            }
        }
    }
    public func deleteDraft(_ id: String) async throws { try await pool.write { db in try db.execute(sql: "DELETE FROM drafts WHERE id=?", arguments: [id]) } }
    public func signatures() async throws -> [Signature] { try await pool.read { db in try Data.fetchAll(db, sql: "SELECT payload FROM signatures ORDER BY rowid").map { try JSONDecoder().decode(Signature.self, from: $0) } } }
    public func saveSignature(_ signature: Signature) async throws {
        let data = try JSONEncoder().encode(signature)
        try await pool.write { db in try db.execute(sql: "INSERT INTO signatures(id,accountID,payload) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET payload=excluded.payload", arguments: [signature.id, signature.accountID, data]) }
    }
    public func deleteSignature(_ id: String) async throws { try await pool.write { db in try db.execute(sql: "DELETE FROM signatures WHERE id=?", arguments: [id]) } }
    public func recordAcceptance(draft: Draft, account: Account) async throws {
        var accepted = draft; accepted.status = "accepted"
        let receipt = accepted
        let data = try JSONEncoder().encode(accepted)
        let copy = try SentCopyOperation(draft: accepted)
        try await pool.write { db in
            try db.execute(sql: "INSERT INTO drafts(id,accountID,payload,updated,status) VALUES(?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET payload=excluded.payload,status=excluded.status,updated=excluded.updated", arguments: [receipt.id, receipt.accountID, data, Date().timeIntervalSince1970, "accepted"])
            if account.saveSentCopy { try copy.save(db) }
        }
    }
    public func sentCopies(accountID: String? = nil) async throws -> [SentCopyOperation] {
        try await pool.read { db in
            if let accountID { return try SentCopyOperation.fetchAll(db, sql: "SELECT * FROM sentCopies WHERE accountID=? ORDER BY rowid", arguments: [accountID]) }
            return try SentCopyOperation.fetchAll(db, sql: "SELECT * FROM sentCopies ORDER BY rowid")
        }
    }
    /// Recover accepted receipts whose server copy is absent locally. IMAP verifies
    /// the stable Message-ID before APPEND, so this never resubmits over SMTP.
    public func recoverMissingSentCopies(account: Account) async throws {
        guard account.saveSentCopy else { return }
        try await pool.write { db in
            let receipts = try Row.fetchAll(db, sql: "SELECT id,payload FROM drafts WHERE accountID=? AND status='accepted' AND id NOT IN (SELECT id FROM sentCopies) AND id NOT IN (SELECT id FROM confirmedSentCopies)", arguments: [account.id])
            for row in receipts {
                let data: Data = row["payload"]
                let draft = try JSONDecoder().decode(Draft.self, from: data)
                let domain = account.email.split(separator: "@").last.map(String.init) ?? "localhost"
                let id = "<\(draft.id)@\(domain)>"
                let exists = try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM messages m JOIN folders f ON f.id=m.folderID WHERE m.accountID=? AND f.role='sent' AND m.messageID=?)", arguments: [account.id, id]) ?? false
                if !exists { try SentCopyOperation(draft: draft).save(db) }
                else { try db.execute(sql: "INSERT OR IGNORE INTO confirmedSentCopies(id) VALUES(?)", arguments: [draft.id]) }
            }
        }
    }
    public func finishSentCopy(_ id: String) async throws {
        try await pool.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO confirmedSentCopies(id) SELECT id FROM drafts WHERE id=? AND status='accepted'", arguments: [id])
            _ = try SentCopyOperation.deleteOne(db, key: id)
        }
    }
    public func failSentCopy(_ id: String, error: String, blocked: Bool) async throws { try await pool.write { db in try db.execute(sql: "UPDATE sentCopies SET error=?,blocked=? WHERE id=?", arguments: [error, blocked, id]) } }
    public func retrySentCopy(_ id: String) async throws { try await pool.write { db in try db.execute(sql: "UPDATE sentCopies SET error=NULL,blocked=0 WHERE id=?", arguments: [id]) } }
    public func clearBodyCache() async throws {
        try await pool.write { db in
            try db.execute(sql: "DELETE FROM bodies")
            try db.execute(sql: "UPDATE messages SET preview=''")
        }
    }

}
