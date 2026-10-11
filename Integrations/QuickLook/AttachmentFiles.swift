import Foundation
import Darwin
actor AttachmentFiles {
    static func write(data: Data, filename: String) async throws -> URL {
        try await Task.detached {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MailAttachments").appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let safeName = (filename as NSString).lastPathComponent
            let url = directory.appendingPathComponent(safeName.isEmpty || safeName == "." || safeName == ".." ? "Attachment" : safeName)
            try data.write(to: url, options: .atomic)
            #if os(macOS)
            let quarantine = "0081;\(String(Int(Date().timeIntervalSince1970), radix: 16));Mail;"
            quarantine.withCString { value in _ = setxattr(url.path, "com.apple.quarantine", value, strlen(value), 0, 0) }
            #endif
            return url
        }.value
    }
}
