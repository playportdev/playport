// SPDX-License-Identifier: GPL-3.0-or-later
// A game's page (docs/design/2026-09-28-gamepad-ui/Game.dc.html,
// GameInstall.dc.html), opened from the Library or Home over the grid: the
// hero art filling the screen behind it (drawn by the shell, PageArt), the name, the developer and controller
// support, then the buttons, all on the focus ring:
//
// - installed: Play (A), the achievements count, Options (X), Update when
//   Steam has a newer build on the install's branch; a running update or
//   repair takes Play's place with its progress, Pause and Cancel;
// - not installed: Install with the size (Resume or Discard a stopped
//   download), and Version (X) when Steam lists betas; a Battle.net product
//   (PLA-519) Install with its download size and Region (X), the store
//   region picker, its Install refused up front when the space it needs is
//   not free.
//
// At the right a card of facts: last played, cloud saves and the size on the
// phone, or the download size, the version and the achievements. Under the
// buttons one or two lines say what stands in the way of a Play (another game
// ran in this process, the memory limit, a download that pauses) and whether a
// controller is connected; an installed Battle.net copy's ban-risk notice
// (PLA-514), which its first Play asks the player to accept.
//
// Game options (GameOptions.dc.html) is a panel over the dimmed page: the
// game's resolution, frame rate limit and Direct3D, each "Default · X" until
// changed and marked when changed (PlayportKit OptionValue; LaunchSettings
// inherits game, then Settings, then 720p, 60 fps and DXMT), launch arguments
// on the controller keyboard; then the version, cloud saves (and the
// Cloud save conflict screen when they conflict), check game files (and Repair), achievements (a list over the
// panel), report a problem (a share sheet with a zip of the logs) and uninstall. Y puts
// the ringed setting back to its default. A dev build adds a Developer
// section: FEX's memory ordering, block size and x87 precision over the game's
// profile (FEXProfile), which steam_api the game loads, and the build facts.
//
// Play is refused, with the reason, once this process has run a title (one
// runtime per process). A release build words failures without internals
// (decision 0009). A dev build's `open:ID#SECTION` opens the options at a
// section (graphics, game, files, developer, ordering, steam).

import BattleNetClientKit
import GameController
import HostIOKit
import GOGClientKit
import EpicClientKit
import PlayportKit
import SteamClientKit
import SwiftUI
import UIKit
#if !PLAYPORT_RELEASE
import XboxClientKit  // the dev app's Xbox copies (decision 0181); release has no such package
#endif

/// What X does on the game page now, for the shell's footer (AppShell.gamePageHints).
@MainActor
final class GamePageState: ObservableObject {
    static let shared = GamePageState()

    struct Action {
        let label: String
        let action: () -> Void
    }

    @Published var x: Action?
}

struct GameDetailView: View {
    let ref: GameRef
    @EnvironmentObject private var steam: SteamAccountModel

    var body: some View { GameDetailPage(ref: ref, installs: steam.installs) }
}

private struct GameDetailPage: View {
    let ref: GameRef
    @ObservedObject var installs: Downloads
    @EnvironmentObject private var model: SteamAccountModel
    @ObservedObject private var library = LibraryModel.shared
    @ObservedObject private var launch = TitleLaunch.shared
    @ObservedObject private var launchSettings = LaunchSettingsStore.shared
    @ObservedObject private var navigation = AppNavigation.shared
    @ObservedObject private var focus = PadFocus.shared
    @ObservedObject private var gog = GOGAccount.shared
    @ObservedObject private var epic = EpicAccount.shared
    @ObservedObject private var bnet = BattleNetStore.shared
    @ObservedObject private var bnetInstalled = BattleNetInstalled.shared
    #if !PLAYPORT_RELEASE
    @ObservedObject private var xbox = XboxInstalls.shared
    @ObservedObject private var xboxGames = XboxGames.shared
    @ObservedObject private var xboxAddOns = XboxGameAddOns.shared
    @ObservedObject private var xboxUpdates = XboxUpdates.shared
    @ObservedObject private var xboxLapses = XboxLapses.shared
    #endif
    @State private var playError: String?
    @State private var controllers = GCController.controllers().count
    @State private var stageOnDisk = false
    /// The version picker's choice; nil until the player picks one.
    @State private var pickedBranch: String?
    /// Which steam_api the game's folder holds now (SteamAPISwap), read off the main thread.
    @State private var steamAPIState: SteamAPISwap.State?
    /// Its executables wrapped in Steam's DRM (SteamStub), and whether it is off them.
    @State private var steamStubs: [SteamStub.Site] = []

    /// The game in C:\Games, if it is there now.
    private var installed: InstalledTitle? {
        switch ref {
        case let .title(id): library.title(id)
        case let .steam(app): library.catalog.titles.first { $0.appID == app }
        case let .store(key): library.catalog.titles.first { $0.key == key }
        }
    }

    private var appID: UInt32? {
        switch ref {
        case let .title(id): installed?.appID ?? Self.appID(fromTitleID: id)
        case let .steam(app): app
        case let .store(key): key.steamAppID
        }
    }

    /// The game's store identity (decision 0057): what its download and art key on.
    private var key: StoreGameKey? {
        if let installed { return installed.key }
        switch ref {
        case let .title(id): return StoreGameKey(titleID: id)
        case let .steam(app): return .steam(app)
        case let .store(key): return key
        }
    }

    /// `app-367520` names Steam app 367520 (InstalledTitle.id), so an
    /// uninstalled title's page still finds its Steam game.
    private static func appID(fromTitleID id: String) -> UInt32? {
        id.hasPrefix("app-") ? UInt32(id.dropFirst(4)) : nil
    }

    /// The paired account's copy of the game, if it owns it.
    private var game: SteamGame? { appID.flatMap { app in model.games.first { $0.id == app } } }

    private var job: Downloads.Job? { key.flatMap { installs.jobs[$0] } }

    /// The Steam branches this game can be downloaded from, public first.
    private var branches: [Branch] { game?.info.depots.installableBranches ?? [] }

    /// The cohort's build, when one of the branches carries it (The Witcher 3's
    /// D3D11 `classic`): the picker's preset, not marked.
    private var cohortBranch: String? {
        guard let app = appID, let build = LibraryModel.cohort.titles.first(where: { $0.appID == app })?.buildID else { return nil }
        return branches.first { $0.buildID == build }?.name
    }

    /// The picker's choice, else the install's branch, else the cohort's, else public.
    private var selectedBranch: String {
        pickedBranch ?? installed?.branch ?? (installed == nil ? cohortBranch : nil) ?? Branch.publicName
    }

    private var name: String { installed?.name ?? game?.info.name ?? gogGame?.title ?? epicGame?.title ?? bnetProduct?.name ?? xboxTitle ?? "" }

    /// The GOG listing of this game, when GOG is signed in and owns it.
    private var gogGame: GOGGame? { key.flatMap { $0.store == .gog ? gog.game($0.id) : nil } }

    private var canDownloadGOG: Bool { gog.state == .signedIn && !installs.suspended }

    /// The Epic listing of this game, when Epic is signed in and owns it.
    private var epicGame: EpicGame? { key.flatMap { $0.store == .epic ? epic.game($0.id) : nil } }

    private var canDownloadEpic: Bool { epic.state == .signedIn && !installs.suspended }

    /// A Battle.net product not installed: the store offers it (no sign-in).
    private var bnetProduct: BattleNetProduct? { installed == nil ? key.flatMap { bnet.offered($0) } : nil }

    /// An installed Battle.net product: its region and language change on the page (PLA-520).
    private var installedBnet: BattleNetProduct? {
        installed.flatMap { $0.store == .battlenet && $0.source == .installed ? BattleNet.product($0.key) : nil }
    }

    #if !PLAYPORT_RELEASE
    /// The Xbox account's copy of this game, when Xbox is signed in and lists it (dev only).
    private var xboxCopy: XboxLibraryCopy? { key.flatMap { $0.store == .xbox ? xboxGames.game($0.id) : nil } }
    private var xboxTitle: String? { xboxCopy?.title }
    #else
    private var xboxTitle: String? { nil }
    #endif

    private var stats: UserStatsSnapshot? { appID.flatMap { model.userStats[$0]?.steam } }

