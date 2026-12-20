import Carbon
import Foundation

/// A single static script, with all text, identifiers and paths delivered as
/// Apple event descriptors. Card text can never become executable script.
final class AppleNotesStore: NotesStore {
    static let source = """
        on cardnotes(op, uid, newHTML, priorHTML, priorIDs, imagePath, priorDate)
            with timeout of 30 seconds
                tell application "/System/Applications/Notes.app"
                    set didFail to false
                    if op is "create" then
                        set destinationFolder to default folder of default account
                        if shared of destinationFolder then error number -2701
                        set theNote to make new note at destinationFolder with properties {body:newHTML}
                    else
                        set theNote to note id uid
                        set ownerID to id of container of theNote
                        if password protected of theNote or shared of theNote then error number -2701
                        if op is "poll" and modification date of theNote is priorDate then return {"same"}
                        if op is "write" then
                            set currentIDs to id of every attachment of theNote
                            set currentText to body of theNote
                            considering case, diacriticals, punctuation and white space
                                if currentIDs is not priorIDs or currentText is not priorHTML then error number -2702
                            end considering
                            if modification date of theNote is not priorDate then error number -2702
                            set body of theNote to newHTML
                        end if
                    end if
                    if imagePath is not "" and (op is "write" or op is "create") then
                        try
                            make new attachment at end of theNote with data (POSIX file imagePath)
                        on error
                            set didFail to true
                        end try
                    end if
                    set savedID to id of theNote
                    set savedDate to modification date of theNote
                    set savedIDs to id of every attachment of theNote
                    set savedHTML to body of theNote
                    if (op is "read" or op is "poll") and savedDate is not modification date of theNote then error number -2702
                    return {savedID, savedHTML, savedIDs, savedDate, didFail}
                end tell
            end timeout
        end cardnotes
        """

    // Accessed only on NotesBridge's serial queue.
    private static let compiled = NSAppleScript(source: source)

    func read(id: String, unchangedSince: Date?) throws -> NotesRecord? {
        try perform(unchangedSince == nil ? "read" : "poll", id: id, date: unchangedSince)
    }

    func create(html: String, image: URL?) throws -> NotesRecord {
        guard let result = try perform("create", html: html, image: image) else { throw NotesIssue.unavailable }
        return result
    }

    func update(expected: NotesRecord, html: String, image: URL?) throws -> NotesRecord {
        guard
            let result = try perform(
                "write", id: expected.id, date: expected.modified, html: html,
                image: image, expected: expected), result.id == expected.id
        else {
            throw NotesIssue.unavailable
        }
        return result
    }

    private func perform(
        _ operation: String, id: String = "", date: Date? = nil, html: String = "",
        image: URL? = nil, expected: NotesRecord? = nil
    ) throws -> NotesRecord? {
        typealias Descriptor = NSAppleEventDescriptor
        guard let script = Self.compiled else { throw NotesIssue.unavailable }
        let ids = Descriptor.list()
        for (i, value) in (expected?.attachments ?? []).enumerated() {
            ids.insert(Descriptor(string: value), at: i + 1)
        }
        let args = Descriptor.list()
        for (i, arg) in [
            Descriptor(string: operation), Descriptor(string: id), Descriptor(string: html),
            Descriptor(string: expected?.html ?? ""), ids, Descriptor(string: image?.path ?? ""),
            Descriptor(date: date ?? .init(timeIntervalSince1970: 0)),
        ].enumerated() {
            args.insert(arg, at: i + 1)
        }
        let event = Descriptor(
            eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(Descriptor(string: "cardnotes"), forKeyword: AEKeyword(keyASSubroutineName))
        event.setParam(args, forKeyword: AEKeyword(keyDirectObject))

        var info: NSDictionary?
        let reply = script.executeAppleEvent(event, error: &info)
        if let info {
            let number = (info[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? -1
            switch number {
            case -1743, -1744, -10004: throw NotesIssue.permission
            case -1728, -10814: throw NotesIssue.unavailable
            case -1712: throw NotesIssue.timeout
            case -2701: throw NotesIssue.protectedNote
            case -2702: throw NotesIssue.changed
            default: throw NotesIssue.event(number)
            }
        }
        if reply.numberOfItems == 1 && reply.atIndex(1)?.stringValue == "same" && operation == "poll" {
            return nil
        }
        guard reply.numberOfItems == 5, let savedID = reply.atIndex(1)?.stringValue, !savedID.isEmpty,
            let content = reply.atIndex(2)?.stringValue, let attachments = reply.atIndex(3),
            let timestamp = reply.atIndex(4)?.dateValue
        else { throw NotesIssue.unavailable }
        let attachmentIDs = (0..<attachments.numberOfItems).compactMap { attachments.atIndex($0 + 1)?.stringValue }
        guard attachmentIDs.count == attachments.numberOfItems else { throw NotesIssue.attachment }
        return NotesRecord(
            id: savedID, html: content, modified: timestamp, attachments: attachmentIDs,
            attachmentFailed: reply.atIndex(5)?.booleanValue ?? false)
    }
}
