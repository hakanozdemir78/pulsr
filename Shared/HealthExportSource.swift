import Foundation
import Compression

struct ImportedHealthBundle: Codable {
    var days: [RawDay]
    var age: Int?
    var sex: Sex?
    var importedAt: Date
}

enum HealthExportError: LocalizedError {
    case notImported
    case invalidZip
    case missingExportXML
    case unsupportedCompression(UInt16)
    case parseFailed(String)
    case noRecentData

    var errorDescription: String? {
        switch self {
        case .notImported:
            return "Henüz Apple Sağlık dışa aktarımı yüklenmedi. Apple Sağlık Dosyası İçe Aktar (.zip / .xml) butonuna dokun."
        case .invalidZip:
            return "Seçilen dosya geçerli bir Apple Sağlık ZIP arşivi değil."
        case .missingExportXML:
            return "Seçilen ZIP arşivi içinde export.xml bulunamadı."
        case .unsupportedCompression(let method):
            return "Desteklenmeyen ZIP sıkıştırma yöntemi (\(method))."
        case .parseFailed(let detail):
            return "Apple Sağlık dosyası çözümlenemedi: \(detail)"
        case .noRecentData:
            return "Bu dışa aktarımda son 60 güne ait Apple Watch veya Sağlık verisi bulunamadı."
        }
    }
}

/// Reads an offline Apple Health export (`export.zip` or `export.xml`) stored locally in Documents.
final class HealthExportSource: HealthDataSource {
    static var storageURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("pulsr_imported_health.json")
    }

    static var hasImportedData: Bool {
        FileManager.default.fileExists(atPath: storageURL.path)
    }

    static var lastImportedAt: Date? {
        if let stored = UserDefaults.standard.object(forKey: "pulsr.importedAt") as? Date {
            return stored
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: storageURL.path),
           let mod = attrs[.modificationDate] as? Date {
            return mod
        }
        return nil
    }

    func requestAuthorization() async throws {}

    func loadDays(count: Int, detailedDays: Int) async throws -> [RawDay] {
        guard FileManager.default.fileExists(atPath: Self.storageURL.path) else {
            throw HealthExportError.notImported
        }
        let data = try Data(contentsOf: Self.storageURL)
        let bundle = try JSONDecoder().decode(ImportedHealthBundle.self, from: data)
        if bundle.days.count > count {
            return Array(bundle.days.suffix(count))
        }
        return bundle.days
    }

    func profileHints() -> (age: Int?, sex: Sex?) {
        guard let data = try? Data(contentsOf: Self.storageURL),
              let bundle = try? JSONDecoder().decode(ImportedHealthBundle.self, from: data) else {
            return (nil, nil)
        }
        return (bundle.age, bundle.sex)
    }

    /// Parses an Apple Health `export.zip` or `export.xml` and saves the processed 60-day bundle locally.
    static func importFile(at url: URL, historyDays: Int = 60, detailedDays: Int = 14) throws -> ImportedHealthBundle {
        let isZip = isZipFile(url)
        var xmlURL = url
        var tempXMLURL: URL?

        if isZip {
            let extracted = FileManager.default.temporaryDirectory
                .appendingPathComponent("pulsr-\(UUID().uuidString)-export.xml")
            try AppleHealthZipExtractor.extractExportXML(from: url, to: extracted)
            xmlURL = extracted
            tempXMLURL = extracted
        }

        defer {
            if let tempXMLURL {
                try? FileManager.default.removeItem(at: tempXMLURL)
            }
        }

        let parserDelegate = AppleHealthXMLParser(historyDays: historyDays, detailedDays: detailedDays)
        guard let parser = XMLParser(contentsOf: xmlURL) else {
            throw HealthExportError.parseFailed("Could not open XML stream.")
        }
        parser.delegate = parserDelegate
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false

        let ok = parser.parse()
        if !ok {
            if let err = parser.parserError {
                throw HealthExportError.parseFailed(err.localizedDescription)
            }
            throw HealthExportError.parseFailed("Unknown XML parsing error.")
        }

        let bundle = parserDelegate.buildBundle()
        let hasAnyMetric = bundle.days.contains {
            $0.sleep != nil || $0.hrv != nil || $0.restingHR != nil || $0.steps > 0 ||
            !$0.heartRate.isEmpty || !$0.workouts.isEmpty || $0.activeEnergy > 0
        }
        if !hasAnyMetric {
            throw HealthExportError.noRecentData
        }

        let encoded = try JSONEncoder().encode(bundle)
        try encoded.write(to: storageURL, options: .atomic)
        UserDefaults.standard.set(bundle.importedAt, forKey: "pulsr.importedAt")
        return bundle
    }

    private static func isZipFile(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "zip" { return true }
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        guard let head = try? fh.read(upToCount: 4), head.count == 4 else { return false }
        return head[0] == 0x50 && head[1] == 0x4B && head[2] == 0x03 && head[3] == 0x04
    }
}

