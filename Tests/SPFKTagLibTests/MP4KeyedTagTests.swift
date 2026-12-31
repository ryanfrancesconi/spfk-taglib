// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import TagLibTestHelper
import Testing

/// Edits to an MP4 whose tags are QuickTime keyed metadata: `keyed.m4a` holds a title, artist,
/// album and a private `session_id` key.
@Suite
struct MP4KeyedTagTests {
    enum Value: Sendable {
        case text(String), int(Int32), pair(Int32, Int32), byte(Int32), cover(format: Int32), binary, removed
    }

    /// An item, what is stored, how it reads back, and the key it is stored under.
    struct Field: CustomTestStringConvertible, Sendable {
        let name: String
        let value: Value
        let readBack: String
        let key: String

        init(_ name: String, _ value: Value, _ readBack: String, key: String) {
            self.name = name
            self.value = value
            self.readBack = readBack
            self.key = key
        }

        var testDescription: String { "\(name) \(value)" }
    }

    static let jpeg = 13 as Int32
    static let png = 14 as Int32

    static let fields: [Field] = [
        Field("rate", .text("80"), "text 80", key: "rate"),
        Field("rate", .int(80), "text 80", key: "rate"),
        Field("tmpo", .int(120), "int 120", key: "bpm"),
        Field("trkn", .pair(3, 12), "pair 3/12", key: "track"),
        Field("aART", .text("Réunion"), "text Réunion", key: "album_artist"),
        Field("----:com.apple.iTunes:INITIALKEY", .text("Am"), "text Am", key: "INITIALKEY"),
        Field("----:com.apple.iTunes:MusicBrainz Release Group Id", .text("id"), "text id",
              key: "MusicBrainz Release Group Id"),
        Field("covr", .cover(format: jpeg), "cover 13 300", key: "com.apple.quicktime.artwork"),
        Field("covr", .cover(format: png), "cover 14 300", key: "com.apple.quicktime.artwork"),
    ]

    @Test(arguments: fields)
    func fieldIsStoredAndRemoved(field: Field) throws {
        let url = try copy()
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(edit(url, [(field.name, field.value)]) == [true])
        #expect(item(field.name, in: url) == field.readBack)
        #expect(try keys(in: url).contains(field.key))
        try expectOriginalFields(in: url)

        #expect(edit(url, [(field.name, .removed)]) == [true])
        #expect(item(field.name, in: url) == nil)
        try expectOriginalFields(in: url)
    }

    /// ffmpeg's `rating` key is the content advisory, not the star rating.
    @Test func advisoryIsNotReadAsARating() throws {
        let url = try copy { $0.renameKey("album", to: "rating"); $0.replaceText("Support calls", with: "4") }
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(item("rate", in: url) == nil)
        #expect(item("----:com.apple.iTunes:RATING", in: url) == nil)
        #expect(edit(url, [("rate", .text("80")), ("----:com.apple.iTunes:RATING", .text("80"))]) == [true])
        #expect(item("rate", in: url) == "text 80")
        #expect(try values(in: url)["rating"] == "4")
        #expect(try !keys(in: url).contains("RATING"))
    }

    /// A key read under the item its property has, whatever its own spelling, and edited in place.
    @Test(arguments: [
        ("replaygain_track_gain", "-6.00 dB", "----:com.apple.iTunes:REPLAYGAIN_TRACK_GAIN", "text -6.00 dB",
         Value.text("-12.00 dB"), "-12.00 dB"),
        ("MUSICBRAINZ_TRACKID", "id", "----:com.apple.iTunes:MusicBrainz Track Id", "text id", .text("new"), "new"),
        ("TRACKNUMBER", "3/12", "trkn", "pair 3/12", .pair(4, 12), "4/12"),
        ("ALBUM", "Name", "©alb", "text Name", .text("New"), "New"),
    ])
    func spellingOfAKeyIsKept(key: String, stored: String, name: String, readBack: String, edited: Value, result: String) throws {
        let url = try copy { $0.renameKey("album", to: key); $0.replaceText("Support calls", with: stored) }
        defer { try? FileManager.default.removeItem(at: url) }
        let keysBefore = try keys(in: url)

        #expect(item(name, in: url) == readBack)
        #expect(edit(url, [(name, edited)]) == [true])
        #expect(try values(in: url)[key] == result)
        #expect(try keys(in: url) == keysBefore)

        #expect(edit(url, [(name, .removed)]) == [true])
        #expect(item(name, in: url) == nil)
        #expect(try values(in: url)[key] == nil)
    }

