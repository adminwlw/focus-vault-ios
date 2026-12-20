import Foundation

enum FocusPhase: String, Codable {
    case idle
    case running
    case paused
    case finished
}

struct FocusTimerState: Codable, Equatable {
    static let defaultMinutes = 25
    static let maximumMinutes = 24 * 60
    var taskName = "计时"
    var plannedSeconds = FocusTimerState.defaultMinutes * 60
    var remainingWhenPaused = FocusTimerState.defaultMinutes * 60
    var endDate: Date?
    var startedAt: Date?
    var phase: FocusPhase = .idle
    var sessionID: UUID?

    // Only an unfinished timer owns a duration across launches.
    var displayMinutes: Int {
        switch phase {
        case .running, .paused: return max(1, plannedSeconds / 60)
        case .idle, .finished: return Self.defaultMinutes
        }
    }

    static func minutes(from input: String) -> Int? {
        guard (1...4).contains(input.utf8.count),
              input.utf8.allSatisfy({ (48...57).contains($0) }),
              let value = Int(input), (1...maximumMinutes).contains(value) else { return nil }
        return value
    }
}

struct FocusSession: Codable, Identifiable, Equatable {
    enum Outcome: String, Codable {
        case completed
        case endedEarly
    }

    let id: UUID
    let taskName: String
    let startedAt: Date
    let endedAt: Date
    let plannedSeconds: Int
    let focusedSeconds: Int
    let outcome: Outcome
}

enum VaultMediaKind: String, Codable, Sendable {
    case photo
    case video
}

struct VaultItem: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var originalName: String
    var importedAt: Date
    var capturedAt: Date?
    var mediaKind: VaultMediaKind
    var byteCount: Int
    var albumName: String?
    var isFavorite: Bool
    var deletedAt: Date?
    var displayName: String? = nil
    var note: String? = nil
    var contentDigest: String? = nil
    var sourceIdentifier: String? = nil
    var originalState: OriginalState? = nil
    var originalCheckedAt: Date? = nil
    var videoDuration: Double? = nil
    var isChunked: Bool? = nil
    var isAlbumCover: Bool? = nil

    var title: String { displayName?.isEmpty == false ? displayName! : originalName }
    var originalStatus: String {
        switch originalState {
        case .retained: return L("已选择保留系统原件")
        case .kept: return L("系统原件仍在照片库")
        case .deletionSucceeded: return L("系统删除请求已完成（上次处理结果）")
        case .notInLibrary: return L("来自相机或文件，无关联的系统照片原件")
        default: return L("系统原件状态未确认")
        }
    }
    var remainingTrashDays: Int {
        guard let deletedAt else { return 30 }
        let days = ceil(deletedAt.addingTimeInterval(30 * 86_400).timeIntervalSinceNow / 86_400)
        return days.isFinite ? Int(max(0, min(30, days))) : 0
    }
}

enum OriginalState: String, Codable, Sendable {
    case kept, deletionSucceeded, notInLibrary, unknown, retained
}

struct VaultImportResult {
    var importedIDs: [UUID] = []
    var duplicateIDs: [UUID] = []
    var failures: [String] = []
    var cancelled = false

    var canRequestAutomaticDeletion: Bool {
        !cancelled && !importedIDs.isEmpty
    }

    func targets(in items: [VaultItem]) -> Set<UUID> {
        let imported = Set(importedIDs)
        return Set(items.filter {
            imported.contains($0.id) && $0.deletedAt == nil && $0.sourceIdentifier?.isEmpty == false
                && $0.originalState == .kept && $0.contentDigest != nil
        }.map(\.id))
    }

    mutating func mergeRetry(_ retry: VaultImportResult) {
        importedIDs += retry.importedIDs
        duplicateIDs += retry.duplicateIDs
        failures = retry.failures
        cancelled = retry.cancelled
    }
}

struct OriginalRemovalReport {
    var deleted = 0
    var skipped: [String] = []

    mutating func skip(_ item: VaultItem, _ reason: String) {
        skipped.append(item.title + " · " + L(reason))
    }
}

struct VaultImportProgress {
    var total = 0
    var completed = 0
    var currentName = L("准备导入")
    var cancelling = false
}

enum VaultDateScope: String, CaseIterable, Identifiable {
    case all = "全部日期", week = "最近 7 天", month = "最近 30 天", year = "今年"
    var id: Self { self }
}

extension VaultItem {
    func matches(query: String, dateScope: VaultDateScope, day: Date? = nil, now: Date = Date()) -> Bool {
        let date = capturedAt ?? importedAt
        let calendar = Calendar.current
        if let day, !calendar.isDate(date, inSameDayAs: day) { return false }
        switch dateScope {
        case .all: break
        case .week, .month:
            let days = dateScope == .week ? 7 : 30
            guard let cutoff = calendar.date(byAdding: .day, value: -days, to: now), date >= cutoff else { return false }
        case .year:
            guard calendar.component(.year, from: date) == calendar.component(.year, from: now) else { return false }
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return [title, originalName, note ?? "", albumName ?? "", formatter.string(from: date)]
            .contains { $0.localizedCaseInsensitiveContains(needle) }
    }
}

struct VaultIndex: Codable, Sendable {
    var version = 4
    var installationID: Data? = nil
    var items: [VaultItem]
    var albums: [String]
}