// MARK: - Streaming ZIP Extractor (supports ZIP64 + Stored & Deflate)

private enum AppleHealthZipExtractor {
    private struct Entry {
        var name: String
        var method: UInt16
        var compSize: UInt64
        var uncompSize: UInt64
        var localOffset: UInt64
    }

    static func extractExportXML(from zipURL: URL, to destURL: URL) throws {
        let fh = try FileHandle(forReadingFrom: zipURL)
        defer { try? fh.close() }

        let fileSize = try fh.seekToEnd()
        guard fileSize >= 22 else { throw HealthExportError.invalidZip }

        let tailSize = Int(min(fileSize, 65557))
        let tailOffset = fileSize - UInt64(tailSize)
        try fh.seek(toOffset: tailOffset)
        guard let tailData = try fh.read(upToCount: tailSize), tailData.count >= 22 else {
            throw HealthExportError.invalidZip
        }

        guard let eocdPos = findEOCDOffset(in: tailData) else {
            throw HealthExportError.invalidZip
        }

        var totalEntries = UInt64(readUInt16(tailData, eocdPos + 10))
        var cdSize = UInt64(readUInt32(tailData, eocdPos + 12))
        var cdOffset = UInt64(readUInt32(tailData, eocdPos + 16))

        // Check for ZIP64 EOCD Locator immediately before EOCD (20 bytes).
        if eocdPos >= 20 && readUInt32(tailData, eocdPos - 20) == 0x07064b50 {
            let z64EOCDOffset = readUInt64(tailData, eocdPos - 20 + 8)
            try fh.seek(toOffset: z64EOCDOffset)
            guard let z64 = try fh.read(upToCount: 56), z64.count == 56,
                  readUInt32(z64, 0) == 0x06064b50 else {
                throw HealthExportError.invalidZip
            }
            totalEntries = readUInt64(z64, 32)
            cdSize = readUInt64(z64, 40)
            cdOffset = readUInt64(z64, 48)
        }

        guard cdOffset + cdSize <= fileSize, cdSize <= 128 * 1024 * 1024 else {
            throw HealthExportError.invalidZip
        }

        try fh.seek(toOffset: cdOffset)
        guard let cdData = try fh.read(upToCount: Int(cdSize)), cdData.count == Int(cdSize) else {
            throw HealthExportError.invalidZip
        }

        var entries: [Entry] = []
        var cursor = 0
        var count: UInt64 = 0
        while cursor + 46 <= cdData.count && count < totalEntries {
            guard readUInt32(cdData, cursor) == 0x02014b50 else {
                throw HealthExportError.invalidZip
            }
            let method = readUInt16(cdData, cursor + 10)
            let compSize32 = readUInt32(cdData, cursor + 20)
            let uncompSize32 = readUInt32(cdData, cursor + 24)
            let nameLen = Int(readUInt16(cdData, cursor + 28))
            let extraLen = Int(readUInt16(cdData, cursor + 30))
            let commentLen = Int(readUInt16(cdData, cursor + 32))
            let localOffset32 = readUInt32(cdData, cursor + 42)

            let nameStart = cursor + 46
            let extraStart = nameStart + nameLen
            let nextCursor = extraStart + extraLen + commentLen
            guard nextCursor <= cdData.count else { throw HealthExportError.invalidZip }

            let name = String(data: cdData[nameStart..<extraStart], encoding: .utf8) ?? ""
            var compSize = UInt64(compSize32)
            var uncompSize = UInt64(uncompSize32)
            var localOffset = UInt64(localOffset32)

            if compSize32 == 0xFFFFFFFF || uncompSize32 == 0xFFFFFFFF || localOffset32 == 0xFFFFFFFF {
                var eCursor = extraStart
                let extraEnd = extraStart + extraLen
                while eCursor + 4 <= extraEnd {
                    let headerID = readUInt16(cdData, eCursor)
                    let fieldSize = Int(readUInt16(cdData, eCursor + 2))
                    let fieldDataStart = eCursor + 4
                    let fieldDataEnd = fieldDataStart + fieldSize
                    guard fieldDataEnd <= extraEnd else { break }
                    if headerID == 0x0001 {
                        var zCursor = fieldDataStart
                        if uncompSize32 == 0xFFFFFFFF && zCursor + 8 <= fieldDataEnd {
                            uncompSize = readUInt64(cdData, zCursor)
                            zCursor += 8
                        }
                        if compSize32 == 0xFFFFFFFF && zCursor + 8 <= fieldDataEnd {
                            compSize = readUInt64(cdData, zCursor)
                            zCursor += 8
                        }
                        if localOffset32 == 0xFFFFFFFF && zCursor + 8 <= fieldDataEnd {
                            localOffset = readUInt64(cdData, zCursor)
                            zCursor += 8
                        }
                        break
                    }
                    eCursor = fieldDataEnd
                }
            }

            entries.append(Entry(name: name, method: method, compSize: compSize, uncompSize: uncompSize, localOffset: localOffset))
            cursor = nextCursor
            count += 1
        }

        let validEntries = entries.filter { !$0.name.hasSuffix("/") && !$0.name.hasPrefix("__MACOSX/") }
        let chosen = validEntries.first {
            let lower = $0.name.lowercased()
            return lower == "export.xml" || lower.hasSuffix("/export.xml")
        } ?? validEntries.filter { $0.name.lowercased().hasSuffix(".xml") }.max(by: { $0.uncompSize < $1.uncompSize })

        guard let target = chosen else {
            throw HealthExportError.missingExportXML
        }

        try fh.seek(toOffset: target.localOffset)
        guard let localHeader = try fh.read(upToCount: 30), localHeader.count == 30,
              readUInt32(localHeader, 0) == 0x04034b50 else {
            throw HealthExportError.invalidZip
        }
        let localNameLen = UInt64(readUInt16(localHeader, 26))
        let localExtraLen = UInt64(readUInt16(localHeader, 28))
        let dataOffset = target.localOffset + 30 + localNameLen + localExtraLen
        try fh.seek(toOffset: dataOffset)

        FileManager.default.createFile(atPath: destURL.path, contents: nil)
        let outFH = try FileHandle(forWritingTo: destURL)
        defer { try? outFH.close() }

        let chunkSize = 65536
        if target.method == 0 {
            var remaining = target.compSize
            while remaining > 0 {
                let toRead = Int(min(UInt64(chunkSize), remaining))
                guard let chunk = try fh.read(upToCount: toRead), !chunk.isEmpty else {
                    throw HealthExportError.invalidZip
                }
                try outFH.write(contentsOf: chunk)
                remaining -= UInt64(chunk.count)
            }
        } else if target.method == 8 {
            var dummyIn: UInt8 = 0
            var dummyOut: UInt8 = 0
            var stream = compression_stream(dst_ptr: &dummyOut, dst_size: 0, src_ptr: &dummyIn, src_size: 0, state: nil)
            let initStatus = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
            guard initStatus != COMPRESSION_STATUS_ERROR else {
                throw HealthExportError.invalidZip
            }
            defer { compression_stream_destroy(&stream) }

            var remaining = target.compSize
            var inBuf = Data()
            var inOffset = 0
            var outBuf = Data(count: chunkSize)

            while true {
                if inOffset >= inBuf.count {
                    if remaining > 0 {
                        let toRead = Int(min(UInt64(chunkSize), remaining))
                        guard let chunk = try fh.read(upToCount: toRead), !chunk.isEmpty else {
                            throw HealthExportError.invalidZip
                        }
                        inBuf = chunk
                        inOffset = 0
                        remaining -= UInt64(chunk.count)
                    } else {
                        inBuf = Data()
                        inOffset = 0
                    }
                }

                let isEOF = (remaining == 0 && inOffset >= inBuf.count)
                let flags: Int32 = isEOF ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
                var produced = 0
                var consumed = 0
                var status: compression_status = COMPRESSION_STATUS_OK

                inBuf.withUnsafeBytes { rawIn in
                    let inBase = rawIn.bindMemory(to: UInt8.self).baseAddress
                    outBuf.withUnsafeMutableBytes { rawOut in
                        let outBase = rawOut.bindMemory(to: UInt8.self).baseAddress!
                        var fallbackByte: UInt8 = 0
                        stream.src_ptr = inBase.map { $0.advanced(by: inOffset) } ?? UnsafePointer(&fallbackByte)
                        stream.src_size = inBuf.count - inOffset
                        stream.dst_ptr = outBase
                        stream.dst_size = chunkSize
                        status = compression_stream_process(&stream, flags)
                        consumed = (inBuf.count - inOffset) - stream.src_size
                        produced = chunkSize - stream.dst_size
                    }
                }

                inOffset += consumed
                if produced > 0 {
                    try outFH.write(contentsOf: outBuf.prefix(produced))
                }
                if status == COMPRESSION_STATUS_END {
                    break
                }
                if status == COMPRESSION_STATUS_ERROR {
                    throw HealthExportError.invalidZip
                }
                if isEOF && produced == 0 && consumed == 0 {
                    break
                }
            }
        } else {
            throw HealthExportError.unsupportedCompression(target.method)
        }
    }