    @Test func privateKeyIsReadAndKeepsItsSpelling() throws {
        let url = try copy()
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(item("----:com.apple.iTunes:SESSION_ID", in: url) == "text case-17")
        #expect(edit(url, [("©nam", .text("Edited"))]) == [true])
        #expect(try values(in: url)["session_id"] == "case-17")
    }

    /// Names a property can't reach stay unread, and their keys survive a save.
    @Test(arguments: ["_private", "Größe"])
    func unreachableKeySurvivesASave(key: String) throws {
        let url = try copy { $0.renameKey("session_id", to: key) }
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(item("----:com.apple.iTunes:" + key.uppercased(), in: url) == nil)
        #expect(edit(url, [("©nam", .text("Edited")), ("----:com.apple.iTunes:" + key, .text("skipped"))]) == [true])
        #expect(item("©nam", in: url) == "text Edited")
        #expect(try values(in: url)[key] == "case-17")
    }

    /// The second save is given the same tag, whose items must agree with what the first one wrote.
    @Test func customNameInAnotherCaseUpdatesTheKey() throws {
        let url = try copy()
        defer { try? FileManager.default.removeItem(at: url) }
        let keysBefore = try keys(in: url)

        #expect(edit(url, [("----:com.apple.iTunes:Session_Id", .text("case-18"))], saves: 2) == [true, true])
        #expect(try keys(in: url) == keysBefore)
        #expect(try values(in: url)["session_id"] == "case-18")
    }

    /// Setting the value that is already there isn't an edit, so the other key is left alone.
    @Test func unchangedValueIsNotCopiedToASecondKey() throws {
        let url = try copy { $0.renameKey("album", to: "mood"); $0.renameKey("session_id", to: "MOOD") }
        defer { try? FileManager.default.removeItem(at: url) }
        let before = try values(in: url)
        let shown = try #require(item("----:com.apple.iTunes:MOOD", in: url)).dropFirst("text ".count)

        #expect(edit(url, [("©nam", .text("Edited")), ("----:com.apple.iTunes:MOOD", .text(String(shown)))]) == [true])
        #expect(item("©nam", in: url) == "text Edited")
        #expect(try values(in: url)["mood"] == before["mood"])
        #expect(try values(in: url)["MOOD"] == before["MOOD"])
    }

    @Test func yearUnderDateIsEditedInPlace() throws {
        let url = try copy { $0.renameKey("album", to: "date"); $0.replaceText("Support calls", with: "2019") }
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(item("©day", in: url) == "text 2019")
        #expect(edit(url, [("©day", .text("2026"))]) == [true])
        #expect(try values(in: url)["date"] == "2026")
        #expect(try !keys(in: url).contains("creationdate"))
    }

    @Test func bothYearKeysStayInAgreement() throws {
        let url = try copy {
            $0.renameKey("album", to: "date")
            $0.replaceText("Support calls", with: "2019")
            $0.renameKey("title", to: "creationdate")
            $0.replaceText("Call 17", with: "2018")
        }
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(edit(url, [("©day", .text("2026"))]) == [true])
        #expect(try values(in: url)["date"] == "2026")
        #expect(try values(in: url)["creationdate"] == "2026")

        #expect(edit(url, [("©day", .removed)]) == [true])
        #expect(try values(in: url)["date"] == nil)
        #expect(try values(in: url)["creationdate"] == nil)
    }