    var body: some View {
        let t = installed, g = game
        Group {
            if t == nil, g == nil, gogGame == nil, epicGame == nil, bnetProduct == nil, xboxTitle == nil {
                VStack(spacing: 8) {
                    Text(PlayportText.choose("Not installed", zhHans: "未安装")).font(PP.display(28)).foregroundStyle(PP.text)
                    #if PLAYPORT_RELEASE
                    Text(PlayportText.choose("This game is no longer in Playport.", zhHans: "此游戏已从 Playport 移除。")).foregroundStyle(PP.muted)
                    #else
                    Text(PlayportText.choose("This game's folder is no longer in C:\\Games.", zhHans: "在 C:\\Games 中找不到此游戏的文件夹。")).foregroundStyle(PP.muted)
                    #endif
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                content(t, g)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { focus.reset(start: navigation.focusStart ?? primaryID) }
        .onDisappear { GamePageState.shared.x = nil }
    }

    // MARK: page

    private func content(_ t: InstalledTitle?, _ g: SteamGame?) -> some View {
        let panel = navigation.gamePanels.last
        return ZStack(alignment: .topLeading) {
            page(t, g)
                // Under a panel the page's controls leave the ring.
                .transformPreference(PadItemsKey.self) { if panel != nil { $0 = [:] } }
            if panel == .controller, let t {
                // The Controller page covers the whole page (ControllerMapping.dc.html).
                ControllerMapView(target: .game(t.id), context: name)
                    .transition(.move(edge: .trailing))
            } else if let panel {
                Color(hex: 0x05070A).opacity(0.72).ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { _ = navigation.back() }
                HStack(spacing: 0) {
                    if panel == .gyro, let t {
                        // Gyro aim's test area at the left, over the page's dimmed title (GyroAim.dc.html).
                        GyroTestArea(target: .game(t.id))
                            .frame(maxWidth: 330)
                            .padding(.leading, 24).padding(.trailing, 20).padding(.top, 70)
                            .padding(.bottom, AppShell.footerBottom + 36 + 12)
                    } else {
                        // The note sits low at the left, just above the footer the shell
                        // draws there (36 pt), clear of the page's dimmed title and
                        // subtitle (GameOptions.dc.html puts it under the title).
                        VStack(alignment: .leading) {
                            Spacer()
                            if panel == .options {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Circle().fill(PP.accent).frame(width: 7, height: 7)
                                    Text(PlayportText.choose("Changed for this game. The rest follow Settings.", zhHans: "已为此游戏单独设置，其余选项沿用全局设置。"))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .font(.system(size: 13)).foregroundStyle(PP.soft)
                                .padding(.bottom, AppShell.footerBottom + 36 + 12)
                            }
                        }
                        .allowsHitTesting(false)
                    }
                    Spacer(minLength: 0)
                    Group {
                        switch panel {
                        case .options: if let t { optionsPanel(t, g) }
                        case .achievements: achievementsPanel
                        case .gyro: if let t { GyroAimPanel(titleID: t.id, context: name) }
                        case .controller: EmptyView()
                        }
                    }
                    .frame(width: 410)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(PP.surface.ignoresSafeArea(edges: [.top, .trailing, .bottom]))
                    .overlay(alignment: .leading) { Rectangle().fill(PP.line).frame(width: 1).ignoresSafeArea(edges: [.top, .bottom]) }
                }
                .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeOut(duration: 0.15), value: panel)
        .task(id: job?.phase) { stageOnDisk = appID.map(installs.hasStageOnDisk) ?? false }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in
            controllers = GCController.controllers().count
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in
            controllers = GCController.controllers().count
        }
        .onChange(of: navigation.gamePanels) { old, new in panelsChanged(from: old, to: new) }
        .onChange(of: xKey(t), initial: true) { _, _ in updateX(t) }
        .task(id: t?.id) {
            if let t, t.store == .gog, t.source == .installed { await gog.checkUpdate(t.key.id) }
            if let t, t.store == .epic, t.source == .installed { await epic.checkUpdate(t.key.id) }
            #if !PLAYPORT_RELEASE
            if let t, t.store == .xbox, t.source == .installed { await xboxUpdates.check(t.key.id) }
            #endif
        }
        // A Battle.net product's sizes in its region and locale (again after the region picker).
        .task(id: bnetProduct.map { "\($0.code)/\(bnet.region($0).rawValue)" }) {
            if let p = bnetProduct { await bnet.loadSizes(p) }
        }
        // An installed Battle.net product's region and language, again after a language download.
        .task(id: installedBnet.map { "\($0.code)/\(job == nil)" }) {
            if let p = installedBnet { bnetInstalled.load(p) }
        }
        .task(id: navigation.pageSection) {
            // A dev build's `open:ID#SECTION`: the options, at that section.
            #if !PLAYPORT_RELEASE
            guard UIDriver.allowsDeferredNavigation else { return }
            #endif
            guard navigation.onGamePage, navigation.pageSection != nil, t != nil else { return }
            if let page = ["gyro": AppNavigation.GamePanel.gyro, "controller": .controller][navigation.pageSection ?? ""] {
                // Its Controls › Gyro aim or Controller page, over Game options.
                navigation.gamePanels = [.options, page]
                navigation.pageSection = nil
                return
            }
            if navigation.pageSection == "layout", let t {
                // Its Controls › Edit on-screen layout: the layout editor over the game's art.
                if navigation.gamePanels != [.options] { navigation.gamePanels = [.options] }
                navigation.pageSection = nil
                LayoutEditorSession.shared.openOverArt(titleID: t.id, title: name)
                return
            }
            if navigation.gamePanels != [.options] { navigation.gamePanels = [.options] }
        }
        // Again once a restore signs in: a page opened while it ran fetched nothing.
        .task(id: "\(t?.appID.map(String.init) ?? "-") \(launch.running) \(signedIn)") {
            guard let t, let app = t.appID else { return }
            await model.loadGameProfile(app)
            // Not while the game runs: its launch suspends Steam in this process,
            // and the next start of the app syncs the played game.
            if !launch.running {
                await model.syncStats(app)
                await model.syncCloud(app)
            }
            let root = LibraryModel.paths.games.appendingPathComponent(t.installDir, isDirectory: true)
            (steamAPIState, steamStubs) = await Task.detached(priority: .utility) {
                (SteamAPISwap.state(in: root), SteamStub.sites(in: root))
            }.value
        }
        .alert(PlayportText.choose("Can't start \(name)", zhHans: "无法启动 \(name)"), isPresented: Binding(get: { playError != nil }, set: { if !$0 { playError = nil } })) {
            Button(PlayportText.choose("OK", zhHans: "确定")) {}
        } message: {
            Text(playError ?? "")
        }
    }

    /// The page's hero art: Steam's app, else the installed title, else the store's game
    /// (GOG, Epic, Battle.net, Xbox). One step at a time: the `??` chain of all of them
    /// was too much for the type checker at -Onone.
    private func pageArt(_ t: InstalledTitle?, _ g: SteamGame?) -> PageArt? {
        if let g { return PageArt(appID: g.id, name: name, info: g.info) }
        if let t { return PageArt(appID: t.appID, name: t.name, info: nil, titleID: t.id, storeKey: t.key) }
        if let gg = gogGame { return PageArt(appID: nil, name: gg.title, info: nil, storeKey: StoreGameKey(store: .gog, id: gg.id)) }
        if let eg = epicGame { return PageArt(appID: nil, name: eg.title, info: nil, storeKey: StoreGameKey(store: .epic, id: eg.id)) }
        if let p = bnetProduct { return PageArt(appID: nil, name: p.name, info: nil, storeKey: BattleNet.key(p)) }
        if let title = xboxTitle, let key { return PageArt(appID: nil, name: title, info: nil, storeKey: key) }
        return nil
    }

    /// The page; under a panel only its art and name show (GameOptions.dc.html).
    private func page(_ t: InstalledTitle?, _ g: SteamGame?) -> some View {
        let under = !navigation.gamePanels.isEmpty
        return ZStack(alignment: .topLeading) {
            // The hero art fills the screen behind the page and its footer: the shell draws
            // it (PageArt), as the launch screen does, so on Play it does not change.
            Color.clear
                .preference(key: PageArtKey.self, value: pageArt(t, g))

            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(name).font(PP.display(48)).foregroundStyle(PP.text)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Group {
                        if let line = subtitle(t, g) {
                            Text(line).font(.system(size: 13)).foregroundStyle(PP.soft)
                        }
                        // One row of buttons that wraps rather than squeezing a label to a letter.
                        PageButtonRows {
                            if let t { installedButtons(t, g) } else if let g { installButtons(g) } else if let gg = gogGame { gogInstallButtons(gg) } else if let eg = epicGame { epicInstallButtons(eg) } else if let p = bnetProduct { bnetInstallButtons(p) } else if xboxTitle != nil { xboxInstallButtons }
                        }
                        .padding(.top, 14)
                        notes(t, g)
                            .font(.system(size: 13)).foregroundStyle(PP.muted)
                            .lineSpacing(2)
                            .padding(.top, 12)
                    }
                    .opacity(under ? 0 : 1)
                }
                .frame(maxWidth: 500, alignment: .leading)
                Spacer(minLength: 0)
                facts(t, g)
                    .frame(width: 270)
                    .padding(.top, 94)
                    .opacity(under ? 0 : 1)
            }
            .padding(.top, 76)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func subtitle(_ t: InstalledTitle?, _ g: SteamGame?) -> String? {
        let developer = t?.developer ?? g?.info.developer
        let controller: String? = switch g?.info.controllerSupport {
        case "full": PlayportText.choose("Controller supported", zhHans: "支持手柄")
        case "partial": PlayportText.choose("Partial controller support", zhHans: "部分支持手柄")
        default: nil
        }
        let parts = [developer, controller].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The control the ring starts on.
    private var primaryID: String {
        if installed != nil { return job == nil ? "game:play" : "game:job" }
        return job == nil ? "game:install" : "game:job"
    }

    // MARK: buttons

    @ViewBuilder
    private func installedButtons(_ t: InstalledTitle, _ g: SteamGame?) -> some View {
        if let job {
            jobControls(job)
        } else if launch.spent {
            SecondaryButton(id: "game:close", systemImage: "xmark.circle", title: PlayportText.choose("Close Playport", zhHans: "关闭 Playport"), hint: PlayportText.choose("Close", zhHans: "关闭")) { exit(0) }
        } else {
            PrimaryButton(id: "game:play", title: library.preparing[t.id] ?? PlayportText.choose("Play", zhHans: "开始游戏"),
                          enabled: canPlay(t) && library.preparing[t.id] == nil, hint: PlayportText.choose("Play", zhHans: "开始游戏")) { start(t) }
            #if !PLAYPORT_RELEASE
            // An Xbox copy whose licence lapsed (PLA-505): ask Microsoft again, or uninstall it before its date.
            if t.store == .xbox, xboxLapses.state(t.key).isLapsed {
                SecondaryButton(id: "game:xboxLicence", systemImage: "arrow.clockwise", title: "Check licence",
                                enabled: !launch.running, hint: "Check licence") { Task { await xboxLapses.check(t) } }
                SecondaryButton(id: "game:xboxUninstall", systemImage: "trash", title: "Uninstall now",
                                enabled: !launch.running && !library.removing.contains(t.id), hint: "Uninstall") { xboxLapses.askRemove(t) }
            }
            #endif
        }
        if let s = stats, !s.schema.achievements.isEmpty {
            SecondaryButton(id: "game:achievements", systemImage: "trophy", title: "\(s.unlockedCount) / \(s.schema.achievements.count)",
                            hint: PlayportText.choose("Achievements", zhHans: "成就")) { navigation.gamePanels = [.achievements] }
        }
        SecondaryButton(id: "game:options", systemImage: "slider.horizontal.3", title: PlayportText.choose("Options", zhHans: "选项"), glyph: .x, hint: PlayportText.choose("Game options", zhHans: "游戏选项")) {
            navigation.gamePanels = [.options]
        }
        // Updates (PLA-521): every Play checks first; Check for update asks by hand, and Update
        // queues it. Region and Language are rows of the facts card (`bnetLinks`): a phone in
        // landscape has room for neither another button nor another row of them.
        if let p = installedBnet, job == nil {
            let update = bnetInstalled.updates[p]
            if case .available? = update {
                SecondaryButton(id: "game:update", systemImage: "arrow.down.circle", title: PlayportText.choose("Update", zhHans: "更新"),
                                enabled: !launch.running && !installs.suspended,
                                hint: PlayportText.choose("Update", zhHans: "更新")) { bnetInstalled.update(p, downloads: installs) }
            } else {
                SecondaryButton(id: "game:check-update", systemImage: "arrow.triangle.2.circlepath", title: PlayportText.choose("Check for update", zhHans: "检查更新"),
                                enabled: !launch.running && update != .checking,
                                hint: PlayportText.choose("Check for update", zhHans: "检查更新")) { Task { await bnetInstalled.checkUpdate(p) } }
            }
        }
        #if !PLAYPORT_RELEASE
        if job == nil, t.store == .xbox, t.source == .installed {
            SecondaryButton(id: "game:addons", systemImage: "puzzlepiece.extension", title: xboxAddOns.title(t.key.id),
                            enabled: !launch.running, hint: "Add-ons") { xboxAddOns.open(t) }
        }
        #endif
        if job == nil, t.store == .gog, t.source == .installed, let newest = gog.newest[t.key.id], newest != t.storeVersion {
            SecondaryButton(id: "game:update", systemImage: "arrow.down.circle", title: PlayportText.choose("Update", zhHans: "更新"), enabled: canDownloadGOG && !launch.running,
                            hint: PlayportText.choose("Update", zhHans: "更新")) { gog.install(t.key.id, name: t.name, kind: .update) }
        }
        if job == nil, t.store == .epic, t.source == .installed, let newest = epic.newest[t.key.id], newest != t.storeVersion {
            SecondaryButton(id: "game:update", systemImage: "arrow.down.circle", title: PlayportText.choose("Update", zhHans: "更新"), enabled: canDownloadEpic && !launch.running,
                            hint: PlayportText.choose("Update", zhHans: "更新")) { epic.install(t.key.id, name: t.name, kind: .update) }
        }
        #if !PLAYPORT_RELEASE
        if job == nil, t.store == .xbox, t.source == .installed, let newest = xboxUpdates.newest[t.key.id], newest != t.storeVersion {
            SecondaryButton(id: "game:update", systemImage: "arrow.down.circle", title: PlayportText.choose("Update", zhHans: "更新"),
                            enabled: XboxAccount.shared.state == .signedIn && !installs.suspended && !launch.running,
                            hint: "Update") { xboxUpdates.update(t.key.id, name: t.name) }
        }
        if job == nil, t.store == .xbox, t.source == .installed, xboxUpdates.newest[t.key.id] == nil {
            let id = t.key.id, busy = xboxUpdates.checking.contains(id)
            let current: String? = if case .current(let latest)? = xboxUpdates.answers[id] { latest } else { nil }
            SecondaryButton(id: "game:xboxCheckUpdate", systemImage: "arrow.clockwise",
                            title: busy ? "Checking…" : current.map { "Up to date (\($0)) · Check again" } ?? "Check for update",
                            enabled: XboxAccount.shared.state == .signedIn && !busy && !launch.running,
                            hint: "Check") { Task { await xboxUpdates.check(id, force: true) } }
        }
        #endif
        if job == nil, let g, SteamInstallStatus.updateAvailable(t, g.info) {
            SecondaryButton(id: "game:update", systemImage: "arrow.down.circle", title: PlayportText.choose("Update", zhHans: "更新"), enabled: canDownload && !launch.running,
                            hint: PlayportText.choose("Update", zhHans: "更新")) { installs.install(g.id, name: g.info.name) }
        }
    }

    @ViewBuilder
    private func installButtons(_ g: SteamGame) -> some View {
        if let job {
            jobControls(job)
        } else if stageOnDisk {
            PrimaryButton(id: "game:install", title: PlayportText.choose("Resume download", zhHans: "继续下载"), enabled: canDownload, hint: PlayportText.choose("Resume", zhHans: "继续")) {
                installs.install(g.id, name: g.info.name)
            }
            SecondaryButton(id: "game:discard", systemImage: "trash", title: PlayportText.choose("Discard", zhHans: "放弃更改"), hint: PlayportText.choose("Discard", zhHans: "放弃更改")) {
                installs.discard(g.id)
                stageOnDisk = false
            }
        } else {
            let size = g.info.installSize(branch: selectedBranch).map { " · " + ByteCount.format($0) } ?? ""
            PrimaryButton(id: "game:install", title: PlayportText.choose("Install", zhHans: "安装") + size, enabled: canDownload, hint: PlayportText.choose("Install", zhHans: "安装")) {
                installs.install(g.id, name: g.info.name, branch: selectedBranch)
            }
            if branches.count > 1 {
                SecondaryButton(id: "game:version", systemImage: nil, title: PlayportText.choose("Version", zhHans: "版本"), glyph: .x, hint: PlayportText.choose("Version", zhHans: "版本")) { pickVersion(g) }
            }
        }
    }

    /// A GOG game not installed: Install, or its download's controls.
    @ViewBuilder
    private func gogInstallButtons(_ gg: GOGGame) -> some View {
        if let job {
            jobControls(job)
        } else {
            PrimaryButton(id: "game:install", title: gog.installer.hasStage(gg.id) ? PlayportText.choose("Resume download", zhHans: "继续下载") : PlayportText.choose("Install", zhHans: "安装"),
                          enabled: canDownloadGOG, hint: PlayportText.choose("Install", zhHans: "安装")) { gog.install(gg.id, name: gg.title) }
        }
    }

    /// An Epic game not installed: Install (not offered for a game Playport refuses), or its download's controls.
    @ViewBuilder
    private func epicInstallButtons(_ eg: EpicGame) -> some View {
        if let job {
            jobControls(job)
        } else {
            PrimaryButton(id: "game:install", title: epic.installer.hasStage(eg.id) ? PlayportText.choose("Resume download", zhHans: "继续下载") : PlayportText.choose("Install", zhHans: "安装"),
                          enabled: canDownloadEpic && epic.refusal(eg.id) == nil, hint: PlayportText.choose("Install", zhHans: "安装")) { epic.install(eg.id, name: eg.title) }
        }
    }

    /// A Battle.net product not installed: Install with its download size (refused up front when
    /// it does not fit) and Region, or its download's controls.
    @ViewBuilder
    private func bnetInstallButtons(_ p: BattleNetProduct) -> some View {
        if let job {
            jobControls(job)
        } else {
            let size = bnet.listing(p)?.sizes.map { " · " + ByteCount.format($0.download) } ?? ""
            PrimaryButton(id: "game:install", title: bnet.hasStage(p) ? PlayportText.choose("Resume download", zhHans: "继续下载") : PlayportText.choose("Install", zhHans: "安装") + size,
                          enabled: !installs.suspended && !bnet.sizing.contains(p), hint: PlayportText.choose("Install", zhHans: "安装")) { bnet.install(p) }
            SecondaryButton(id: "game:region", systemImage: nil, title: PlayportText.choose("Region · \(bnet.region(p).rawValue)", zhHans: "地区 · \(bnet.region(p).rawValue)"), glyph: .x,
                            hint: PlayportText.choose("Store region", zhHans: "商店地区")) { bnet.pickRegion(p) }
        }
    }

    /// An Xbox copy not installed (dev only): Install with its download size, or its download's controls.
    @ViewBuilder
    private var xboxInstallButtons: some View {
        #if !PLAYPORT_RELEASE
        if let job {
            jobControls(job)
        } else if let copy = xboxCopy {
            PrimaryButton(id: "game:install", title: xbox.installer.hasStage(copy.id) ? "Resume download" : "Install",
                          enabled: xbox.canInstall(copy.id) && !installs.suspended, hint: "Install") { xbox.install(copy) }
        }
        #endif
    }

    /// A download, update or repair of this game: its progress, Pause or Resume, and Cancel.
    @ViewBuilder
    private func jobControls(_ job: Downloads.Job) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(job.status).font(.system(size: 15, weight: .semibold)).foregroundStyle(PP.text)
                Spacer(minLength: 8)
                if let d = job.detail { Text(d).font(.system(size: 12)).foregroundStyle(PP.muted).monospacedDigit() }
            }
            ProgressView(value: job.fraction ?? 0).tint(PP.progress)
        }
        .padding(.horizontal, 14)
        .frame(width: 230, height: 52)
        .background(PP.surface, in: RoundedRectangle(cornerRadius: 12))
        .padItem("game:job", hint: job.isRunning || job.phase == .queued ? PlayportText.choose("Pause", zhHans: "暂停") : PlayportText.choose("Resume", zhHans: "继续"), cornerRadius: 12) {
            if job.isRunning || job.phase == .queued { installs.pause(job.key) } else if canDownload || job.key.store != .steam { installs.resume(job.key) }
        }
        SecondaryButton(id: "game:cancel", systemImage: "xmark", title: PlayportText.choose("Cancel", zhHans: "取消"), hint: job.kind == .repair ? PlayportText.choose("Cancel repair", zhHans: "取消修复") : PlayportText.choose("Cancel download", zhHans: "取消下载")) {
            installs.discard(job.key)
        }
    }

    private func canPlay(_ t: InstalledTitle) -> Bool {
        #if !PLAYPORT_RELEASE
        if xboxLapses.state(t.key).isLapsed { return false }  // its licence lapsed (dev Xbox, PLA-505)
        #endif
        return t.canPlay && !launch.spent && !launch.running && !library.verifying.contains(t.id)
            && !library.removing.contains(t.id) && job == nil
    }

    /// An uninstalled Xbox copy's download size, needed space, refusal or download state (dev only).
    @ViewBuilder
    private var xboxNote: some View {
        #if !PLAYPORT_RELEASE
        if let copy = xboxCopy {
            if let why = xbox.refused[copy.id] {
                Text(why).foregroundStyle(.orange)
            } else if let job {
                if case let .paused(reason?) = job.phase { Text(reason).foregroundStyle(.orange) }
                if job.isRunning { Text(PlayportText.choose("Keep Playport open: the download pauses when it leaves the screen.", zhHans: "请保持 Playport 在前台运行，切到后台会暂停下载。")) }
            } else if let package = xbox.package(copy.id) {
                let parts = ["Download \(ByteCount.format(package.downloadSize))", "needs \(ByteCount.format(package.neededBytes))"]
                    + [library.freeBytes.map { "\(ByteCount.format($0)) free" }].compactMap { $0 }
                Text(parts.joined(separator: " · ") + " · keep Playport open while it downloads")
            } else {
                Text("Microsoft lists no Windows package for this game that Playport can install.").foregroundStyle(.orange)
            }
        }
        #endif
    }

    private var xboxFacts: [(String, String, Color?)] {
        #if !PLAYPORT_RELEASE
        guard let copy = xboxCopy, let package = xbox.package(copy.id) else { return [] }
        return [("Access", copy.access == .owned ? "Owned" : "PC Game Pass", nil),
                ("Download", ByteCount.format(package.downloadSize), nil), ("Needs", ByteCount.format(package.neededBytes), nil)]
        #else
        return []
        #endif
    }

    private func start(_ t: InstalledTitle) {
        guard canPlay(t) else { return }
        Task {
            do {
                try await library.play(t.id)
            } catch {
                #if PLAYPORT_RELEASE
                LibraryModel.log("play \(t.id) refused: \(error)")
                playError = PlayportText.choose("Playport could not prepare this game's launch.", zhHans: "游戏启动准备失败。")
                #else
                playError = "\(error)"
                #endif
            }
        }
    }

    private var canDownload: Bool {
        guard case .signedIn = model.state else { return false }
        return !installs.suspended
    }

    /// Steam's public build or one of its betas (Steam's own "Betas" choice). For an installed
    /// game, another version downloads it over the one there.
    private func pickVersion(_ g: SteamGame) {
        let installedBranch = installed.map { $0.branch ?? Branch.publicName }
        PadModal.shared.picker(
            title: PlayportText.choose("Version", zhHans: "版本"), context: name,
            note: installedBranch == nil ? PlayportText.choose("Install downloads the version chosen here.", zhHans: "安装时会下载此处选择的版本。")
                : PlayportText.choose("Another version downloads over the one installed. Your saves are left alone.", zhHans: "下载其他版本会覆盖现有版本，保留存档。"),
            options: branches.map { b in
                PadOption(id: b.name, label: BranchLabel.text(b),
                          detail: b.name == installedBranch ? PlayportText.choose("Installed", zhHans: "已安装") : g.info.installSize(branch: b.name).map(ByteCount.format))
            },
            selected: selectedBranch) { picked in
            pickedBranch = picked
            if let installedBranch, picked != installedBranch, canDownload, !launch.running, job == nil {
                installs.install(g.id, name: g.info.name, branch: picked)
            }
        }
    }

    // MARK: notes and facts

    @ViewBuilder
    private func notes(_ t: InstalledTitle?, _ g: SteamGame?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let p = installedBnet, let why = bnetInstalled.errors[p] { Text(why).foregroundStyle(.orange) }
            if let p = installedBnet, case let .unreachable(why)? = bnetInstalled.updates[p] {
                Text(PlayportText.choose("Couldn't check for an update: \(why)", zhHans: "无法检查更新：\(why)")).foregroundStyle(.orange)
            }
            if let t {
                if launch.spent {
                    Text(JitProvider.inLiveContainer
                         ? PlayportText.choose("Playport cannot start another game in this session. Close it and launch it again from LiveContainer with JIT to play again.", zhHans: "无法继续启动游戏。请关闭 Playport，再从 LiveContainer 启用 JIT 并重新启动。")
                         : PlayportText.choose("Playport cannot start another game in this session. Close it and reopen it from the Home Screen to play again.", zhHans: "无法继续启动游戏。请关闭 Playport，再从主屏幕重新打开。"))
                } else if !t.canPlay {
                    Text(PlayportText.choose("No Windows executable in this folder.", zhHans: "此文件夹中没有 Windows 可执行文件。")).foregroundStyle(.orange)
                } else if let job {
                    if case let .paused(reason?) = job.phase { Text(reason).foregroundStyle(.orange) }
                    // An update Playport queued by itself holds Play too: say how to play now.
                    Text(job.kind == .repair ? PlayportText.choose("Play is available once the repair finishes, or after Cancel.", zhHans: "修复完成或取消后即可游玩。")
                         : job.record.automatic ? PlayportText.choose("Playport queued this update by itself. Play is available once it finishes, or after Cancel: it waits for Steam's next version then.", zhHans: "此更新已自动加入队列。完成或取消后即可游玩，取消后会等待 Steam 发布下一版本。")
                         : PlayportText.choose("Play is available once the update finishes, or after Cancel.", zhHans: "更新完成或取消后即可游玩。"))
                } else {
                    #if !PLAYPORT_RELEASE
                    if let lapse = xboxLapses.notice(t.key) { Text(lapse).foregroundStyle(.orange) }
                    // Saves the Xbox cloud doesn't have yet (Dev/XboxCloudSaves.swift, PLA-500).
                    if t.store == .xbox, let saves = XboxCloudSaves.note(productID: t.key.id) {
                        Text(saves).foregroundStyle(.orange).accessibilityIdentifier("xbox-unsynced-saves")
                    }
                    #endif
                    MemoryWarning()
                    if installs.isBusy { Text(PlayportText.choose("Starting a game pauses the download. It goes on when Playport reopens after the game.", zhHans: "启动游戏会暂停下载。退出游戏并重新打开 Playport 后将继续下载。")) }
                    controllerLine
                }
                // Its last Play was ended for memory (PlayportKit MemoryKill): said, never a reason not to play.
                if let kill = t.memoryKill {
                    Text(MemoryNote.killed(kill)).foregroundStyle(.orange).accessibilityIdentifier("memory-kill")
                }
                riskNotice(t)
            } else if let g {
                installNote(g)
            } else if let eg = epicGame, let why = epic.refusal(eg.id) {
                Text(why).foregroundStyle(.orange)
            } else if let p = bnetProduct {
                bnetNote(p)
            } else if xboxTitle != nil {
                xboxNote
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A Battle.net copy's ban-risk notice (PLA-514, decision 0175): its text stays on the page, before
    /// the first Play asks and after it was accepted.
    @ViewBuilder
    private func riskNotice(_ t: InstalledTitle) -> some View {
        if let p = BattleNet.product(t.key) {
            Text(BattleNetPlay.notice(p).text).foregroundStyle(.orange)
            if let at = t.riskNoticeAccepted {
                Text(PlayportText.choose("You accepted this on \(at.formatted(date: .abbreviated, time: .omitted)).", zhHans: "你已于 \(at.formatted(date: .abbreviated, time: .omitted)) 同意。"))
            } else {
                Text(PlayportText.choose("Play asks you to accept it first.", zhHans: "启动游戏前请先同意。"))
            }
        }
    }

    @ViewBuilder
    private var controllerLine: some View {
        if controllers == 0 {
            Text(PlayportText.choose("No controller is connected. Connect it now: a game may not notice one connected later.", zhHans: "尚未连接手柄。建议现在连接，游戏启动后可能无法识别新接入的手柄。"))
                .foregroundStyle(.orange)
        } else {
            Text(PlayportText.choose("Your controller is connected.", zhHans: "手柄已连接。"))
        }
    }

    @ViewBuilder
    private func installNote(_ g: SteamGame) -> some View {
        if installs.suspended {
            Text(InstallCopy.afterLaunch)
        } else if case let .offline(_, reason) = model.state {
            Text(PlayportText.choose("Steam can't be reached (\(reason)). Downloads resume once it can.", zhHans: "无法连接 Steam（\(reason)）。恢复连接后将继续下载。"))
        } else if model.state.account == nil || model.state == .expired {
            Text(PlayportText.choose("Sign in to Steam to download.", zhHans: "登录 Steam 后即可下载。"))
        } else if let job {
            if case let .paused(reason?) = job.phase { Text(reason).foregroundStyle(.orange) }
            if job.isRunning { Text(PlayportText.choose("Keep Playport open: the download pauses when it leaves the screen.", zhHans: "请保持 Playport 在前台运行，切到后台会暂停下载。")) }
        } else {
            let need = g.info.installSize(branch: selectedBranch).map { PlayportText.choose("Needs \(ByteCount.format($0))", zhHans: "需要 \(ByteCount.format($0))") }
            let free = library.freeBytes.map { PlayportText.choose("\(ByteCount.format($0)) free", zhHans: "剩余 \(ByteCount.format($0))") }
            let parts = [need, free].compactMap { $0 }
            if !parts.isEmpty { Text(parts.joined(separator: " · ") + PlayportText.choose(" · keep Playport open while it downloads", zhHans: " · 下载期间请保持 Playport 打开")) }
        }
    }

    @ViewBuilder
    private func bnetNote(_ p: BattleNetProduct) -> some View {
        if installs.suspended {
            Text(InstallCopy.afterLaunch)
        } else if let job {
            if case let .paused(reason?) = job.phase { Text(reason).foregroundStyle(.orange) }
            if job.isRunning { Text(PlayportText.choose("Keep Playport open: the download pauses when it leaves the screen.", zhHans: "请保持 Playport 在前台运行，切到后台会暂停下载。")) }
            Text(PlayportText.choose("Play is available once the download finishes.", zhHans: "下载完成后即可启动游戏。"))
        } else {
            if let why = bnet.refusals[p] ?? bnet.spaceRefusal(p) { Text(why).foregroundStyle(.orange) }
            if let why = bnet.sizeErrors[p] ?? bnet.error { Text(why).foregroundStyle(.orange) }
            if bnet.sizing.contains(p) {
                Text(PlayportText.choose("Asking Blizzard for the size in \(BattleNetStore.label(bnet.region(p)))…", zhHans: "正在向暴雪查询 \(BattleNetStore.label(bnet.region(p))) 的下载大小…"))
            } else {
                let need = bnet.needed(p).map { PlayportText.choose("Needs \(ByteCount.format($0))", zhHans: "需要 \(ByteCount.format($0))") }
                let free = library.freeBytes.map { PlayportText.choose("\(ByteCount.format($0)) free", zhHans: "剩余 \(ByteCount.format($0))") }
                let parts = [need, free].compactMap { $0 }
                if !parts.isEmpty { Text(parts.joined(separator: " · ") + PlayportText.choose(" · keep Playport open while it downloads", zhHans: " · 下载期间请保持 Playport 打开")) }
            }
            Text(PlayportText.choose("No Battle.net account is needed to install. World of Warcraft asks you to sign in when it starts.", zhHans: "安装时无需战网账号。《魔兽世界》会在启动时要求登录。"))
        }
    }

    private func facts(_ t: InstalledTitle?, _ g: SteamGame?) -> some View {
        let source: LibrarySource = key?.store ?? (appID == nil ? .local : .steam)
        var links: [String: FactLink] = [:]
        var rows: [(String, String, Color?)] = [(PlayportText.choose("Store", zhHans: "商店"), source.label, nil)]
        if let t {
            if t.badge != .ready { rows.append((PlayportText.choose("State", zhHans: "状态"), t.badge.rawValue, .orange)) }
            rows.append((PlayportText.choose("Last played", zhHans: "上次游玩"), t.lastPlayed.map { $0.formatted(.relative(presentation: .named)) } ?? PlayportText.choose("Never", zhHans: "从不"), nil))
            if let played = t.playSeconds { rows.append((PlayportText.choose("Play time", zhHans: "游戏时长"), PlayTime.format(played), nil)) }
            if t.source == .installed, let b = t.branch, b != Branch.publicName {
                rows.append((PlayportText.choose("Version", zhHans: "版本"), BranchLabel.text(b, in: g?.info), nil))
            }
            if t.appID != nil { rows.append((PlayportText.choose("Cloud saves", zhHans: "云存档"), cloudStatus(t).0, cloudStatus(t).1)) }
            rows.append((PlayportText.choose("On this phone", zhHans: "在本机登录"), t.sizeBytes.map(ByteCount.format) ?? PlayportText.choose("Unknown", zhHans: "未知"), nil))
            if let p = installedBnet {
                let now = bnetInstalled.current[p]
                rows.append((PlayportText.choose("Region", zhHans: "地区"), bnetInstalled.changingRegion.contains(p) ? PlayportText.choose("Changing…", zhHans: "正在更改…") : now.map { BattleNetStore.label($0.region) } ?? "…", nil))
                rows.append((PlayportText.choose("Language", zhHans: "语言"), now.map { BattleNetInstalled.name($0.locale) ?? $0.locale } ?? "…", nil))
                links = bnetLinks(p, now)
                switch bnetInstalled.updates[p] {
                case nil: break
                case .checking?: rows.append((PlayportText.choose("Update", zhHans: "更新"), PlayportText.choose("Checking…", zhHans: "检查中…"), nil))
                case let .current(v)?: rows.append((PlayportText.choose("Update", zhHans: "更新"), PlayportText.choose("Up to date · \(v)", zhHans: "已是最新版 · \(v)"), nil))
                // At the installed build: an install from before decision 0177 getting the x64 client.
                case let .available(from, to, bytes)?:
                    rows.append((PlayportText.choose("Update", zhHans: "更新"), (from == to ? PlayportText.choose("x64 client", zhHans: "x64 客户端") : "\(from) → \(to)") + " · \(ByteCount.format(bytes))", .orange))
                case .unreachable?: rows.append((PlayportText.choose("Update", zhHans: "更新"), PlayportText.choose("Couldn't check", zhHans: "检查失败"), .orange))
                }
            }
        } else if let g {
            if let s = g.info.installSize(branch: selectedBranch) { rows.append((PlayportText.choose("Download", zhHans: "下载"), ByteCount.format(s), nil)) }
            if branches.count > 1 { rows.append((PlayportText.choose("Version", zhHans: "版本"), BranchLabel.text(selectedBranch, in: g.info), nil)) }
            if let s = stats, !s.schema.achievements.isEmpty {
                rows.append((PlayportText.choose("Achievements", zhHans: "成就"), PlayportText.choose("\(s.unlockedCount) of \(s.schema.achievements.count)", zhHans: "已解锁 \(s.unlockedCount)/\(s.schema.achievements.count)"), nil))
            }
        } else if let p = bnetProduct {
            let l = bnet.listing(p)
            if let s = l?.sizes { rows.append((PlayportText.choose("Download", zhHans: "下载"), ByteCount.format(s.download), nil)) }
            if let n = bnet.needed(p) { rows.append((PlayportText.choose("Space needed", zhHans: "所需空间"), ByteCount.format(n), nil)) }
            rows.append((PlayportText.choose("Region", zhHans: "地区"), BattleNetStore.label(bnet.region(p)), nil))
            rows.append((PlayportText.choose("Language", zhHans: "语言"), bnet.locale(p), nil))
            if let v = l?.version { rows.append((PlayportText.choose("Version", zhHans: "版本"), v, nil)) }
        } else if xboxTitle != nil {
            rows += xboxFacts
        }
        return VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { i in
                factRow(rows[i], link: links[rows[i].0], last: i == rows.count - 1)
            }
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 10)
        .background(PP.surface, in: RoundedRectangle(cornerRadius: 14))
        .opacity(rows.isEmpty ? 0 : 1)
    }

    /// A fact that opens its picker: an installed Battle.net product's region and language.
    private struct FactLink {
        let id: String
        let hint: String
        let enabled: Bool
        let action: () -> Void
    }

    /// The facts card's Region and Language rows, which change them as the store page's Region
    /// button does: by their labels, the words a button beside Play had no room for (PLA-519).
    private func bnetLinks(_ p: BattleNetProduct, _ now: BattleNetInstalled.Choice?) -> [String: FactLink] {
        let idle = now != nil && job == nil && !launch.running
        return [
            PlayportText.choose("Region", zhHans: "地区"): FactLink(id: "game:region", hint: PlayportText.choose("Store region", zhHans: "商店地区"), enabled: idle && !bnetInstalled.changingRegion.contains(p)) {
                bnetInstalled.pickRegion(p)
            },
            PlayportText.choose("Language", zhHans: "语言"): FactLink(id: "game:language", hint: PlayportText.choose("Language", zhHans: "语言"), enabled: idle && !installs.suspended) {
                bnetInstalled.pickLanguage(p, downloads: installs)
            },
        ]
    }

    @ViewBuilder
    private func factRow(_ row: (String, String, Color?), link: FactLink?, last: Bool) -> some View {
        let line = HStack(spacing: 12) {
            Text(row.0).foregroundStyle(PP.muted)
            Spacer(minLength: 8)
            Text(row.1).foregroundStyle(row.2 ?? PP.text).lineLimit(1).minimumScaleFactor(0.8)
            if let link {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(link.enabled ? PP.soft : PP.muted)
            }
        }
        .font(.system(size: 13))
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(PP.raised).frame(height: 1) }
        }
        if let link {
            line.padItem(link.id, hint: link.hint, cornerRadius: 6) { if link.enabled { link.action() } }
        } else {
            line
        }
    }

