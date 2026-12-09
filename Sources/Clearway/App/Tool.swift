import SwiftUI

enum ToolSection: String, CaseIterable {
    case home = ""
    case storage = "Storage"
    case declutter = "Declutter"
    case health = "Mac health"
    case protection = "Protection"
}

/// Every page in the sidebar. Each case maps to one view file under Features/.
enum Tool: String, CaseIterable, Identifiable, Hashable {
    case overview, smartCare, activity
    case cleanUp, systemData, storageMap
    case uninstaller, largeFiles, duplicates, similarPhotos, cloud
    case performance, maintenance, updates, extensions
    case security, malware, permissions, privacy, shredder

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .smartCare: return "Smart Care"
        case .activity: return "My Activity"
        case .cleanUp: return "Clean Up"
        case .systemData: return "System Data"
        case .storageMap: return "Storage Map"
        case .uninstaller: return "Uninstaller"
        case .largeFiles: return "Large & Old Files"
        case .duplicates: return "Duplicates"
        case .similarPhotos: return "Similar Photos"
        case .cloud: return "Cloud Cleanup"
        case .performance: return "Performance"
        case .maintenance: return "Maintenance"
        case .updates: return "Updates"
        case .extensions: return "Extensions"
        case .security: return "Security"
        case .malware: return "Malware Removal"
        case .permissions: return "App Permissions"
        case .privacy: return "Privacy"
        case .shredder: return "Shredder"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .smartCare: return "sparkles"
        case .activity: return "chart.xyaxis.line"
        case .cleanUp: return "trash"
        case .systemData: return "questionmark.folder"
        case .storageMap: return "square.grid.3x3"
        case .uninstaller: return "square.grid.2x2"
        case .largeFiles: return "doc.text.magnifyingglass"
        case .duplicates: return "square.on.square"
        case .similarPhotos: return "photo.on.rectangle.angled"
        case .cloud: return "icloud"
        case .performance: return "speedometer"
        case .maintenance: return "wrench.and.screwdriver"
        case .updates: return "arrow.down.circle"
        case .extensions: return "puzzlepiece.extension"
        case .security: return "checkmark.shield"
        case .malware: return "ladybug"
        case .permissions: return "hand.raised.square"
        case .privacy: return "hand.raised"
        case .shredder: return "scissors"
        }
    }

    var section: ToolSection {
        switch self {
        case .overview, .smartCare, .activity: return .home
        case .cleanUp, .systemData, .storageMap: return .storage
        case .uninstaller, .largeFiles, .duplicates, .similarPhotos, .cloud: return .declutter
        case .performance, .maintenance, .updates, .extensions: return .health
        case .security, .malware, .permissions, .privacy, .shredder: return .protection
        }
    }

    /// Type-erased on purpose: a 20-way `some View` switch nests so deeply that
    /// resolving its type metadata at launch overflows the main thread's stack.
    @MainActor
    var view: AnyView {
        switch self {
        case .overview: return AnyView(OverviewView())
        case .smartCare: return AnyView(SmartCareView())
        case .activity: return AnyView(ActivityView())
        case .cleanUp: return AnyView(CleanUpView())
        case .systemData: return AnyView(SystemDataView())
        case .storageMap: return AnyView(StorageMapView())
        case .uninstaller: return AnyView(UninstallerView())
        case .largeFiles: return AnyView(LargeFilesView())
        case .duplicates: return AnyView(DuplicatesView())
        case .similarPhotos: return AnyView(SimilarPhotosView())
        case .cloud: return AnyView(CloudCleanupView())
        case .performance: return AnyView(PerformanceView())
        case .maintenance: return AnyView(MaintenanceView())
        case .updates: return AnyView(UpdatesView())
        case .extensions: return AnyView(ExtensionsView())
        case .security: return AnyView(SecurityView())
        case .malware: return AnyView(MalwareView())
        case .permissions: return AnyView(PermissionsView())
        case .privacy: return AnyView(PrivacyView())
        case .shredder: return AnyView(ShredderView())
        }
    }
}