    /// A field with no keyed form is skipped, and the edits beside it are saved.
    @Test(arguments: [
        ("stik", Value.byte(1)),
        ("----:com.example:NAME", .text("other mean")),
        ("----:com.apple.iTunes:RATING", .text("80")),
        ("----:com.apple.iTunes:Title", .text("read back as the title")),
        ("----:com.apple.iTunes:" + String(repeating: "N", count: 300), .text("too long to read back")),
    ])
    func unsupportedFieldIsSkipped(name: String, value: Value) throws {
        let url = try copy()
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(edit(url, [("©nam", .text("Edited")), (name, value)]) == [true])
        #expect(item("©nam", in: url) == "text Edited")
        #expect(item(name, in: url) == nil)
        #expect(try values(in: url)["session_id"] == "case-17")
    }

    /// A value its field's keyed form can't hold fails the save with nothing written.
    @Test(arguments: [
        ("----:com.apple.iTunes:BINARY", Value.binary),
        ("trkn", .text("not a number pair")),
    ])
    func unstorableValueFailsTheSave(name: String, value: Value) throws {
        let url = try copy()
        defer { try? FileManager.default.removeItem(at: url) }
        let before = try Data(contentsOf: url)

        #expect(edit(url, [("©nam", .text("Edited")), (name, value)], saves: 2) == [false, false])
        #expect(try Data(contentsOf: url) == before)
    }

    // MARK: - File

    private func copy(_ change: (inout KeyedFile) -> Void = { _ in }) throws -> URL {
        let source = try #require(Bundle.module.url(forResource: "keyed", withExtension: "m4a", subdirectory: "Resources"))
        var file = KeyedFile(data: try Data(contentsOf: source))
        change(&file)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("taglib-keyed-\(UUID().uuidString).m4a")
        try file.data.write(to: url)
        return url
    }

    private func edit(_ url: URL, _ edits: [(String, Value)], saves: Int = 1) -> [Bool] {
        let image = [UInt8](repeating: 0xFF, count: 300)
        var saved = [Bool](repeating: false, count: saves)
        var strings: [UnsafeMutablePointer<CChar>?] = []
        defer { strings.forEach { free($0) } }

        func string(_ value: String) -> UnsafePointer<CChar>? {
            strings.append(strdup(value))
            return strings.last.flatMap { UnsafePointer($0) }
        }

        let opened = image.withUnsafeBytes { bytes in
            let edits = edits.map { name, value in
                var edit = MP4ItemEdit()
                edit.name = string(name)
                switch value {
                case let .text(text): edit.kind = MP4ItemEditText; edit.text = string(text)
                case let .int(first): edit.kind = MP4ItemEditInt; edit.first = first
                case let .pair(first, second): edit.kind = MP4ItemEditIntPair; edit.first = first; edit.second = second
                case let .byte(first): edit.kind = MP4ItemEditByte; edit.first = first
                case let .cover(format): edit.kind = MP4ItemEditCover; edit.first = format
                case .binary: edit.kind = MP4ItemEditBinary
                case .removed: edit.kind = MP4ItemEditRemove
                }
                edit.data = bytes.baseAddress
                edit.size = UInt32(bytes.count)
                return edit
            }
            return mp4EditItems(url.path, edits, Int32(edits.count), Int32(saves), &saved)
        }
        #expect(opened)
        return saved
    }

    private func item(_ name: String, in url: URL) -> String? {
        var out = [CChar](repeating: 0, count: 256)
        guard mp4ItemDescription(url.path, name, &out, 256) else { return nil }
        return out.withUnsafeBufferPointer { $0.baseAddress.map { String(cString: $0) } }
    }

    private func keys(in url: URL) throws -> [String] {
        KeyedFile(data: try Data(contentsOf: url)).keys
    }

    private func values(in url: URL) throws -> [String: String] {
        KeyedFile(data: try Data(contentsOf: url)).values
    }