    /// Steam Cloud for the facts card and the options' row.
    private func cloudStatus(_ t: InstalledTitle) -> (String, Color?) {
        guard SteamAccountModel.cloudOn else { return (PlayportText.choose("Off in Settings", zhHans: "已在设置中关闭"), nil) }
        guard launchSettings.settings(for: t.id).cloudSync ?? true else { return (PlayportText.choose("Off", zhHans: "关"), nil) }
        guard let app = t.appID else { return (PlayportText.choose("Not synced", zhHans: "未同步"), nil) }
        if model.cloudSyncing.contains(app) { return (PlayportText.choose("Syncing…", zhHans: "正在同步…"), nil) }
        if model.cloudErrors[app] != nil { return (PlayportText.choose("Not synced", zhHans: "未同步"), .orange) }
        guard let c = model.cloud[app] else { return (PlayportText.choose("Not synced yet", zhHans: "尚未同步"), nil) }
        if !c.conflicts.isEmpty { return (PlayportText.choose("\(c.conflicts.count) to settle", zhHans: "\(c.conflicts.count) 项待处理"), .orange) }
        if !c.failed.isEmpty { return (PlayportText.choose("\(c.failed.count) not synced", zhHans: "\(c.failed.count) 项未同步"), .orange) }
        return (PlayportText.choose("Up to date", zhHans: "已是最新版"), PP.ok)
    }

