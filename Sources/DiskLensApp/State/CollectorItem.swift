import CleanerKit
import Foundation

struct CollectorItem: Identifiable, Hashable {
    let id: String
    let displayName: String
    let subtitle: String
    let url: URL
    let sizeBytes: Int64
    let riskLevel: RiskLevel
    let deleteContentsOnly: Bool
    let isRunningAppWarning: Bool

    init(
        id: String,
        displayName: String,
        subtitle: String,
        url: URL,
        sizeBytes: Int64,
        riskLevel: RiskLevel,
        deleteContentsOnly: Bool,
        isRunningAppWarning: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.subtitle = subtitle
        self.url = url
        self.sizeBytes = sizeBytes
        self.riskLevel = riskLevel
        self.deleteContentsOnly = deleteContentsOnly
        self.isRunningAppWarning = isRunningAppWarning
    }
}
