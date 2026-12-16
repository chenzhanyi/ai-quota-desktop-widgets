import Foundation

/// 正式版與開發驗收版的隔離設定。開發版由 `AIQUOTA_VARIANT=dev ./build.sh` 產生，
/// 使用獨立 Bundle ID、設定資料夾與任務膠囊通道，不會讀寫正式版的設定或執行線上更新。
enum AppVariant {
    static let identifier: String = (Bundle.main.object(forInfoDictionaryKey: "AIQuotaVariant") as? String) ?? ""
    static var isDevelopment: Bool { identifier == "dev" }
    /// Public builds check GitHub Releases. They must never execute a fetched build.sh.
    static var isDistribution: Bool { identifier == "distribution" }
    /// ~/Library/Application Support 底下的資料夾名稱
    static var supportFolderName: String { isDevelopment ? "AIQuota-Dev" : "AIQuota" }

    static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent(supportFolderName, isDirectory: true)
    }
}
