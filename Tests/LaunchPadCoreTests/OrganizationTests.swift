import Testing
import Foundation
import CoreGraphics
@testable import LaunchPadCore

private let organizationGrid = GridSpec(columns: 4, rows: 3)

@Suite struct OrganizationTests {
    @Test func createsNamedUtilitiesFolderWithoutLosingApps() {
        let scan = (1...6).map { scanned("Utility \($0)", path: "/System/Applications/Utilities/Utility \($0).app") }
        var layout = Layout.alphabetical(from: scan, grid: organizationGrid)
        let ids = scan.prefix(4).compactMap { item in layout.apps.values.first { $0.path == item.path }?.id }
        let folderID = layout.groupApps(ids, name: "Utilitários", grid: organizationGrid)

        #expect(folderID != nil)
        #expect(layout.folders[folderID!]?.name == "Utilitários")
        #expect(layout.folders[folderID!]?.appIDs == ids)
        #expect(layout.placedAppCount == 6)
        #expect(layout.validate(grid: organizationGrid).isEmpty)
    }

    @Test func sortsOneFolderByNameOnly() {
        let scan = [scanned("Zebra"), scanned("Alpha"), scanned("Mango"), scanned("Beta")]
        var layout = Layout.alphabetical(from: scan, grid: organizationGrid)
        let byName = { (n: String) in layout.apps.values.first { $0.displayName == n }!.id }
        let ids = [byName("Zebra"), byName("Mango"), byName("Alpha")]
        let folderID = layout.groupApps(ids, name: "Pasta", grid: organizationGrid)!
        let changed = layout.sortFolderByName(folderID, grid: organizationGrid)
        #expect(changed)
        #expect(layout.folders[folderID]?.appIDs.compactMap { layout.apps[$0]?.displayName } == ["Alpha", "Mango", "Zebra"])
        let again = layout.sortFolderByName(folderID, grid: organizationGrid)
        #expect(!again)   // já ordenada
        #expect(layout.validate(grid: organizationGrid).isEmpty)
    }

    @Test func reorganizationSortsAndFillsAcrossPages() {
        let scan = [scanned("Zebra"), scanned("Alpha"), scanned("Mango"), scanned("Beta"), scanned("Lima")]
        var layout = Layout.alphabetical(from: Array(scan.reversed()), grid: organizationGrid)
        layout.reorganize(by: .name, ascending: true, grid: organizationGrid)

        #expect(layout.pages.count == 1)
        #expect(names(layout) == [["Alpha", "Beta", "Lima", "Mango", "Zebra"]])
        #expect(layout.validate(grid: organizationGrid).isEmpty)
    }

    @Test func verticalGridHitTestingExtendsPastTheViewportRows() {
        let metrics = GridMetrics(container: CGSize(width: 800, height: 600), columns: 4, rows: 3)
        let slot = 16
        let frame = metrics.iconFrame(slot)
        #expect(metrics.verticalSlotIndex(at: CGPoint(x: frame.midX, y: frame.midY)) == slot)
    }
    @Test func mostUsedMovesAppsAcrossEveryPageAndIsIdempotent() {
        var layout = Layout.alphabetical(from: (1...32).map { scanned(String(format: "App %02d", $0)) }, grid: organizationGrid)
        let last = layout.pages.last!.slots.last!
        guard case .app(let id) = last else { return }
        layout.apps[id]?.launchCount = 50
        layout.reorganize(by: .frequency, ascending: LauncherSortMode.frequency.defaultAscending, grid: organizationGrid)
        #expect(layout.pages.first?.slots.first == .app(id))
        #expect(layout.placedAppCount == 32)
        #expect(layout.pages.count == 3)
        #expect(layout.validate(grid: organizationGrid).isEmpty)
        let once = layout
        layout.reorganize(by: .frequency, ascending: false, grid: organizationGrid)
        #expect(layout == once)
    }

