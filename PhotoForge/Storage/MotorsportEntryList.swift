import Foundation

struct MotorsportRosterEntry: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id: UUID
    var carNumber: String
    var driver: String
    var team: String
    var carClass: String
    var isWithdrawn: Bool

    init(id: UUID = UUID(),
         carNumber: String,
         driver: String = "",
         team: String = "",
         carClass: String = "",
         isWithdrawn: Bool = false) {
        self.id = id
        self.carNumber = carNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        self.driver = driver.trimmingCharacters(in: .whitespacesAndNewlines)
        self.team = team.trimmingCharacters(in: .whitespacesAndNewlines)
        self.carClass = carClass.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isWithdrawn = isWithdrawn
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let rawNumber = try container.decode(String.self, forKey: .carNumber)
        carNumber = Self.cleanDisplayCarNumber(rawNumber)
        driver = (try container.decodeIfPresent(String.self, forKey: .driver) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        team = (try container.decodeIfPresent(String.self, forKey: .team) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        carClass = (try container.decodeIfPresent(String.self, forKey: .carClass) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        isWithdrawn = try container.decodeIfPresent(Bool.self, forKey: .isWithdrawn) ?? false
    }

    var normalizedCarNumber: String {
        Self.normalizeCarNumber(carNumber)
    }

    var displaySummary: String {
        [driver, carClass, team]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    static func cleanDisplayCarNumber(_ value: String) -> String {
        var trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("#") {
            trimmed.removeFirst()
            trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    static func normalizeCarNumber(_ value: String) -> String {
        cleanDisplayCarNumber(value).uppercased()
    }
}

struct MotorsportEntryListImportResult: Equatable, Sendable {
    let entries: [MotorsportRosterEntry]
    let skippedRows: Int
    let formatLabel: String
}

enum MotorsportEntryListParser {
    static func parse(url: URL) throws -> MotorsportEntryListImportResult {
        let data = try Data(contentsOf: url)
        return try parse(data: data, fileExtension: url.pathExtension)
    }

    static func parse(data: Data, fileExtension: String = "") throws -> MotorsportEntryListImportResult {
        let cleanedData = stripUTF8BOM(data)
        let ext = fileExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let parsed: (entries: [MotorsportRosterEntry], skipped: Int, format: String)
        if ext == "json" || looksLikeJSON(cleanedData) {
            let (rawEntries, skipped) = try parseJSON(cleanedData)
            parsed = (rawEntries, skipped, "JSON")
        } else {
            let (rawEntries, skipped) = try parseCSV(cleanedData)
            parsed = (rawEntries, skipped, "CSV")
        }

        let deduplicated = merge(existing: [], incoming: parsed.entries, replaceExisting: false)
        guard !deduplicated.isEmpty else {
            throw RemoteError.protocolError("No valid car entries were found in this file.")
        }
        return MotorsportEntryListImportResult(
            entries: deduplicated,
            skippedRows: parsed.skipped,
            formatLabel: parsed.format
        )
    }

    static func merge(existing: [MotorsportRosterEntry],
                      incoming: [MotorsportRosterEntry],
                      replaceExisting: Bool) -> [MotorsportRosterEntry] {
        var byKey: [String: MotorsportRosterEntry] = [:]

        if !replaceExisting {
            for entry in existing {
                let key = entry.normalizedCarNumber
                guard !key.isEmpty else { continue }
                byKey[key] = entry
            }
        }

        for item in incoming {
            let cleanNumber = MotorsportRosterEntry.cleanDisplayCarNumber(item.carNumber)
            let key = MotorsportRosterEntry.normalizeCarNumber(cleanNumber)
            guard !key.isEmpty else { continue }

            if var current = byKey[key] {
                if !item.driver.isEmpty { current.driver = item.driver }
                if !item.team.isEmpty { current.team = item.team }
                if !item.carClass.isEmpty { current.carClass = item.carClass }
                if item.isWithdrawn { current.isWithdrawn = true }
                byKey[key] = current
            } else {
                byKey[key] = MotorsportRosterEntry(
                    id: item.id,
                    carNumber: cleanNumber,
                    driver: item.driver,
                    team: item.team,
                    carClass: item.carClass,
                    isWithdrawn: item.isWithdrawn
                )
            }
        }

        return byKey.values.sorted {
            $0.carNumber.localizedStandardCompare($1.carNumber) == .orderedAscending
        }
    }

    static func lookup(carNumber: String, in roster: [MotorsportRosterEntry]) -> MotorsportRosterEntry? {
        let query = MotorsportRosterEntry.normalizeCarNumber(carNumber)
        guard !query.isEmpty else { return nil }

        if let exact = roster.first(where: { $0.normalizedCarNumber == query }) {
            return exact
        }

        if query.allSatisfy(\.isNumber) {
            let strippedQuery = stripLeadingZeros(query)
            return roster.first { entry in
                let candidate = entry.normalizedCarNumber
                return candidate.allSatisfy(\.isNumber) && stripLeadingZeros(candidate) == strippedQuery
            }
        }
        return nil
    }

    // MARK: - JSON

    private static func parseJSON(_ data: Data) throws -> ([MotorsportRosterEntry], Int) {
        let root = try JSONSerialization.jsonObject(with: data, options: [])
        let objects: [[String: Any]]

        if let array = root as? [[String: Any]] {
            objects = array
        } else if let dictionary = root as? [String: Any] {
            let containerKeys: Set<String> = ["entries", "roster", "cars", "drivers", "entrylist"]
            if let match = dictionary.first(where: { containerKeys.contains(normalizeKey($0.key)) }),
               let array = match.value as? [[String: Any]] {
                objects = array
            } else {
                throw RemoteError.protocolError("JSON entry list must be an array or contain an “entries” array.")
            }
        } else {
            throw RemoteError.protocolError("JSON entry list format is not recognized.")
        }

        var entries: [MotorsportRosterEntry] = []
        var skipped = 0

        for object in objects {
            var normalized: [String: Any] = [:]
            for (key, value) in object {
                normalized[normalizeKey(key)] = value
            }

            let carNumber = extractCarNumber(from: normalized, keys: [
                "carnumber", "car", "number", "no", "num", "#", "bib", "racenumber", "carno"
            ])
            let cleanNumber = MotorsportRosterEntry.cleanDisplayCarNumber(carNumber)
            guard !cleanNumber.isEmpty else {
                skipped += 1
                continue
            }

            let driver = extractText(from: normalized, keys: [
                "driver", "drivers", "drivername", "name", "pilot", "rider"
            ])
            let team = extractText(from: normalized, keys: [
                "team", "teamname", "entrant", "sponsor", "constructor", "manufacturer", "make"
            ])
            let carClass = extractText(from: normalized, keys: [
                "carclass", "class", "classname", "category", "group", "division"
            ])

            entries.append(MotorsportRosterEntry(
                carNumber: cleanNumber,
                driver: driver,
                team: team,
                carClass: carClass
            ))
        }

        return (entries, skipped)
    }

    private static func extractCarNumber(from dict: [String: Any], keys: [String]) -> String {
        for key in keys {
            guard let raw = dict[key] else { continue }
            if let string = raw as? String {
                let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            } else if let number = raw as? NSNumber {
                if CFGetTypeID(number) == CFBooleanGetTypeID() { continue }
                let doubleVal = number.doubleValue
                if doubleVal.rounded() == doubleVal {
                    return String(number.intValue)
                }
                return number.stringValue
            }
        }
        return ""
    }

    private static func extractText(from dict: [String: Any], keys: [String]) -> String {
        for key in keys {
            guard let raw = dict[key] else { continue }
            if let string = raw as? String {
                let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            } else if let array = raw as? [String] {
                let joined = array
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: ", ")
                if !joined.isEmpty { return joined }
            }
        }
        return ""
    }

    // MARK: - CSV / TSV

    private static func parseCSV(_ data: Data) throws -> ([MotorsportRosterEntry], Int) {
        guard let rawText = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw RemoteError.protocolError("Could not decode the entry list as text.")
        }
        let normalizedText = rawText
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let firstNonEmptyLine = normalizedText
            .split(separator: "\n", omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? ""
        let delimiter = detectDelimiter(in: firstNonEmptyLine)
        let rows = parseCSVRows(normalizedText, delimiter: delimiter)
            .filter { row in row.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

        guard !rows.isEmpty else {
            throw RemoteError.protocolError("The CSV file is empty.")
        }

        let carKeys: Set<String> = ["carnumber", "car", "number", "no", "num", "#", "bib", "racenumber", "carno"]
        let driverKeys: Set<String> = ["driver", "drivers", "drivername", "name", "pilot", "rider"]
        let teamKeys: Set<String> = ["team", "teamname", "entrant", "sponsor", "constructor", "manufacturer", "make"]
        let classKeys: Set<String> = ["carclass", "class", "classname", "category", "group", "division"]

        let firstRow = rows[0]
        var carIndex: Int?
        var driverIndex: Int?
        var teamIndex: Int?
        var classIndex: Int?

        for (index, cell) in firstRow.enumerated() {
            let key = normalizeKey(cell)
            if carIndex == nil && carKeys.contains(key) { carIndex = index }
            else if driverIndex == nil && driverKeys.contains(key) { driverIndex = index }
            else if teamIndex == nil && teamKeys.contains(key) { teamIndex = index }
            else if classIndex == nil && classKeys.contains(key) { classIndex = index }
        }

        let hasHeader = carIndex != nil || driverIndex != nil || teamIndex != nil || classIndex != nil
        let startRow: Int
        if hasHeader {
            startRow = 1
        } else {
            startRow = 0
            carIndex = 0
            driverIndex = firstRow.count > 1 ? 1 : nil
            classIndex = firstRow.count > 2 ? 2 : nil
            teamIndex = firstRow.count > 3 ? 3 : nil
        }

        guard let resolvedCarIndex = carIndex else {
            throw RemoteError.protocolError("Could not find a car number column in the CSV header.")
        }

        var entries: [MotorsportRosterEntry] = []
        var skipped = 0

        for row in rows.dropFirst(startRow) {
            let rawNumber = cell(row, at: resolvedCarIndex)
            let cleanNumber = MotorsportRosterEntry.cleanDisplayCarNumber(rawNumber)
            guard !cleanNumber.isEmpty else {
                skipped += 1
                continue
            }
            let driver = driverIndex.map { cell(row, at: $0) } ?? ""
            let team = teamIndex.map { cell(row, at: $0) } ?? ""
            let carClass = classIndex.map { cell(row, at: $0) } ?? ""

            entries.append(MotorsportRosterEntry(
                carNumber: cleanNumber,
                driver: driver,
                team: team,
                carClass: carClass
            ))
        }

        return (entries, skipped)
    }

    private static func cell(_ row: [String], at index: Int) -> String {
        guard row.indices.contains(index) else { return "" }
        return row[index].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func detectDelimiter(in line: String) -> Character {
        var inQuotes = false
        var counts: [Character: Int] = [",": 0, ";": 0, "\t": 0]
        for char in line {
            if char == "\"" {
                inQuotes.toggle()
            } else if !inQuotes, let current = counts[char] {
                counts[char] = current + 1
            }
        }
        let best = counts.max { lhs, rhs in lhs.value < rhs.value }
        return (best?.value ?? 0) > 0 ? best!.key : ","
    }

    private static func parseCSVRows(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false

        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            if inQuotes {
                if char == "\"" {
                    let next = text.index(after: index)
                    if next < text.endIndex && text[next] == "\"" {
                        currentField.append("\"")
                        index = next
                    } else {
                        inQuotes = false
                    }
                } else {
                    currentField.append(char)
                }
            } else {
                if char == "\"" && currentField.isEmpty {
                    inQuotes = true
                } else if char == delimiter {
                    currentRow.append(currentField)
                    currentField = ""
                } else if char == "\n" {
                    currentRow.append(currentField)
                    rows.append(currentRow)
                    currentRow = []
                    currentField = ""
                } else {
                    currentField.append(char)
                }
            }
            index = text.index(after: index)
        }

        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(currentField)
            rows.append(currentRow)
        }
        return rows
    }

    // MARK: - Helpers

    private static func stripUTF8BOM(_ data: Data) -> Data {
        if data.count >= 3, data[data.startIndex] == 0xEF,
           data[data.startIndex + 1] == 0xBB,
           data[data.startIndex + 2] == 0xBF {
            return data.dropFirst(3)
        }
        return data
    }

    private static func looksLikeJSON(_ data: Data) -> Bool {
        for byte in data {
            switch byte {
            case 0x20, 0x09, 0x0A, 0x0D:
                continue
            case UInt8(ascii: "["), UInt8(ascii: "{"):
                return true
            default:
                return false
            }
        }
        return false
    }

    private static func normalizeKey(_ key: String) -> String {
        key.lowercased()
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    private static func stripLeadingZeros(_ digits: String) -> String {
        let trimmed = digits.drop { $0 == "0" }
        return trimmed.isEmpty ? "0" : String(trimmed)
    }
}
