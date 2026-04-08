import ArgumentParser
import Foundation
import KakaoCore

struct MessagesCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "messages",
        abstract: "Show recent messages"
    )

    @Option(name: .long, help: "Filter by chat name (substring match)")
    var chat: String?

    @Option(name: .long, help: "Filter by chat ID")
    var chatId: Int64?

    @Option(name: .long, help: "Start date/time (e.g. 2025-03-01, 2025-03-01T09:00:00, or 7d/24h)")
    var since: String?

    @Option(name: .long, help: "End date/time (e.g. 2025-03-31, 2025-03-31T23:59:59)")
    var until: String?

    @Option(name: .long, help: "Maximum number of messages")
    var limit: Int = 50

    @Flag(name: .long, help: "Fetch all messages in the given date range (ignores --limit)")
    var noLimit = false

    @Flag(name: .long, help: "Output as JSON")
    var json = false

    @Option(name: .long, help: "Path to database file")
    var db: String?

    @Option(name: .long, help: "Database encryption key")
    var key: String?

    func run() throws {
        let reader = try openDatabase(dbPath: db, key: key)
        defer { reader.close() }

        // Resolve chat name to ID if needed
        var resolvedChatId = chatId
        if let chatName = chat, resolvedChatId == nil {
            let chats = try reader.chats(limit: 200)
            if let found = chats.first(where: { $0.displayName.localizedCaseInsensitiveContains(chatName) }) {
                resolvedChatId = found.id
            } else {
                print("Chat '\(chatName)' not found.")
                print("Available chats:")
                for c in chats.prefix(10) {
                    print("  \(c.displayName)")
                }
                throw ExitCode.failure
            }
        }

        let sinceDate = since.flatMap { parseDateOrDuration($0) }
        let untilDate = until.flatMap { parseDate($0) }
        let effectiveLimit: Int? = noLimit ? nil : limit
        let messages = try reader.messages(chatId: resolvedChatId, since: sinceDate, until: untilDate, limit: effectiveLimit)

        if json {
            let items = messages.map { msg -> [String: Any] in
                var dict: [String: Any] = [
                    "id": msg.id,
                    "chat_id": msg.chatId,
                    "sender_id": msg.senderId,
                    "type": String(describing: msg.type),
                    "timestamp": ISO8601DateFormatter().string(from: msg.createdAt),
                    "is_from_me": msg.isFromMe,
                ]
                if let name = msg.senderName { dict["sender"] = name }
                if let text = msg.text { dict["text"] = text }
                return dict
            }
            JSONOutput.printArray(items)
        } else {
            if messages.isEmpty {
                print("No messages found.")
                return
            }
            for msg in messages.reversed() {
                let sender = msg.isFromMe ? "Me" : (msg.senderName ?? "Unknown")
                let time = formatDate(msg.createdAt)
                let text = msg.text ?? "[\(msg.type)]"
                print("\(time) \(sender): \(text)")
            }
        }
    }
}

func parseDateOrDuration(_ str: String) -> Date? {
    return parseDate(str) ?? parseDuration(str)
}

func parseDate(_ str: String) -> Date? {
    let trimmed = str.trimmingCharacters(in: .whitespaces)
    let formats = ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"]
    for format in formats {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        if format == "yyyy-MM-dd" { f.timeZone = TimeZone.current }
        if let date = f.date(from: trimmed) { return date }
    }
    return nil
}

func parseDuration(_ str: String) -> Date? {
    let value: Double
    let unit: Character

    let trimmed = str.trimmingCharacters(in: .whitespaces).lowercased()
    guard let last = trimmed.last, last.isLetter else { return nil }
    guard let num = Double(trimmed.dropLast()) else { return nil }

    value = num
    unit = last

    let seconds: TimeInterval
    switch unit {
    case "s": seconds = value
    case "m": seconds = value * 60
    case "h": seconds = value * 3600
    case "d": seconds = value * 86400
    case "w": seconds = value * 604800
    default: return nil
    }

    return Date().addingTimeInterval(-seconds)
}