    @Test func folderUsageIncludesEveryMemberAndSortsInsideOnRequest() {
        var layout = Layout.alphabetical(from: [scanned("Alpha"), scanned("Beta"), scanned("Gamma"), scanned("Zebra")], grid: organizationGrid)
        let ids = layout.pages[0].slots.compactMap { if case .app(let id) = $0 { id } else { nil } }
        let folder = layout.groupApps([ids[0], ids[3]], name: "Grupo", grid: organizationGrid)!
        layout.apps[ids[3]]?.launchCount = 20
        layout.apps[ids[1]]?.launchCount = 10
        layout.reorganize(by: .frequency, ascending: false, grid: organizationGrid, sortFolders: true)
        #expect(layout.pages[0].slots[0] == .folder(folder))
        #expect(layout.folders[folder]?.appIDs == [ids[3], ids[0]])
        #expect(layout.placedAppCount == 4)
        #expect(layout.validate(grid: organizationGrid).isEmpty)
    }

    @Test func recentAppsComeFirstAndManualOrderSurvives() {
        var layout = Layout.alphabetical(from: [scanned("Alpha"), scanned("Zebra")], grid: organizationGrid)
        guard case .app(let id) = layout.pages[0].slots[1] else { return }
        layout.apps[id]?.lastUsed = Date()
        layout.reorganize(by: .lastUsed, ascending: LauncherSortMode.lastUsed.defaultAscending, grid: organizationGrid)
        #expect(layout.pages[0].slots[0] == .app(id))
        let before = layout.pages.flatMap(\.slots)
        layout.reorganize(by: .manual, ascending: true, grid: organizationGrid)
        #expect(layout.pages.flatMap(\.slots) == before)
    }

    @Test func dockMigrationAndExplicitPreferenceRoundTrip() throws {
        let legacy = Data(#"{"showDockIcon":true,"gridColumns":8}"#.utf8)
        let migrated = try JSONDecoder().decode(LauncherSettings.self, from: legacy)
        #expect(!migrated.showDockIcon)
        #expect(migrated.gridColumns == 8)
        var explicit = migrated
        explicit.showDockIcon = true
        let restored = try JSONDecoder().decode(LauncherSettings.self, from: JSONEncoder().encode(explicit))
        #expect(restored.showDockIcon)
    }

    @Test func droppingOnAnotherAppCreatesFolderWithoutWaiting() {
        let metrics = GridMetrics(container: CGSize(width: 1100, height: 700), grid: organizationGrid)
        let target = UUID()
        var resolver = DropResolver()
        resolver.begin(page: 0, index: 0)
        let icon = metrics.iconFrame(1)
        let decision = resolver.update(point: CGPoint(x: icon.midX, y: icon.midY), page: 0,
            slots: [.app(target)], metrics: metrics, canMerge: true, now: 0, isDrop: true)
        #expect(decision == .createFolder(page: 0, targetApp: target))
    }

    @Test func logoChoiceMigratesOldPreferencesAndPersistsNewStyles() throws {
        let legacy = try JSONDecoder().decode(LauncherSettings.self, from: Data(#"{"iconAppearance":"dark"}"#.utf8))
        #expect(legacy.logoStyle == .lp)
        #expect(legacy.iconAppearance == .dark)
        for style in LauncherLogoStyle.allCases {
            var settings = legacy
            settings.logoStyle = style
            let reloaded = try JSONDecoder().decode(LauncherSettings.self, from: JSONEncoder().encode(settings))
            #expect(reloaded == settings)
        }
        #expect(legacy.onboardingDone)          // instalação antiga não vê as boas-vindas
        #expect(legacy.sortOnOpen)
        #expect(!LauncherSettings().onboardingDone)
        var changed = legacy
        changed.sortOnOpen = false
        changed.onboardingDone = false
        let back = try JSONDecoder().decode(LauncherSettings.self, from: JSONEncoder().encode(changed))
        #expect(!back.sortOnOpen && !back.onboardingDone)
        #expect(LauncherLogoStyle.lp.resourceName(dark: true) == "LogoLPDark")
        #expect(LauncherLogoStyle.lp.resourceName(dark: false) == "LogoLPLight")
        for old in ["classic", "colorful", "purple"] {
            let migrated = try JSONDecoder().decode(LauncherSettings.self, from: Data(#"{"logoStyle":"\#(old)"}"#.utf8))
            #expect(migrated.logoStyle == .lp)
        }
    }

}