    private static func findEOCDOffset(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        for pos in stride(from: data.count - 22, through: 0, by: -1) {
            if readUInt32(data, pos) == 0x06054b50 {
                let commentLen = Int(readUInt16(data, pos + 20))
                if pos + 22 + commentLen == data.count {
                    return pos
                }
            }
        }
        return nil
    }

    private static func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt64(_ data: Data, _ offset: Int) -> UInt64 {
        UInt64(readUInt32(data, offset)) | (UInt64(readUInt32(data, offset + 4)) << 32)
    }
}

// MARK: - Streaming Apple Health export.xml Parser

private final class AppleHealthXMLParser: NSObject, XMLParserDelegate {
    private struct Sample {
        var date: Date
        var value: Double
    }

    private struct PendingWorkout {
        var type: String
        var start: Date
        var end: Date
        var energyKcal: Double?
    }

    private let cal = Calendar.current
    private let historyDays: Int
    private let detailedDays: Int

    private let today: Date
    private let first: Date
    private let end: Date
    private let rangeStart: Date
    private let detailStart: Date
    private let vo2Start: Date
    private let cutoff60Prefix: String
    private let cutoff180Prefix: String

    private let df: DateFormatter
    private let dobDF: DateFormatter

    private var age: Int?
    private var sex: Sex?