    private var signedIn: Bool {
        if case .signedIn = model.state { true } else { false }
    }

    // MARK: X and the ring

    private func xKey(_ t: InstalledTitle?) -> String {
        if t != nil { return "options" }
        if t == nil, bnetProduct != nil, job == nil { return "region" }
        return game != nil && job == nil && !stageOnDisk && branches.count > 1 ? "version" : "none"
    }

    private func updateX(_ t: InstalledTitle?) {
        switch xKey(t) {
        case "options":
            GamePageState.shared.x = .init(label: PlayportText.choose("Game options", zhHans: "游戏选项")) { navigation.gamePanels = [.options] }
        case "version":
            GamePageState.shared.x = .init(label: PlayportText.choose("Version", zhHans: "版本")) { if let g = game { pickVersion(g) } }
        case "region":
            GamePageState.shared.x = .init(label: PlayportText.choose("Store region", zhHans: "商店地区")) { if let p = bnetProduct { bnet.pickRegion(p) } }
        default:
            GamePageState.shared.x = nil
        }
    }

    private func panelsChanged(from old: [AppNavigation.GamePanel], to new: [AppNavigation.GamePanel]) {
        switch new.last {
        case .options?:
            let section = navigation.pageSection.flatMap(Self.firstRow(ofSection:))
            focus.reset(start: section ?? (old.last == .achievements ? "opt:achievements" : old.last == .gyro ? "opt:gyro"
                                           : old.last == .controller ? ControllerMapView.gameRowID : "opt:aspect"))
        case .gyro?:
            focus.reset(start: "gyro:output")
        case .controller?:
            focus.reset(start: ControllerMapView.modeID)
        case .achievements?:
            focus.reset(start: "ach:0")
        case nil:
            focus.reset(start: old.last == .achievements ? "game:achievements" : "game:options")
        }
    }

    /// Where `open:ID#SECTION` rings the options.
    private static func firstRow(ofSection s: String) -> String? {
        #if !PLAYPORT_RELEASE
        return UIDriverGameSection(rawValue: s)?.row(firstOrdering: MemoryOrdering.Setting.allCases[0].rawValue)
        #else
        // Release has no driver (Dev/ is not in it), so nothing sets pageSection: this copy
        // is unreachable. It still names the dev enum's sections and rows exactly, so a
        // section added there is added here too (tools/tests/test_ui.py compares them).
        switch s {
        case "graphics": "opt:aspect"
        case "controls": "opt:layout"
        case "game": "opt:version"
        case "files": "opt:files"
        case "developer", "ordering": "opt:ordering-\(MemoryOrdering.Setting.allCases[0].rawValue)"
        case "steam": "opt:steamAPI"
        case "gyro", "controller", "layout": nil
        case "runtime": "opt:runtime"
        case "graphicsoptions": "opt:graphicsOptions"
        default: nil
        }
        #endif
    }

    // MARK: Game options

