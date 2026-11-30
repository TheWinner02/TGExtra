import Foundation

@main
private struct ProductionCleanTests {
    static func main() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        func read(_ path: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        let settings = try read("Sources/tgapi/UI/TGExtra.m")
        let debugMarkers = ["avatarDiagnosticLabel", "TGDiagnosticSummary", "TGScheduleSummary",
                            "DIAGNOSTIC_LOG_AVAILABLE", "MANUAL_READ_DIAGNOSTIC", "RECENT_RPC"]
        for marker in debugMarkers {
            precondition(!settings.contains(marker), "Debug UI returned: \(marker)")
        }
        let diagnosticKeys = ["TGExtraAutomaticScheduleStatus", "TGExtraAutomaticScheduleRecentIds",
                              "TGExtraDefaultSilentStatus", "TGExtraManualReadStatus",
                              "TGExtraAdsStatus", "TGExtraRetainedMessageStatus"]
        let console = try NSRegularExpression(pattern: #"\b(?:NSLog|NSLogv|print|debugPrint|printf|fprintf|os_log)\s*\("#)
        let sources = FileManager.default.enumerator(at: root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil)!
        for case let file as URL in sources where ["m", "xm", "swift", "h"].contains(file.pathExtension) {
            let text = try String(contentsOf: file, encoding: .utf8)
            precondition(console.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil,
                         "Runtime console logging returned in \(file.lastPathComponent)")
            for key in diagnosticKeys {
                precondition(!text.contains(key), "Persistent diagnostic state returned: \(key)")
            }
            precondition(!text.contains("<<<<<<<") && !text.contains(">>>>>>>"), "Unresolved merge: \(file.path)")
        }
        let logger = try read("Sources/tgapi/Logger/Logger.m")
        for writer in ["NSFileHandle", "NSFileManager", "logFilePath", "dispatch_async", "writeData"] {
            precondition(!logger.contains(writer), "File logging returned: \(writer)")
        }
        precondition(logger.contains("decompressGzip("), "Functional gzip decoder was removed with the logger")
        let featureTitles = ["DISABLE_ALL_ADS_TITLE", "ENABLE_SAVING_PROTECTED_CONTENT_TITLE",
                             "ANTI_REVOKE_TITLE", "RETAINED_ARCHIVE_TITLE", "CLEAR_RETAINED_MESSAGES_TITLE",
                             "ANTI_SELF_DESTRUCT_TITLE", "ANTI_SCREENSHOT_TITLE", "CONFIRM_CALLS_TITLE",
                             "HIDE_STORIES_TITLE", "AUTOMATIC_SCHEDULE_TITLE", "DEFAULT_SILENT_MESSAGES_TITLE",
                             "REVEAL_SPOILERS_TITLE", "MANUAL_READ_HINT"]
        for key in featureTitles {
            precondition(settings.contains("TGLoc(@\"\(key)\")"), "Feature missing from production settings: \(key)")
        }
        precondition(settings.contains("loadAccountAvatarForUI:self") && settings.contains("TW02PNG"), "Account avatar or fallback missing")
        precondition(settings.contains("CLEAR_RETAINED_MESSAGES_CONFIRM") && settings.contains("UIAlertActionStyleDestructive"), "Cleanup confirmation missing")
        let archive = try read("Sources/tgapi/UI/RetainedArchiveController.swift")
        precondition(archive.contains("clearChat") && archive.contains("cleanConfirm"), "Per-chat cleanup or confirmation missing")
        let manual = try read("Sources/tgapi/ManualReadTransport.m")
        precondition(manual.contains("MANUAL_READ_UNVERIFIED") && manual.contains("MANUAL_READ_SERVER_ERROR"), "Useful failure warnings missing")
        let workflow = try read(".github/workflows/build.yml")
        precondition(workflow.contains("branches: [main, dev]"), "Production CI does not cover both branches")
        print("Production settings, silent runtime, feature inventory and workflow checks passed")
    }
}