    private var sleepByNightSource: [Date: [String: [SleepSegment]]] = [:]
    private var hrvSamples: [Sample] = []
    private var rhrSamples: [Sample] = []
    private var respSamples: [Sample] = []
    private var tempSamples: [Sample] = []
    private var spo2Samples: [Sample] = []
    private var vo2Samples: [Sample] = []
    private var stepsByDaySource: [Date: [String: Double]] = [:]
    private var energyByDaySource: [Date: [String: Double]] = [:]
    private var hrBuckets: [Int: (sum: Double, count: Int)] = [:]
    private var workouts: [WorkoutSummary] = []
    private var currentWorkout: PendingWorkout?

    init(historyDays: Int, detailedDays: Int) {
        self.historyDays = historyDays
        self.detailedDays = detailedDays

        let today = cal.startOfDay(for: .now)
        self.today = today
        self.first = cal.date(byAdding: .day, value: -(historyDays - 1), to: today)!
        self.end = cal.date(byAdding: .day, value: 1, to: today)!
        self.rangeStart = first.addingTimeInterval(-9 * 3600)
        self.detailStart = cal.date(byAdding: .day, value: -(detailedDays - 1), to: today)!
        self.vo2Start = cal.date(byAdding: .day, value: -180, to: today)!

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        self.df = df

        let dobDF = DateFormatter()
        dobDF.locale = Locale(identifier: "en_US_POSIX")
        dobDF.dateFormat = "yyyy-MM-dd"
        self.dobDF = dobDF

        let cutoff60Date = cal.date(byAdding: .day, value: -(historyDays + 2), to: today)!
        let cutoff180Date = cal.date(byAdding: .day, value: -182, to: today)!
        self.cutoff60Prefix = dobDF.string(from: cutoff60Date)
        self.cutoff180Prefix = dobDF.string(from: cutoff180Date)
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch elementName {
        case "Me":
            if let dobStr = attributeDict["HKCharacteristicTypeIdentifierDateOfBirth"],
               let birth = dobDF.date(from: dobStr) {
                age = cal.dateComponents([.year], from: birth, to: .now).year
            }
            switch attributeDict["HKCharacteristicTypeIdentifierBiologicalSex"] {
            case "HKBiologicalSexFemale": sex = .female
            case "HKBiologicalSexMale": sex = .male
            case "HKBiologicalSexOther": sex = .other
            default: break
            }

        case "Record":
            guard let type = attributeDict["type"],
                  let startStr = attributeDict["startDate"],
                  startStr.count >= 10 else { return }

            let prefix = String(startStr.prefix(10))
            let isVO2 = (type == "HKQuantityTypeIdentifierVO2Max")
            if prefix < (isVO2 ? cutoff180Prefix : cutoff60Prefix) {
                return
            }

            if type == "HKCategoryTypeIdentifierSleepAnalysis" {
                guard let endStr = attributeDict["endDate"],
                      let rawVal = attributeDict["value"],
                      let stage = Self.sleepStage(from: rawVal),
                      let startDate = df.date(from: startStr),
                      let endDate = df.date(from: endStr),
                      startDate >= rangeStart && startDate < end else { return }
                let night = cal.startOfDay(for: startDate.addingTimeInterval(9 * 3600))
                let source = attributeDict["sourceName"] ?? "Apple Watch"
                sleepByNightSource[night, default: [:]][source, default: []]
                    .append(SleepSegment(stage: stage, start: startDate, end: endDate))
                return
            }

            guard let valueStr = attributeDict["value"],
                  let val = Double(valueStr),
                  let startDate = df.date(from: startStr) else { return }

            switch type {
            case "HKQuantityTypeIdentifierHeartRate":
                guard startDate >= detailStart && startDate < end else { return }
                let bucket = Int(startDate.timeIntervalSince1970 / 60.0)
                let cur = hrBuckets[bucket] ?? (0, 0)
                hrBuckets[bucket] = (cur.sum + val, cur.count + 1)

            case "HKQuantityTypeIdentifierHeartRateVariabilitySDNN":
                guard startDate >= rangeStart && startDate < end else { return }
                hrvSamples.append(Sample(date: startDate, value: val))

            case "HKQuantityTypeIdentifierRestingHeartRate":
                guard startDate >= first && startDate < end else { return }
                rhrSamples.append(Sample(date: startDate, value: val))

            case "HKQuantityTypeIdentifierRespiratoryRate":
                guard startDate >= rangeStart && startDate < end else { return }
                respSamples.append(Sample(date: startDate, value: val))

            case "HKQuantityTypeIdentifierOxygenSaturation":
                guard startDate >= rangeStart && startDate < end else { return }
                let norm = val > 1.5 ? val / 100.0 : val
                spo2Samples.append(Sample(date: startDate, value: norm))

            case "HKQuantityTypeIdentifierAppleSleepingWristTemperature":
                guard startDate >= rangeStart && startDate < end else { return }
                let unit = attributeDict["unit"] ?? ""
                let celsius = unit.contains("F") ? (val - 32.0) * 5.0 / 9.0 : val
                tempSamples.append(Sample(date: startDate, value: celsius))

            case "HKQuantityTypeIdentifierVO2Max":
                guard startDate >= vo2Start && startDate < end else { return }
                vo2Samples.append(Sample(date: startDate, value: val))

            case "HKQuantityTypeIdentifierStepCount":
                guard startDate >= first && startDate < end else { return }
                let day = cal.startOfDay(for: startDate)
                let source = attributeDict["sourceName"] ?? "Unknown"
                stepsByDaySource[day, default: [:]][source, default: 0] += val

            case "HKQuantityTypeIdentifierActiveEnergyBurned":
                guard startDate >= first && startDate < end else { return }
                let unit = attributeDict["unit"] ?? "kcal"
                let kcal = (unit == "kJ") ? val / 4.184 : val
                let day = cal.startOfDay(for: startDate)
                let source = attributeDict["sourceName"] ?? "Unknown"
                energyByDaySource[day, default: [:]][source, default: 0] += kcal

            default:
                break
            }

        case "Workout":
            guard let type = attributeDict["workoutActivityType"],
                  let startStr = attributeDict["startDate"],
                  let endStr = attributeDict["endDate"],
                  startStr.count >= 10,
                  String(startStr.prefix(10)) >= cutoff60Prefix,
                  let startDate = df.date(from: startStr),
                  let endDate = df.date(from: endStr),
                  startDate >= first && startDate < end else { return }

            var kcal: Double?
            if let totalStr = attributeDict["totalEnergyBurned"], let rawKcal = Double(totalStr) {
                let unit = attributeDict["totalEnergyBurnedUnit"] ?? "kcal"
                kcal = (unit == "kJ") ? rawKcal / 4.184 : rawKcal
            }
            currentWorkout = PendingWorkout(type: type, start: startDate, end: endDate, energyKcal: kcal)

        case "WorkoutStatistics":
            guard currentWorkout != nil,
                  attributeDict["type"] == "HKQuantityTypeIdentifierActiveEnergyBurned",
                  let sumStr = attributeDict["sum"],
                  let rawSum = Double(sumStr) else { return }
            let unit = attributeDict["unit"] ?? "kcal"
            currentWorkout?.energyKcal = (unit == "kJ") ? rawSum / 4.184 : rawSum

        default:
            break
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName == "Workout", let w = currentWorkout {
            let info = Self.describeWorkout(w.type)
            workouts.append(WorkoutSummary(
                name: info.name,
                symbol: info.symbol,
                start: w.start,
                end: w.end,
                isStrength: info.strength,
                energyKcal: w.energyKcal
            ))
            currentWorkout = nil
        }
    }

    func buildBundle() -> ImportedHealthBundle {
        let nights: [Date: SleepSession] = sleepByNightSource.compactMapValues { sources in
            let best = sources.values.max { a, b in
                let sa = SleepSession(segments: a), sb = SleepSession(segments: b)
                return (sa.hasStages ? 1 : 0, sa.asleep) < (sb.hasStages ? 1 : 0, sb.asleep)
            }
            guard let best, !best.isEmpty else { return nil }
            let session = SleepSession(segments: best.sorted { $0.start < $1.start })
            return session.asleep > 2 * 3600 ? session : nil
        }

        hrvSamples.sort { $0.date < $1.date }
        rhrSamples.sort { $0.date < $1.date }
        respSamples.sort { $0.date < $1.date }
        tempSamples.sort { $0.date < $1.date }
        spo2Samples.sort { $0.date < $1.date }
        vo2Samples.sort { $0.date < $1.date }
        workouts.sort { $0.start < $1.start }

        let hrAll = hrBuckets.keys.sorted().map { bucket in
            let item = hrBuckets[bucket]!
            return HeartRatePoint(
                date: Date(timeIntervalSince1970: Double(bucket) * 60.0),
                bpm: item.sum / Double(item.count)
            )
        }

        var days: [RawDay] = []
        for offset in 0..<historyDays {
            let day = cal.date(byAdding: .day, value: offset, to: first)!
            let next = cal.date(byAdding: .day, value: 1, to: day)!
            var raw = RawDay(date: day)
            raw.sleep = nights[day]

            let window: ClosedRange<Date> = raw.sleep.map { $0.start...$0.end } ?? day...day.addingTimeInterval(8 * 3600)
            raw.hrv = mean(hrvSamples.filter { window.contains($0.date) }.map(\.value))
            raw.respiratoryRate = mean(respSamples.filter { window.contains($0.date) }.map(\.value))
            raw.spo2 = mean(spo2Samples.filter { window.contains($0.date) }.map(\.value))
            raw.wristTemperature = tempSamples.last { $0.date >= day.addingTimeInterval(-9 * 3600) && $0.date < next }?.value
            raw.restingHR = rhrSamples.last { $0.date >= day && $0.date < next }?.value
            raw.vo2Max = vo2Samples.last { $0.date < next }?.value
            raw.steps = Self.dedupDayTotal(stepsByDaySource[day] ?? [:])
            raw.activeEnergy = Self.dedupDayTotal(energyByDaySource[day] ?? [:])
            raw.workouts = workouts.filter { $0.start >= day && $0.start < next }
            raw.heartRate = hrAll.filter { $0.date >= day && $0.date < next }
            days.append(raw)
        }

        return ImportedHealthBundle(days: days, age: age, sex: sex, importedAt: .now)
    }

    private func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private static func dedupDayTotal(_ bySource: [String: Double]) -> Double {
        guard !bySource.isEmpty else { return 0 }
        let watchSources = bySource.filter { $0.key.lowercased().contains("watch") }
        if !watchSources.isEmpty {
            return watchSources.values.reduce(0, +)
        }
        return bySource.values.max() ?? 0
    }

    private static func sleepStage(from value: String) -> SleepStage? {
        switch value {
        case "HKCategoryValueSleepAnalysisInBed": return nil
        case "HKCategoryValueSleepAnalysisAwake": return .awake
        case "HKCategoryValueSleepAnalysisAsleepREM": return .rem
        case "HKCategoryValueSleepAnalysisAsleepCore": return .core
        case "HKCategoryValueSleepAnalysisAsleepDeep": return .deep
        default:
            return value.contains("Asleep") ? .asleep : nil
        }
    }

    private static func describeWorkout(_ type: String) -> (name: String, symbol: String, strength: Bool) {
        switch type {
        case "HKWorkoutActivityTypeRunning": return ("Koşu", "figure.run", false)
        case "HKWorkoutActivityTypeWalking": return ("Yürüyüş", "figure.walk", false)
        case "HKWorkoutActivityTypeCycling": return ("Bisiklet", "figure.outdoor.cycle", false)
        case "HKWorkoutActivityTypeSwimming": return ("Yüzme", "figure.pool.swim", false)
        case "HKWorkoutActivityTypeHiking": return ("Doğa Yürüyüşü", "figure.hiking", false)
        case "HKWorkoutActivityTypeYoga": return ("Yoga", "figure.yoga", false)
        case "HKWorkoutActivityTypeRowing": return ("Kürek", "figure.rower", false)
        case "HKWorkoutActivityTypeElliptical": return ("Eliptik", "figure.elliptical", false)
        case "HKWorkoutActivityTypeHighIntensityIntervalTraining": return ("HIIT", "figure.highintensity.intervaltraining", false)
        case "HKWorkoutActivityTypeTraditionalStrengthTraining": return ("Kuvvet", "figure.strengthtraining.traditional", true)
        case "HKWorkoutActivityTypeFunctionalStrengthTraining": return ("Fonksiyonel", "figure.strengthtraining.functional", true)
        case "HKWorkoutActivityTypeCoreTraining": return ("Core", "figure.core.training", true)
        case "HKWorkoutActivityTypeCrossTraining": return ("Cross Training", "figure.cross.training", true)
        case "HKWorkoutActivityTypeSoccer": return ("Futbol", "figure.soccer", false)
        case "HKWorkoutActivityTypeBasketball": return ("Basketbol", "figure.basketball", false)
        case "HKWorkoutActivityTypeTennis": return ("Tenis", "figure.tennis", false)
        case "HKWorkoutActivityTypeBoxing": return ("Boks", "figure.boxing", false)
        case "HKWorkoutActivityTypeMartialArts": return ("Dövüş Sporları", "figure.martial.arts", false)
        case "HKWorkoutActivityTypeDance", "HKWorkoutActivityTypeSocialDance", "HKWorkoutActivityTypeCardioDance":
            return ("Dans", "figure.dance", false)
        case "HKWorkoutActivityTypePilates": return ("Pilates", "figure.pilates", false)
        case "HKWorkoutActivityTypeStairClimbing", "HKWorkoutActivityTypeStairs":
            return ("Merdiven", "figure.stairs", false)
        case "HKWorkoutActivityTypeMindAndBody", "HKWorkoutActivityTypeFlexibility":
            return ("Mobilite", "figure.flexibility", false)
        default: return ("Antrenman", "figure.mixed.cardio", false)
        }
    }
}