    private func optionsPanel(_ t: InstalledTitle, _ g: SteamGame?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(PlayportText.choose("Game options", zhHans: "游戏选项")).font(PP.display(22)).foregroundStyle(PP.text)
                .padding(.horizontal, 14).padding(.bottom, 2)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        graphicsRows(t)
                        GameControlsOptionRows(titleID: t.id, context: context)
                        gameRows(t, g)
                        #if !PLAYPORT_RELEASE
                        developerRows(t)
                        #endif
                    }
                    .padding(.bottom, 18)
                }
                .onChange(of: focus.focused) { _, id in
                    guard let id, id.hasPrefix("opt:") else { return }
                    withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) }
                }
                .task(id: navigation.pageSection) {
                    guard let s = navigation.pageSection, navigation.onGamePage else { return }
                    #if !PLAYPORT_RELEASE
                    do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                    guard navigation.pageSection == s, UIDriver.allowsDeferredNavigation else { return }
                    #else
                    try? await Task.sleep(for: .milliseconds(300))
                    #endif
                    if let row = Self.firstRow(ofSection: s) {
                        focus.ring(row)
                        proxy.scrollTo(row, anchor: .top)
                    }
                    navigation.pageSection = nil
                }
            }
        }
        .padding(.top, 18).padding(.leading, 20).padding(.trailing, 28)
    }

    private var context: String { name }

    // Graphics: aspect ratio, resolution, frame rate limit, Direct3D, launch arguments.
    @ViewBuilder
    private func graphicsRows(_ t: InstalledTitle) -> some View {
        let settings = launchSettings.binding(for: t.id)
        let own = settings.wrappedValue
        let inherited = LaunchSettings.resolve(game: nil, global: launchSettings.global)
        let screenName: (String?) -> String = { LaunchSettingsText.screen($0, pixels: false) }
        // The game's compatibility default (decision 0074) sits between the person's own
        // choice and Settings': a row it sets shows its marker, and Y goes back to it.
        let compat = launchSettings.compat(for: t.id)
        let cs = compat?.settings
        let from: (Bool) -> String = { $0 ? PlayportText.choose(", for this game's compatibility", zhHans: "，用于兼容此游戏") : PlayportText.choose(", from Settings", zhHans: "，来自设置") }
        // The aspect ratio and the resolution are separate choices (decision 0073): every shape
        // offers the same resolutions, each computed for it.
        let ownAspect = own.aspect.flatMap(ScreenAspect.init(rawValue:))
        let compatAspect = cs?.aspect.flatMap(ScreenAspect.init(rawValue:))
        let aspect = OptionValue.of(own: ownAspect, compat: compatAspect, inherited: inherited.aspect, name: LaunchSettingsText.aspect)
        let shape = ownAspect ?? compatAspect ?? inherited.aspect
        let screen = OptionValue.of(own: own.screen.map(Optional.some), compat: cs?.screen.map(Optional.some),
                                    inherited: inherited.screen, name: screenName)
        let limit = OptionValue.of(own: own.frameLimit, compat: cs?.frameLimit, inherited: inherited.frameLimit,
                                   name: LaunchSettingsText.frameLimit)
        let inheritedGraphics = launchSettings.effective(for: t, inheritingGraphics: true).graphics
        let d3d = OptionValue.of(own: own.graphics, compat: cs?.graphics, inherited: inheritedGraphics, name: LaunchSettingsText.graphics)
        PadSectionHeader(text: PlayportText.choose("Graphics", zhHans: "图形")).id("graphics")
        if let compat, compat.settings != LaunchSettings() {
            // On the page for touch and in the ring for a controller: what the marker means. An entry
            // that sets only the on-screen layout says so in Controls (GameControlsOptionRows).
            PadRow(id: "opt:compat", title: PlayportText.choose("\(OptionValue.compatMarker) Set for this game's compatibility", zhHans: "\(OptionValue.compatMarker) 为兼容此游戏而设置"),
                   subtitle: compat.reason + PlayportText.choose(" Your own choice on a row below wins; Y on that row comes back to this.", zhHans: "下方手动选择的选项优先，按 Y 可恢复此设置。"),
                   subtitleLines: nil, style: .plain, hint: PlayportText.choose("Info", zhHans: "信息")) {}
        }
        PadRow(id: "opt:aspect", title: PlayportText.choose("Aspect ratio", zhHans: "宽高比"), value: aspect.text, accessory: .chevron, changed: aspect.changed,
               style: .plain, reset: aspect.changed ? { settings.wrappedValue.aspect = nil } : nil) {
            PadModal.shared.picker(
                title: PlayportText.choose("Aspect ratio", zhHans: "宽高比"), context: PlayportText.choose("\(context) · Graphics", zhHans: "\(context) · 图形"), note: LaunchSettingsText.nextStart,
                options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"),
                                    detail: LaunchSettingsText.aspect(compatAspect ?? inherited.aspect) + from(compatAspect != nil))]
                    + ScreenAspect.allCases.map { a in
                        PadOption(id: a.rawValue, label: LaunchSettingsText.aspect(a), detail: LaunchSettingsText.aspectDetail(a))
                    },
                selected: own.aspect ?? "") { settings.wrappedValue.aspect = $0.isEmpty ? nil : $0 }
        }
        PadRow(id: "opt:screen", title: PlayportText.choose("Resolution", zhHans: "分辨率"), value: screen.text, accessory: .chevron, changed: screen.changed,
               style: .plain, reset: screen.changed ? { settings.wrappedValue.screen = nil } : nil) {
            let resolutions = LaunchSettingsText.screens(shape)
            let native = resolutions.first == "native"
            PadModal.shared.picker(
                title: PlayportText.choose("Resolution", zhHans: "分辨率"), context: PlayportText.choose("\(context) · Graphics", zhHans: "\(context) · 图形"), note: LaunchSettingsText.nextStart,
                options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"), detail: screenName(cs?.screen ?? inherited.screen) + from(cs?.screen != nil))]
                    + resolutions.map { spec in
                        PadOption(id: spec, label: screenName(spec),
                                  detail: spec == "native" && native ? PlayportText.choose("Sharpest, most power", zhHans: "最清晰，耗电最高")
                                      : spec == LaunchSettings.defaultScreen ? PlayportText.choose("Longest battery", zhHans: "最长续航") : LaunchSettingsText.pixels(spec, shape))
                    },
                selected: own.screen ?? "") { settings.wrappedValue.screen = $0.isEmpty ? nil : $0 }
        }
        PadRow(id: "opt:frameLimit", title: PlayportText.choose("Frame rate limit", zhHans: "帧率上限"), value: limit.text, accessory: .chevron, changed: limit.changed,
               style: .plain, reset: limit.changed ? { settings.wrappedValue.frameLimit = nil } : nil) {
            PadModal.shared.picker(
                title: PlayportText.choose("Frame rate limit", zhHans: "帧率上限"), context: PlayportText.choose("\(context) · Graphics", zhHans: "\(context) · 图形"), note: LaunchSettingsText.nextStart,
                options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"), detail: PlayportText.choose("\(LaunchSettingsText.frameLimit(inherited.frameLimit)), from Settings", zhHans: "\(LaunchSettingsText.frameLimit(inherited.frameLimit))，来自设置"))]
                    + LaunchSettingsText.frameLimits.map { PadOption(id: String($0), label: LaunchSettingsText.frameLimit($0)) }
                    + [PadOption(id: "0", label: PlayportText.choose("Off", zhHans: "关"), detail: PlayportText.choose("As fast as the screen allows", zhHans: "使用屏幕支持的最高帧率"))],
                selected: own.frameLimit.map(String.init) ?? "") { settings.wrappedValue.frameLimit = Int($0) }
        }
        PadRow(id: "opt:graphics", title: "Direct3D", value: d3d.text, accessory: .chevron, changed: d3d.changed,
               style: .plain, reset: d3d.changed ? { settings.wrappedValue.graphics = nil } : nil) {
            PadModal.shared.picker(
                title: "Direct3D", context: PlayportText.choose("\(context) · Graphics", zhHans: "\(context) · 图形"),
                note: LaunchSettingsText.nextStart + " " + LaunchSettingsText.graphicsDetection(t) + " " + LaunchSettingsText.graphicsFooter,
                options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"), detail: PlayportText.choose("\(LaunchSettingsText.graphics(inheritedGraphics)), from Settings or game detection", zhHans: "\(LaunchSettingsText.graphics(inheritedGraphics))，来自设置或游戏检测"))]
                    + GraphicsBackend.allCases.filter { Manifest.has($0) || own.graphics == $0 }.map {
                        PadOption(id: $0.rawValue, label: LaunchSettingsText.graphics($0), detail: LaunchSettingsText.graphicsDetail($0))
                    },
                selected: own.graphics?.rawValue ?? "") { settings.wrappedValue.graphics = GraphicsBackend(rawValue: $0) }
        }
        let args = own.arguments.trimmingCharacters(in: .whitespaces)
        PadRow(id: "opt:arguments", title: PlayportText.choose("Launch arguments", zhHans: "启动参数"), value: args.isEmpty ? PlayportText.choose("None", zhHans: "无") : args, accessory: .chevron,
               changed: !args.isEmpty, style: .plain, hint: PlayportText.choose("Edit", zhHans: "编辑"),
               reset: args.isEmpty ? nil : { settings.wrappedValue.arguments = "" }) {
            PadModal.shared.keyboard(title: PlayportText.choose("Launch arguments", zhHans: "启动参数"), text: own.arguments, placeholder: PlayportText.choose("For example -DX12", zhHans: "例如 -DX12"),
                                     maxLength: 200) { settings.wrappedValue.arguments = $0 }
        }
    }

    // Game: version, cloud saves, check game files, achievements, report a problem, uninstall.
    @ViewBuilder
    private func gameRows(_ t: InstalledTitle, _ g: SteamGame?) -> some View {
        let settings = launchSettings.binding(for: t.id)
        PadSectionHeader(text: PlayportText.choose("Game", zhHans: "游戏")).id("game")
        if let g, t.source == .installed, branches.count > 1 {
            PadRow(id: "opt:version", title: PlayportText.choose("Version", zhHans: "版本"), value: BranchLabel.text(t.branch, in: g.info), accessory: .chevron,
                   style: .plain) { if job == nil { pickVersion(g) } }
        }
        if let app = t.appID {
            let cloudOn = settings.wrappedValue.cloudSync ?? true
            let cloud = cloudStatus(t)
            if SteamAccountModel.cloudOn {
                PadRow(id: "opt:cloud", title: PlayportText.choose("Cloud saves", zhHans: "云存档"), subtitle: cloudOn ? cloudDetail(app) : nil,
                       accessory: .toggle(cloudOn), changed: !cloudOn, style: .plain, hint: cloudOn ? PlayportText.choose("Turn off", zhHans: "关闭") : PlayportText.choose("Turn on", zhHans: "开启"),
                       reset: cloudOn ? nil : { settings.wrappedValue.cloudSync = nil }) {
                    settings.wrappedValue.cloudSync = cloudOn ? false : nil
                }
            } else {
                PadRow(id: "opt:cloud", title: PlayportText.choose("Cloud saves", zhHans: "云存档"), value: cloud.0, style: .plain, hint: PlayportText.choose("Settings", zhHans: "设置")) {}
            }
            if cloudOn, SteamAccountModel.cloudOn, let c = model.cloud[app], !c.conflicts.isEmpty {
                // One choice for the game's saves, as Play asks it (UI/CloudConflictView.swift).
                PadRow(id: "opt:conflict", title: PlayportText.choose("Choose which save to keep", zhHans: "选择要保留的存档"),
                       subtitle: "\(c.conflicts.count) file\(c.conflicts.count == 1 ? "" : "s") changed here and on Steam",
                       value: PlayportText.choose("Choose", zhHans: "选择"), accessory: .chevron, style: .plain, hint: PlayportText.choose("Choose", zhHans: "选择")) {
                    guard !model.cloudSyncing.contains(app), !launch.running else { return }
                    library.askCloud(t, app, c.conflicts, thenPlay: false)
                }
            }
        }
        if t.store != .steam, t.source != .cohort { localRows(t) }
        filesRows(t)
        if let s = stats, !s.schema.achievements.isEmpty {
            PadRow(id: "opt:achievements", title: PlayportText.choose("Achievements", zhHans: "成就"), value: PlayportText.choose("\(s.unlockedCount) of \(s.schema.achievements.count)", zhHans: "已解锁 \(s.unlockedCount)/\(s.schema.achievements.count)"),
                   accessory: .chevron, style: .plain, hint: PlayportText.choose("Open", zhHans: "打开")) { navigation.gamePanels.append(.achievements) }
        }
        PadRow(id: "opt:report", title: PlayportText.choose("Report a problem", zhHans: "报告问题"), value: PlayportText.choose("Shares a zip of the logs", zhHans: "分享日志压缩包"), accessory: .chevron, style: .plain,
               hint: PlayportText.choose("Share", zhHans: "分享")) { ProblemReport.share(t) }
        uninstallRow(t)
    }

    /// A game that came without a store's launch record (imported, found, or another
    /// store's copy): which executable Play starts, and the name it shows.
    @ViewBuilder
    private func localRows(_ t: InstalledTitle) -> some View {
        let machine = t.executableMachine.map(Self.machineName)
        PadRow(id: "opt:executable", title: PlayportText.choose("Executable", zhHans: "可执行文件"),
               subtitle: [machine, t.direct3D.flatMap { $0.apis.isEmpty ? nil : $0.summary }].compactMap { $0 }.joined(separator: " · "),
               value: t.executable ?? PlayportText.choose("None found", zhHans: "未找到"), accessory: .chevron, changed: t.chosenExecutable != nil, style: .plain,
               hint: PlayportText.choose("Choose", zhHans: "选择"), reset: t.chosenExecutable == nil ? nil : { library.setExecutable(t.id, nil) }) {
            let dir = LibraryModel.paths.games.appendingPathComponent(t.installDir, isDirectory: true)
            let found = Adoption.candidates(in: dir, folder: t.installDir)
            guard !found.isEmpty else { return }
            PadModal.shared.picker(
                title: PlayportText.choose("Executable", zhHans: "可执行文件"), context: PlayportText.choose("\(context) · Game", zhHans: "\(context) · 游戏"),
                note: PlayportText.choose("What Play starts. The first is Playport's own pick; installers, tools and crash reporters are last.", zhHans: "点“开始游戏”时运行的程序。首项由 Playport 推荐，安装程序、工具和崩溃报告程序排在最后。"),
                options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"), detail: found.first.map { PlayportText.choose("\($0), Playport's pick", zhHans: "\($0)，Playport 推荐") })]
                    + found.map { PadOption(id: $0, label: $0) },
                selected: t.chosenExecutable ?? "") { library.setExecutable(t.id, $0.isEmpty ? nil : $0) }
        }
        PadRow(id: "opt:name", title: PlayportText.choose("Name", zhHans: "名称"), value: t.name, accessory: .chevron, changed: t.displayName != nil, style: .plain,
               hint: PlayportText.choose("Edit", zhHans: "编辑"), reset: t.displayName == nil ? nil : { library.rename(t.id, nil) }) {
            PadModal.shared.keyboard(title: PlayportText.choose("Name", zhHans: "名称"), text: t.name, placeholder: t.installDir, maxLength: 80) { library.rename(t.id, $0) }
        }
    }

    static func machineName(_ m: UInt16) -> String {
        switch m {
        case 0x8664: "x86-64"
        case 0x14C: "32-bit x86"
        case 0xAA64: "ARM64"
        default: String(format: "machine 0x%04X", m)
        }
    }

    @ViewBuilder
    private func filesRows(_ t: InstalledTitle) -> some View {
        let checking = library.verifying.contains(t.id)
        let canCheck = library.canVerify(t) && !launch.running && !library.removing.contains(t.id) && job == nil
        PadRow(id: "opt:files", title: PlayportText.choose("Check game files", zhHans: "验证游戏文件"), subtitle: verifyError(t), value: filesValue(t, checking: checking),
               style: .plain, hint: PlayportText.choose("Check", zhHans: "检查")) {
            if canCheck, !checking { library.verify(t.id) }
        }
        if t.source == .installed, let app = t.appID, job == nil, !checking, t.lastVerification.map({ !$0.ok }) ?? false {
            PadRow(id: "opt:repair", title: PlayportText.choose("Repair from Steam", zhHans: "通过 Steam 修复"),
                   subtitle: (t.lastVerification?.depotsToRecheck ?? 0) > 0 ? PlayportText.choose("Downloads what Steam installs that is missing", zhHans: "下载缺失的 Steam 安装内容")
                                                                            : PlayportText.choose("Downloads the damaged files again", zhHans: "重新下载损坏的文件"),
                   accessory: .chevron, style: .plain, hint: PlayportText.choose("Repair", zhHans: "修复")) {
                if !installs.suspended, !launch.running { installs.repair(app, name: t.name) }
            }
        }
        if t.store == .epic, job == nil, !checking, t.lastVerification.map({ !$0.ok }) ?? false {
            PadRow(id: "opt:repair", title: PlayportText.choose("Repair from Epic Games", zhHans: "通过 Epic Games 修复"), subtitle: PlayportText.choose("Downloads the damaged files again", zhHans: "重新下载损坏的文件"),
                   accessory: .chevron, style: .plain, hint: PlayportText.choose("Repair", zhHans: "修复")) {
                if !installs.suspended, !launch.running { epic.install(t.key.id, name: t.name, kind: .repair) }
            }
        }
        if t.store == .gog, job == nil, !checking, t.lastVerification.map({ !$0.ok }) ?? false {
            PadRow(id: "opt:repair", title: PlayportText.choose("Repair from GOG", zhHans: "通过 GOG 修复"), subtitle: PlayportText.choose("Downloads the damaged files again", zhHans: "重新下载损坏的文件"),
                   accessory: .chevron, style: .plain, hint: PlayportText.choose("Repair", zhHans: "修复")) {
                if !installs.suspended, !launch.running { gog.install(t.key.id, name: t.name, kind: .repair) }
            }
        }
    }

    private func filesValue(_ t: InstalledTitle, checking: Bool) -> String {
        if checking { return PlayportText.choose("Checking…", zhHans: "检查中…") }
        if !library.canVerify(t) { return PlayportText.choose("Store installs only", zhHans: "仅限商店安装") }
        guard let v = t.lastVerification else { return PlayportText.choose("Not checked yet", zhHans: "尚未检查") }
        let when = v.date.formatted(.relative(presentation: .named))
        if v.bad == 0, (v.depotsToRecheck ?? 0) > 0 { return PlayportText.choose("Content to check with Steam", zhHans: "需通过 Steam 检查的内容") }
        return v.ok ? PlayportText.choose("Last OK \(when)", zhHans: "上次成功 \(when)") : PlayportText.choose("\(v.bad) of \(v.files) damaged", zhHans: "共 \(v.files) 个文件，损坏 \(v.bad) 个")
    }

    private func verifyError(_ t: InstalledTitle) -> String? {
        guard let e = library.verifyErrors[t.id] else { return nil }
        #if PLAYPORT_RELEASE
        _ = e
        return PlayportText.choose("The check could not finish. Try again.", zhHans: "检查未完成，请重试。")
        #else
        return e
        #endif
    }

    @ViewBuilder
    private func uninstallRow(_ t: InstalledTitle) -> some View {
        let removing = library.removing.contains(t.id)
        let downloading = installs.jobs[t.key]?.isRunning ?? false
        PadRow(id: "opt:uninstall", title: removing ? PlayportText.choose("Uninstalling…", zhHans: "正在卸载…") : PlayportText.choose("Uninstall", zhHans: "卸载"), subtitle: removeError(t),
               value: t.sizeBytes.map { PlayportText.choose("Frees \(ByteCount.format($0))", zhHans: "可释放 \(ByteCount.format($0))") }, destructive: true, style: .plain, hint: PlayportText.choose("Uninstall", zhHans: "卸载")) {
            guard !removing, !launch.running, !library.verifying.contains(t.id), !downloading else { return }
            let again = t.source == .installed
                ? PlayportText.choose("You can install it again from the Library.", zhHans: "可从游戏库重新安装。")
                : PlayportText.choose("To play it again, copy it into Playport again.", zhHans: "如需再次游玩，请将游戏重新复制到 Playport。")
            let frees = t.sizeBytes.map { "Frees \(ByteCount.format($0))" }
            var note = "Saves the game keeps in its own folder are deleted with it; saves in Playport's Windows user folder stay. " + again
            var options = [PadOption(id: "keep", label: "Keep it"), PadOption(id: "uninstall", label: "Uninstall", detail: frees)]
            #if !PLAYPORT_RELEASE
            if t.store == .xbox {
                // An Xbox copy's runtime keeps its saves per game in the prefix: the player chooses.
                note = "Its saves on this phone can stay for when you install it again, or go with it. " + again
                options = [PadOption(id: "keep", label: "Keep it"),
                           PadOption(id: "uninstall", label: "Uninstall, keep saves", detail: frees),
                           PadOption(id: "uninstall-saves", label: "Uninstall and delete saves", detail: frees)]
            }
            #endif
            PadModal.shared.picker(title: "Uninstall \(t.name)?", context: context, note: note, options: options, selected: nil) { choice in
                guard choice == "uninstall" || choice == "uninstall-saves" else { return }
                navigation.gamePanels = []
                library.uninstall(t.id, keepSaves: choice != "uninstall-saves")
            }
        }
    }

    private func removeError(_ t: InstalledTitle) -> String? {
        guard let e = library.removeErrors[t.id] else { return nil }
        #if PLAYPORT_RELEASE
        _ = e
        return PlayportText.choose("The game could not be removed. Try again.", zhHans: "无法移除游戏，请重试。")
        #else
        return e
        #endif
    }

    private func cloudDetail(_ app: UInt32) -> String? {
        if model.cloudSyncing.contains(app) { return PlayportText.choose("Syncing saves…", zhHans: "正在同步存档…") }
        if let e = model.cloudErrors[app] { return PlayportText.choose("Not synced: ", zhHans: "未同步：") + e }
        guard let c = model.cloud[app] else { return nil }
        var s = PlayportText.choose("Synced ", zhHans: "已同步 ") + c.at.formatted(date: .omitted, time: .shortened)
        if !c.downloaded.isEmpty || !c.uploaded.isEmpty { s += PlayportText.choose(" · \(c.downloaded.count) from Steam, \(c.uploaded.count) to Steam", zhHans: " · 从 Steam 下载 \(c.downloaded.count) 项，上传 \(c.uploaded.count) 项") }
        if !c.failed.isEmpty { s += PlayportText.choose(" · \(c.failed.count) failed", zhHans: " · \(c.failed.count) 项失败") }
        return s
    }

    // MARK: Developer (dev builds)

    #if !PLAYPORT_RELEASE
    /// FEX's four ordering switches, its block size and x87 precision over the game's profile, madeira.cfg
    /// keys over the game's own, the steam_api the game loads, and the build's facts. Not in the player's app (decision 0034).
    @ViewBuilder
    private func developerRows(_ t: InstalledTitle) -> some View {
        let settings = launchSettings.binding(for: t.id)
        let exe = (try? t.launchPlan(cohort: LibraryModel.cohort))?.exe ?? ""
        let profile = FEXProfile.defaults(appID: t.appID, exe: exe)
        let onOff: (Bool) -> String = { $0 ? PlayportText.choose("On", zhHans: "开") : PlayportText.choose("Off", zhHans: "关") }
        PadSectionHeader(text: PlayportText.choose("Developer", zhHans: "开发者")).id("developer")
        ForEach(MemoryOrdering.Setting.allCases, id: \.self) { s in
            let v = OptionValue.of(own: settings.wrappedValue.ordering[s], inherited: profile[s] == true, name: onOff)
            PadRow(id: "opt:ordering-\(s.rawValue)", title: LaunchSettingsText.ordering(s), value: v.text, accessory: .chevron,
                   changed: v.changed, style: .plain, reset: v.changed ? { settings.wrappedValue.ordering[s] = nil } : nil) {
                PadModal.shared.picker(
                    title: LaunchSettingsText.ordering(s), context: PlayportText.choose("\(context) · x86 memory ordering", zhHans: "\(context) · x86 内存顺序"), note: LaunchSettingsText.orderingFooter,
                    options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"), detail: PlayportText.choose("\(onOff(profile[s] == true)), the game's profile", zhHans: "\(onOff(profile[s] == true))，来自游戏配置")),
                              PadOption(id: "on", label: PlayportText.choose("On", zhHans: "开")), PadOption(id: "off", label: PlayportText.choose("Off", zhHans: "关"))],
                    selected: settings.wrappedValue.ordering[s].map { $0 ? "on" : "off" } ?? "") {
                    settings.wrappedValue.ordering[s] = $0.isEmpty ? nil : $0 == "on"
                }
            }
        }
        let block = OptionValue.of(own: settings.wrappedValue.maxInst, inherited: FEXProfile.defaultBlockSize(appID: t.appID, exe: exe)) {
            PlayportText.choose("\($0) instructions", zhHans: "\($0) 条指令")
        }
        PadRow(id: "opt:maxInst", title: PlayportText.choose("Block size", zhHans: "代码块大小"), value: block.text, accessory: .chevron, changed: block.changed, style: .plain,
               reset: block.changed ? { settings.wrappedValue.maxInst = nil } : nil) {
            PadModal.shared.picker(
                title: PlayportText.choose("Block size", zhHans: "代码块大小"), context: PlayportText.choose("\(context) · x86 emulator", zhHans: "\(context) · x86 模拟器"), note: LaunchSettingsText.orderingFooter,
                options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"),
                                    detail: PlayportText.choose("\(FEXProfile.defaultBlockSize(appID: t.appID, exe: exe)), the game's profile", zhHans: "\(FEXProfile.defaultBlockSize(appID: t.appID, exe: exe))，来自游戏配置"))]
                    + FEXProfile.blockSizes.map { PadOption(id: String($0), label: PlayportText.choose("\($0) instructions", zhHans: "\($0) 条指令")) },
                selected: settings.wrappedValue.maxInst.map(String.init) ?? "") { settings.wrappedValue.maxInst = Int($0) }
        }
        let x87Profile = FEXProfile.defaultX87Reduced(appID: t.appID, exe: exe)
        let x87Name: (Bool) -> String = { $0 ? "64-bit" : "80-bit" }
        let x87 = OptionValue.of(own: settings.wrappedValue.x87Reduced, inherited: x87Profile, name: x87Name)
        PadRow(id: "opt:x87Reduced", title: PlayportText.choose("x87 precision", zhHans: "x87 精度"), value: x87.text, accessory: .chevron, changed: x87.changed,
               style: .plain, reset: x87.changed ? { settings.wrappedValue.x87Reduced = nil } : nil) {
            PadModal.shared.picker(
                title: PlayportText.choose("x87 precision", zhHans: "x87 精度"), context: PlayportText.choose("\(context) · x86 emulator", zhHans: "\(context) · x86 模拟器"), note: LaunchSettingsText.x87Footer,
                options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"), detail: PlayportText.choose("\(x87Name(x87Profile)), the game's profile", zhHans: "\(x87Name(x87Profile))，来自游戏配置")),
                          PadOption(id: "reduced", label: "64-bit"), PadOption(id: "full", label: "80-bit")],
                selected: settings.wrappedValue.x87Reduced.map { $0 ? "reduced" : "full" } ?? "") {
                settings.wrappedValue.x87Reduced = $0.isEmpty ? nil : $0 == "reduced"
            }
        }
        let cacheName: (Bool) -> String = { $0 ? PlayportText.choose("On", zhHans: "开") : PlayportText.choose("Off", zhHans: "关") }
        let cache = OptionValue.of(own: settings.wrappedValue.diskCache, inherited: FEXProfile.defaultDiskCache, name: cacheName)
        PadRow(id: "opt:diskCache", title: PlayportText.choose("Disk cache", zhHans: "磁盘缓存"), value: cache.text, accessory: .chevron, changed: cache.changed,
               style: .plain, reset: cache.changed ? { settings.wrappedValue.diskCache = nil } : nil) {
            PadModal.shared.picker(
                title: PlayportText.choose("Disk cache", zhHans: "磁盘缓存"), context: PlayportText.choose("\(context) · x86 emulator", zhHans: "\(context) · x86 模拟器"), note: LaunchSettingsText.diskCacheFooter,
                options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"), detail: cacheName(FEXProfile.defaultDiskCache)),
                          PadOption(id: "on", label: PlayportText.choose("On", zhHans: "开")), PadOption(id: "off", label: PlayportText.choose("Off", zhHans: "关"))],
                selected: settings.wrappedValue.diskCache.map { $0 ? "on" : "off" } ?? "") {
                settings.wrappedValue.diskCache = $0.isEmpty ? nil : $0 == "on"
            }
        }
        // A compatibility default's keys stay under the person's own, per key (decision 0091).
        let compat = launchSettings.compat(for: t.id)?.settings
        // Windows services (decision 0107): services.exe and the services it starts, for this play.
        // Unset, every game's default (decision 0153).
        let every = LaunchSettings.everyGame
        let services = OptionValue.of(own: settings.wrappedValue.windowsServices, compat: compat?.windowsServices,
                                      inherited: every.windowsServices ?? false, name: onOff)
        PadRow(id: "opt:windowsServices", title: PlayportText.choose("Windows services", zhHans: "Windows 服务"), value: services.text, accessory: .chevron,
               changed: services.changed, style: .plain,
               reset: services.changed ? { settings.wrappedValue.windowsServices = nil } : nil) {
            PadModal.shared.picker(
                title: PlayportText.choose("Windows services", zhHans: "Windows 服务"), context: "\(context) · Windows",
                note: PlayportText.choose("Starts Wine's service manager (services.exe) before the game, for a launcher that installs ", zhHans: "在游戏启动前运行 Wine 服务管理器（services.exe），适用于需安装")
                    + PlayportText.choose("and uses a Windows service; its services stop when the game ends.", zhHans: "和使用 Windows 服务的启动器。游戏结束时会停止这些服务。"),
                options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"),
                                    detail: compat?.windowsServices.map { PlayportText.choose("\(onOff($0)), for this game", zhHans: "\(onOff($0))，仅限此游戏") } ?? onOff(every.windowsServices ?? false)),
                          PadOption(id: "on", label: PlayportText.choose("On", zhHans: "开")), PadOption(id: "off", label: PlayportText.choose("Off", zhHans: "关"))],
                selected: settings.wrappedValue.windowsServices.map { $0 ? "on" : "off" } ?? "") {
                settings.wrappedValue.windowsServices = $0.isEmpty ? nil : $0 == "on"
            }
        }
        // The Khronos Vulkan loader (decision 0131): its vulkan-1.dll in place of Wine's, for this play.
        let khronosName: (Bool) -> String = { $0 ? "Khronos" : PlayportText.choose("Wine's", zhHans: "Wine 内置") }
        let loader = OptionValue.of(own: settings.wrappedValue.khronosVulkanLoader, compat: compat?.khronosVulkanLoader,
                                    inherited: every.khronosVulkanLoader ?? false, name: khronosName)
        PadRow(id: "opt:khronosVulkanLoader", title: PlayportText.choose("Vulkan loader", zhHans: "Vulkan 加载器"), value: loader.text, accessory: .chevron,
               changed: loader.changed, style: .plain,
               reset: loader.changed ? { settings.wrappedValue.khronosVulkanLoader = nil } : nil) {
            PadModal.shared.picker(
                title: PlayportText.choose("Vulkan loader", zhHans: "Vulkan 加载器"), context: "\(context) · Windows",
                note: PlayportText.choose("The Khronos Vulkan loader loads the Vulkan layers a game asks for, such as its overlay's; ", zhHans: "Khronos Vulkan 加载器会加载游戏请求的 Vulkan 层，例如叠加层。")
                    + PlayportText.choose("Wine's own loads none.", zhHans: "Wine 内置加载器不会加载这些层。"),
                options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"),
                                    detail: compat?.khronosVulkanLoader.map { PlayportText.choose("\(khronosName($0)), for this game", zhHans: "\(khronosName($0))，仅限此游戏") }
                                        ?? khronosName(every.khronosVulkanLoader ?? false)),
                          PadOption(id: "khronos", label: "Khronos"), PadOption(id: "wine", label: PlayportText.choose("Wine's", zhHans: "Wine 内置"))],
                selected: settings.wrappedValue.khronosVulkanLoader.map { $0 ? "khronos" : "wine" } ?? "") {
                settings.wrappedValue.khronosVulkanLoader = $0.isEmpty ? nil : $0 == "khronos"
            }
        }
        let compatKeys = LaunchSettings.keyItems(compat?.runtime ?? "", over: LaunchSettings.everyGame.runtime)
            .trimmingCharacters(in: .whitespaces)
        let compatOptions = compat?.graphicsOptions.trimmingCharacters(in: .whitespaces) ?? ""
        let forThisGame: (String) -> String? = { $0.isEmpty ? nil : PlayportText.choose("\(OptionValue.compatMarker) For this game: \($0); your own key of the same name wins", zhHans: "\(OptionValue.compatMarker) 此游戏使用 \($0)，同名自定义键优先") }
        let keys = settings.wrappedValue.runtime.trimmingCharacters(in: .whitespaces)
        PadRow(id: "opt:runtime", title: PlayportText.choose("Runtime keys", zhHans: "运行参数"),
               subtitle: LaunchSettings.unusedRuntimeKeysNote(keys) ?? forThisGame(compatKeys),
               subtitleLines: 2,
               value: keys.isEmpty ? PlayportText.choose("None", zhHans: "无") : keys, accessory: .chevron, changed: !keys.isEmpty, style: .plain,
               reset: keys.isEmpty ? nil : { settings.wrappedValue.runtime = "" }) {
            PadModal.shared.keyboard(title: PlayportText.choose("Runtime keys", zhHans: "运行参数"), text: settings.wrappedValue.runtime,
                                     placeholder: "For example inproc-sync=1 env.FEX_SMCCHECKS=mtrack",
                                     maxLength: 200) { settings.wrappedValue.runtime = $0 }
        }
        // The game's environment variables and Vulkan layers' options (decisions 0060, 0137).
        let options = settings.wrappedValue.graphicsOptions.trimmingCharacters(in: .whitespaces)
        PadRow(id: "opt:graphicsOptions", title: PlayportText.choose("Graphics options", zhHans: "图形选项"),
               subtitle: options.isEmpty || LaunchSettings.graphicsEnvironment(options) != nil ? forThisGame(compatOptions)
                   : PlayportText.choose("Not NAME=value or DXVK option items: not used", zhHans: "不符合 NAME=value 或 DXVK 选项格式，已忽略"),
               subtitleLines: 2,
               value: options.isEmpty ? PlayportText.choose("None", zhHans: "无") : options, accessory: .chevron, changed: !options.isEmpty, style: .plain,
               reset: options.isEmpty ? nil : { settings.wrappedValue.graphicsOptions = "" }) {
            PadModal.shared.keyboard(title: PlayportText.choose("Graphics options", zhHans: "图形选项"), text: settings.wrappedValue.graphicsOptions,
                                     placeholder: PlayportText.choose("For example dxvk.tilerMode=False VKD3D_CONFIG=one_time_submit", zhHans: "例如 dxvk.tilerMode=False VKD3D_CONFIG=one_time_submit"),
                                     maxLength: 300) { settings.wrappedValue.graphicsOptions = $0 }
        }
        if let app = t.appID {
            // Playport's Steam client (decision 0115) may be the game's compatibility default.
            let steamAPI = OptionValue.of(own: settings.wrappedValue.steamAPI, compat: compat?.steamAPI, inherited: every.steamAPI ?? .emulated,
                                          name: Self.steamAPIModeText)
            PadRow(id: "opt:steamAPI", title: "Steam API", value: steamAPI.text, accessory: .chevron,
                   changed: steamAPI.changed, style: .plain,
                   reset: steamAPI.changed ? { settings.wrappedValue.steamAPI = nil } : nil) {
                PadModal.shared.picker(
                    title: "Steam API", context: "\(context) · Steam",
                    note: PlayportText.choose("The game's own Steam API needs Steam running: with Playport's Steam client it finds one that ", zhHans: "游戏内置的 Steam API 需要 Steam 正在运行。Playport 的 Steam 客户端")
                        + PlayportText.choose("answers for this game only; alone, games that check for Steam will not start. ", zhHans: "仅响应该游戏的请求。若单独运行，需要检查 Steam 的游戏将无法启动。")
                        + PlayportText.choose("Changes apply from the game's next launch.", zhHans: "更改将在下次启动游戏时生效。"),
                    options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"),
                                        detail: compat?.steamAPI.map { PlayportText.choose("\(Self.steamAPIModeText($0)), for this game", zhHans: "\(Self.steamAPIModeText($0))，仅限此游戏") }
                                            ?? Self.steamAPIModeText(every.steamAPI ?? .emulated)),
                              PadOption(id: SteamAPISwap.Mode.emulated.rawValue, label: Self.steamAPIModeText(.emulated)),
                              PadOption(id: SteamAPISwap.Mode.client.rawValue, label: Self.steamAPIModeText(.client)),
                              PadOption(id: SteamAPISwap.Mode.original.rawValue, label: Self.steamAPIModeText(.original))],
                    selected: settings.wrappedValue.steamAPI?.rawValue ?? "") {
                    settings.wrappedValue.steamAPI = SteamAPISwap.Mode(rawValue: $0)
                }
            }
            developerFacts(t, app)
            PadRow(id: "opt:cloud-forget", title: PlayportText.choose("Forget the cloud sync", zhHans: "清除云同步记录"),
                   subtitle: PlayportText.choose("The next sync is a first one: a save that differs from Steam's is a conflict", zhHans: "下次将按首次同步处理。本地和云端存档不同时会提示冲突"),
                   style: .plain, hint: PlayportText.choose("Forget", zhHans: "忘记")) {
                guard !model.cloudSyncing.contains(app), !launch.running else { return }
                Task { await model.forgetCloud(app) }
            }
            let busy = model.gameProfileLoading.contains(app) || model.statsSyncing.contains(app)
            PadRow(id: "opt:steam-refresh", title: PlayportText.choose("Update from Steam", zhHans: "通过 Steam 更新"), subtitle: model.gameProfileErrors[app] ?? model.statsErrors[app],
                   value: busy ? PlayportText.choose("Asking Steam…", zhHans: "正在请求 Steam…") : nil, style: .plain, hint: PlayportText.choose("Update", zhHans: "更新")) {
                guard !busy, signedIn, !launch.running else { return }
                Task {
                    await model.loadGameProfile(app, refresh: true)
                    await model.syncStats(app)
                    await model.syncCloud(app)
                }
            }
        } else {
            developerFacts(t, nil)
        }
    }

    /// The build's facts, as grey lines.
    private func developerFacts(_ t: InstalledTitle, _ app: UInt32?) -> some View {
        let g = game
        var lines: [(String, String)] = []
        if let b = t.buildID { lines.append((PlayportText.choose("Build", zhHans: "构建版本"), String(b))) }
        if let b = g?.info.depots.buildID(branch: selectedBranch), b != t.buildID { lines.append((PlayportText.choose("Steam build", zhHans: "Steam 构建版本"), String(b))) }
        if let app { lines.append((PlayportText.choose("Steam app", zhHans: "Steam 应用"), String(app))) }
        lines.append((PlayportText.choose("Folder", zhHans: "文件夹"), "C:\\Games\\\(t.installDir)"))
        lines.append((PlayportText.choose("Executable", zhHans: "可执行文件"), t.executable ?? PlayportText.choose("none found", zhHans: "未找到")))
        if let state = steamAPIState { lines.append((PlayportText.choose("In the game's folder", zhHans: "在游戏文件夹中"), Self.steamAPIText(state))) }
        for site in steamStubs {
            lines.append(("Steam DRM", Self.steamStubText(site, mode: launchSettings.settings(for: t.id).steamAPI ?? .emulated)))
        }
        if let app, let profile = model.gameProfiles[app] {
            lines.append((PlayportText.choose("Player", zhHans: "玩家"), profile.personaName ?? PlayportText.choose("Not known yet", zhHans: "暂时未知")))
            lines.append(("DLC", profile.dlc.isEmpty ? PlayportText.choose("None owned", zhHans: "尚未拥有") : "\(profile.dlc.count) owned"))
        }
        if let note = t.note { lines.append((PlayportText.choose("Note", zhHans: "提示"), note)) }
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(lines.indices, id: \.self) { i in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(lines[i].0).foregroundStyle(PP.muted)
                    Spacer(minLength: 8)
                    Text(lines[i].1).foregroundStyle(PP.soft).multilineTextAlignment(.trailing)
                }
                .font(.system(size: 12))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
    }

    private static func steamAPIModeText(_ m: SteamAPISwap.Mode) -> String {
        switch m {
        case .emulated: PlayportText.choose("Playport's emulator", zhHans: "Playport 模拟器")
        case .client: PlayportText.choose("Playport's Steam client", zhHans: "Playport 的 Steam 客户端")
        case .original: PlayportText.choose("The game's own", zhHans: "游戏自带")
        }
    }

    private static func steamStubText(_ site: SteamStub.Site, mode: SteamAPISwap.Mode) -> String {
        if site.info.unsupported != nil { return PlayportText.choose("\(site.info.label), can't be removed yet", zhHans: "\(site.info.label)，暂时无法移除") }
        if site.removed { return mode.removesSteamStub ? PlayportText.choose("Removed (\(site.info.label))", zhHans: "已移除（\(site.info.label)）") : PlayportText.choose("Removed; back at next launch", zhHans: "已移除，下次启动时恢复") }
        return mode.removesSteamStub ? PlayportText.choose("\(site.info.label), removed at next launch", zhHans: "\(site.info.label)，下次启动时移除") : site.info.label
    }

    private static func steamAPIText(_ s: SteamAPISwap.State) -> String {
        switch s {
        case .none: PlayportText.choose("No steam_api", zhHans: "未找到 steam_api")
        case .original: PlayportText.choose("The game's own", zhHans: "游戏自带")
        case .emulated: PlayportText.choose("Playport's emulator", zhHans: "Playport 模拟器")
        case .mixed: PlayportText.choose("Partly swapped", zhHans: "部分已替换")
        }
    }
    #endif

    // MARK: achievements

    /// The game's achievements on Steam: unlocked ones first, newest first, then the rest.
    private var achievementsPanel: some View {
        let s = stats
        let all = s?.schema.achievements ?? []
        let sorted = all.enumerated().sorted { l, r in
            let lt = s?.unlockTime(l.element) ?? 0, rt = s?.unlockTime(r.element) ?? 0
            let lu = s?.unlocked(l.element) ?? false, ru = s?.unlocked(r.element) ?? false
            if lu != ru { return lu }
            if lu, lt != rt { return lt > rt }
            return l.offset < r.offset
        }.map(\.element)
        return VStack(alignment: .leading, spacing: 3) {
            Text(PlayportText.choose("\(context) · \(s?.unlockedCount ?? 0) of \(all.count)", zhHans: "\(context) · 已解锁 \(s?.unlockedCount ?? 0)/\(all.count)")).font(.system(size: 12)).foregroundStyle(PP.muted)
                .padding(.horizontal, 14)
            Text(PlayportText.choose("Achievements", zhHans: "成就")).font(PP.display(22)).foregroundStyle(PP.text)
                .padding(.horizontal, 14).padding(.bottom, 6)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 3) {
                        ForEach(sorted.indices, id: \.self) { i in
                            achievementRow(sorted[i], s, id: "ach:\(i)")
                        }
                        if !(s?.schema.achievements.isEmpty ?? true) {
                            Text(PlayportText.choose("From Steam. What a play unlocks goes to Steam when Playport next opens.", zhHans: "成就来自 Steam。下次打开 Playport 时，会将新解锁的成就同步至 Steam。"))
                                .font(.system(size: 12)).foregroundStyle(PP.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14).padding(.top, 8)
                        }
                    }
                    .padding(.bottom, 18)
                }
                .onChange(of: focus.focused) { _, id in
                    guard let id, id.hasPrefix("ach:") else { return }
                    withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) }
                }
            }
        }
        .padding(.top, 18).padding(.leading, 20).padding(.trailing, 28)
    }

    private func achievementRow(_ a: StatsSchema.Achievement, _ s: UserStatsSnapshot?, id: String) -> some View {
        let unlocked = s?.unlocked(a) ?? false
        let time = s?.unlockTime(a) ?? 0
        let selected = focus.focused == id
        let hidden = a.hidden && !unlocked
        return HStack(spacing: 12) {
            Image(systemName: unlocked ? "trophy.fill" : "lock.fill")
                .font(.system(size: 14))
                .foregroundStyle(unlocked ? PP.accent : selected ? Color(hex: 0x3A4452) : PP.muted)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(hidden ? PlayportText.choose("Hidden achievement", zhHans: "隐藏成就") : a.text(a.displayName)).font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? PP.background : unlocked ? PP.text : PP.soft)
                let desc = hidden ? PlayportText.choose("Unlock it to see what it is.", zhHans: "解锁后即可查看。") : a.text(a.description)
                if !desc.isEmpty, desc != a.name {
                    Text(desc).font(.system(size: 12)).foregroundStyle(selected ? Color(hex: 0x3A4452) : PP.muted)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            if unlocked, time > 0 {
                Text(Date(timeIntervalSince1970: TimeInterval(time)).formatted(date: .abbreviated, time: .omitted))
                    .font(.system(size: 12)).foregroundStyle(selected ? Color(hex: 0x3A4452) : PP.muted)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 5)
        .frame(minHeight: 44)
        .background(selected ? PP.text : .clear, in: RoundedRectangle(cornerRadius: 10))
        .padItem(id, hint: "", cornerRadius: 10, ring: false) {}
    }
}