    private func expectOriginalFields(in url: URL) throws {
        #expect(item("©nam", in: url) == "text Call 17")
        #expect(item("©ART", in: url) == "text Test caller")
        #expect(item("©alb", in: url) == "text Support calls")
        #expect(try values(in: url)["session_id"] == "case-17")
    }
}

/// `moov/udta/meta` read without TagLib.
private struct KeyedFile {
    var data: Data

    /// The payload range of each atom in `range`.
    private func atoms(in range: Range<Int>) -> [(type: Data, payload: Range<Int>)] {
        var result: [(Data, Range<Int>)] = []
        var offset = range.lowerBound
        while offset + 8 <= range.upperBound {
            let size = uint(at: offset)
            guard size >= 8, offset + size <= range.upperBound else { break }
            result.append((data.subdata(in: offset + 4 ..< offset + 8), offset + 8 ..< offset + size))
            offset += size
        }
        return result
    }

    private func uint(at offset: Int) -> Int {
        data[offset ..< offset + 4].reduce(0) { $0 << 8 | Int($1) }
    }

    private func meta(_ type: String) -> Range<Int> {
        var range = 0 ..< data.count
        for name in ["moov", "udta", "meta", type] {
            guard let atom = atoms(in: range).first(where: { $0.type == Data(name.utf8) }) else { return 0 ..< 0 }
            // `meta` is a full box.
            range = name == "meta" ? atom.payload.lowerBound + 4 ..< atom.payload.upperBound : atom.payload
        }
        return range
    }

    private var keyRanges: [Range<Int>] {
        let table = meta("keys")
        guard table.count >= 8 else { return [] }
        return atoms(in: table.lowerBound + 8 ..< table.upperBound).map(\.payload)
    }

    var keys: [String] {
        keyRanges.map { String(decoding: data[$0], as: UTF8.self) }
    }

    /// The first value of each key that has one.
    var values: [String: String] {
        let keys = keys
        var result: [String: String] = [:]
        for child in atoms(in: meta("ilst")) {
            let index = child.type.reduce(0) { $0 << 8 | Int($1) }
            guard keys.indices.contains(index - 1), let value = atoms(in: child.payload).first?.payload else { continue }
            result[keys[index - 1]] = String(decoding: data[value.dropFirst(8)], as: UTF8.self)
        }
        return result
    }

    mutating func renameKey(_ key: String, to name: String) {
        guard let index = keys.firstIndex(of: key) else {
            Issue.record("no key \(key)")
            return
        }
        replace(keyRanges[index], with: Data(name.utf8), parents: ["moov", "udta", "meta", "keys"])
    }

    mutating func replaceText(_ text: String, with value: String) {
        for child in atoms(in: meta("ilst")) {
            guard let payload = atoms(in: child.payload).first?.payload,
                  data[payload.dropFirst(8)] == Data(text.utf8) else { continue }
            grow(at: child.payload.lowerBound - 8, by: value.utf8.count - text.utf8.count)
            replace(payload.lowerBound + 8 ..< payload.upperBound, with: Data(value.utf8),
                    parents: ["moov", "udta", "meta", "ilst"], header: payload.lowerBound - 8)
            return
        }
        Issue.record("no value \(text)")
    }

    private mutating func grow(at offset: Int, by delta: Int) {
        var size = UInt32(uint(at: offset) + delta).bigEndian
        data.replaceSubrange(offset ..< offset + 4, with: Data(bytes: &size, count: 4))
    }

    private mutating func replace(_ range: Range<Int>, with bytes: Data, parents: [String], header: Int? = nil) {
        let delta = bytes.count - range.count
        var search = 0 ..< data.count
        var headers = [header ?? range.lowerBound - 8]
        for name in parents {
            guard let atom = atoms(in: search).first(where: { $0.type == Data(name.utf8) }) else { return }
            headers.append(atom.payload.lowerBound - 8)
            search = name == "meta" ? atom.payload.lowerBound + 4 ..< atom.payload.upperBound : atom.payload
        }
        for offset in headers { grow(at: offset, by: delta) }
        data.replaceSubrange(range, with: bytes)
    }
}