/// The page's buttons, each at its full width and in order, starting a new row where the next
/// would not fit, so no label is cut to a letter on a phone in landscape.
private struct PageButtonRows: Layout {
    var spacing: CGFloat = 12
    var rowSpacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + rowSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.minX
            for (i, size) in zip(row.indices, row.sizes) {
                subviews[i].place(at: CGPoint(x: x, y: y + row.height / 2), anchor: .leading,
                                  proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + rowSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var sizes: [CGSize] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// Each button at its ideal size (narrowed only when it alone is wider than the rows).
    private func rows(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for i in subviews.indices {
            var size = subviews[i].sizeThatFits(.unspecified)
            if size.width > width { size = subviews[i].sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if !row.indices.isEmpty, row.width + spacing + size.width > width {
                rows.append(row)
                row = Row()
            }
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(i)
            row.sizes.append(size)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

// MARK: buttons

/// The page's big amber button (Play, Install), with A on it.
private struct PrimaryButton: View {
    let id: String
    let title: String
    var enabled = true
    let hint: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            PadGlyph(button: .a, inverted: enabled)
            Text(title).font(PP.display(20)).lineLimit(1)
        }
        .foregroundStyle(enabled ? PP.onAccent : PP.muted)
        .padding(.leading, 14).padding(.trailing, 26)
        .frame(height: 52)
        .background(enabled ? PP.accent : PP.raised, in: RoundedRectangle(cornerRadius: 12))
        .padItem(id, hint: hint, cornerRadius: 12) { if enabled { action() } }
    }
}

/// A dark button beside it (achievements, Options, Update), with its button glyph when it has one.
private struct SecondaryButton: View {
    let id: String
    let systemImage: String?
    let title: String
    var glyph: NavButton?
    var enabled = true
    let hint: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 14)) }
            Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            if let glyph { PadGlyph(button: glyph).padding(.leading, 2) }
        }
        .foregroundStyle(enabled ? PP.text : PP.muted)
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(PP.surface.opacity(0.92), in: RoundedRectangle(cornerRadius: 10))
        .padItem(id, hint: hint, cornerRadius: 10) { if enabled { action() } }
    }
}

// MARK: report a problem

/// Report a problem: the system share sheet with the app's log (playport.log in the
/// player's app, s1-host.log in a dev build, which hold the game's last run) and the
/// logs a game left on drive C, for the player to send where they like.
@MainActor
enum ProblemReport {
    static func files() -> [URL] {
        let fm = FileManager.default
        var urls = [AppLog.url]
        #if PLAYPORT_RELEASE
        urls.append(AppLog.url.deletingLastPathComponent().appendingPathComponent(AppLog.previousName))
        #endif
        let driveC = LibraryModel.paths.games.deletingLastPathComponent()
        urls += ((try? fm.contentsOfDirectory(at: driveC, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "log" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return urls.filter { fm.fileExists(atPath: $0.path) }
    }

    static func share(_ t: InstalledTitle) {
        let urls = files()
        Task { @MainActor in
            let zip = await archive(urls, name: t.id)
            LibraryModel.log("report a problem for \(t.id): sharing \(urls.map(\.lastPathComponent).joined(separator: ", "))"
                             + (zip.map { " as \($0.lastPathComponent)" } ?? " (not zipped)"))
            present(zip.map { [$0] } ?? urls)
        }
    }

    /// `urls` as one zip in the temporary folder, which a GitHub issue takes and a
    /// paste site does not need to (PLA-21): `Playport-report-<id>-<time>.zip`, with
    /// the files in a folder of that name. iOS zips a folder for upload
    /// (NSFileCoordinator's forUploading, through the queue form: the blocking form's
    /// non-escaping block makes Swift record this file's full path for its escape check);
    /// nil when that fails, and the files go as they are.
    static func archive(_ urls: [URL], name id: String) async -> URL? {
        guard !urls.isEmpty else { return nil }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(PlayportText.choose("Report a problem", zhHans: "报告问题"), isDirectory: true)
        try? fm.removeItem(at: root)   // the last report's
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let safe = String(id.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
        let base = "Playport-report-\(safe)-\(stamp.string(from: Date()))"
        let folder = root.appendingPathComponent(base, isDirectory: true)
        let zip = root.appendingPathComponent(base + ".zip")
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for u in urls { try fm.copyItem(at: u, to: folder.appendingPathComponent(u.lastPathComponent)) }
        } catch {
            LibraryModel.log("report a problem: could not gather the logs: \(error)")
            return nil
        }
        let intent = NSFileAccessIntent.readingIntent(with: folder, options: .forUploading)
        let failure: String? = await withCheckedContinuation { done in
            NSFileCoordinator().coordinate(with: [intent], queue: OperationQueue()) { error in
                if let error { return done.resume(returning: "\(error)") }
                do {
                    try FileManager.default.moveItem(at: intent.url, to: zip)
                    done.resume(returning: nil)
                } catch {
                    done.resume(returning: "\(error)")
                }
            }
        }
        try? fm.removeItem(at: folder)
        if let failure {
            LibraryModel.log("report a problem: could not zip the logs: \(failure)")
            return nil
        }
        return fm.fileExists(atPath: zip.path) ? zip : nil
    }

    /// The system share sheet with `urls` (also a dev build's Settings › Developer › logs).
    static func present(_ urls: [URL]) {
        guard !urls.isEmpty,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                  .first(where: { $0.activationState == .foregroundActive }),
              var top = scene.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        }
        top.present(sheet, animated: true)
        shown = sheet
    }

    /// The share sheet `present` put up, while it is on screen. It takes no
    /// controller focus, so the shell keeps the pad's presses from the page
    /// under it (AppShell.press) and B closes it.
    private static weak var shown: UIViewController?
    static var sheetUp: Bool { shown.map { $0.presentingViewController != nil && !$0.isBeingDismissed } ?? false }

    /// A pad press while the sheet is up: B closes it, the rest do nothing.
    static func sheetPress(_ b: NavButton) {
        if b == .b { shown?.dismiss(animated: true) }
    }
}

/// What the player is told about JIT before and during a launch (JitProvider).
enum JitNote {
    static let beforePlay = PlayportText.choose("JIT comes from Playport's own helper over LocalDevVPN, which Play turns on when it is off.", zhHans: "Playport 内置助手通过 LocalDevVPN 启用 JIT。若尚未连接，点“开始游戏”时会自动连接。")
    static let waiting = PlayportText.choose("Playport's JIT helper is attaching. Keep Playport open.", zhHans: "JIT 助手正在连接，请保持 Playport 打开。")
    static let waitingForStikDebug = PlayportText.choose("Waiting for StikDebug to enable JIT. It comes back to Playport when it is done.", zhHans: "正在等待 StikDebug 启用 JIT，完成后将返回 Playport。")
    static let waitingForAnotherApp = PlayportText.choose("Waiting for JIT from another app. Enable JIT for Playport there now, with the universal.js script.", zhHans: "正在等待其他应用启用 JIT。请在该应用中使用 universal.js 为 Playport 启用 JIT。")

    /// Why a game ended on running out of its JIT pool (LaunchMessage). Every Play
    /// gets the same pool (JitPool.sizeMB, decision 0184); only a dev build's simulated
    /// one is smaller. One that went on running was ended by the restart (decision 0030).
    static func outOfMemory(_ part: JitPool.Exhaustion, poolMB: Int) -> String {
        let what = switch part {
        case .head: PlayportText.choose("the game's program files", zhHans: "游戏程序文件")
        case .tail: PlayportText.choose("the code Playport translated for it", zhHans: "Playport 翻译的代码")
        case .alias: PlayportText.choose("the code the game compiled as it ran", zhHans: "游戏运行时编译的代码")
        }
        let size = poolMB > 0 ? "\(ByteCount.format(mb: poolMB)) of " : ""
        let more = poolMB > 0 && poolMB < JitPool.sizeMB
            ? PlayportText.choose("Less than usual was set aside: Settings › Developer's Simulated JIT memory makes it smaller.", zhHans: "预留内存低于正常值。“设置 › 开发者”中的模拟 JIT 内存选项会减少预留量。")
            : PlayportText.choose("This game needs more than Playport sets aside.", zhHans: "此游戏所需的内存超出预留量。")
        return PlayportText.choose("Playport set aside \(size)JIT memory for the game, and \(what) filled it. \(more)", zhHans: "Playport 为游戏预留了 \(size)的 JIT 内存，已被\(what)用尽。\(more)")
    }

    /// Why a game ended on FEX's host band filling (LaunchMessage, decision 0120): its size is
    /// fixed, so there is nothing to set; what fills it is the game's threads, with its launcher's.
    static let outOfEmulatorMemory = PlayportText.choose("The x86 emulator keeps a fixed amount of memory for every thread ", zhHans: "x86 模拟器为游戏和启动器的每个线程预留固定内存。")
        + PlayportText.choose("the game and its launcher run, and their threads filled it. This game runs more threads than Playport can hold.", zhHans: "当前线程数量超出 Playport 可承载的上限，预留内存已耗尽。")
}
