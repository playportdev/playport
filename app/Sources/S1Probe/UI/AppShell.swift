// SPDX-License-Identifier: GPL-3.0-or-later
// The product UI's frame (docs/design/2026-09-28-gamepad-ui/), landscape and
// driven by a controller: a top bar with Home, Library and Downloads (LB and
// RB), the Downloads badge, the controller's battery and the gear for
// Settings (≡); the page; and a footer naming what each button does, each
// entry also a tap. Presses come from PadRouter; directions and A go to the
// focus ring (PadFocus), the rest to the footer's entries. Touch works
// everywhere. A title's landscape screen replaces all of it (TitleLaunch).
//
// Settings (SettingsView.swift) replaces the whole frame: its list and a
// section, B back to the list and out. Downloads (DownloadsView.swift) names
// its own Y and X for the ringed job, and Download mode covers the whole
// frame, woken by any press. The game page (GameDetailView.swift) names its
// own buttons: A on the ringed control, X Game options, B back; in the
// options panel Y puts the ringed setting back to its default. The Controller
// page (ControllerMapView.swift), over a game page or in Settings' place,
// takes every press and names its own: A, LB RB the mode, Y back to the default
// (or the row to the preset), B back. The layout editor (LayoutEditorView.swift,
// from Game options › Controls) covers the whole frame over the game's art and
// takes every press, naming its own. The first-run
// checklist (SetupView.swift) replaces the pages on a first run or from
// Settings › Setup check. Sign in to Steam (SignInView.swift) covers
// whichever of them opened it.

import HostIOKit
import PlayportKit
import SwiftUI
import UniformTypeIdentifiers

struct AppShell: View {
    typealias Page = AppNavigation.Page

    @StateObject private var model = SteamAccountModel()
    @ObservedObject private var library = LibraryModel.shared
    @ObservedObject private var nav = AppNavigation.shared
    @ObservedObject private var focus = PadFocus.shared
    @ObservedObject private var setup = JitSetup.shared
    @ObservedObject private var grid = LibraryGrid.shared
    @ObservedObject private var modal = PadModal.shared
    @ObservedObject private var gamePage = GamePageState.shared
    @ObservedObject private var setupState = SetupState.shared
    @ObservedObject private var opening = AppOpening.shared
    @Environment(\.launchingFromPage) private var launchingFromPage
    @Environment(\.scenePhase) private var scenePhase
    @State private var importing = false
    /// What the one Files picker is open for: a pairing file, or a game (UI/Import.swift).
    @State private var importingGame = false
    @ObservedObject private var gog = GOGAccount.shared
    @ObservedObject private var epic = EpicAccount.shared
    @ObservedObject private var layoutEditor = LayoutEditorSession.shared

    var body: some View {
        VStack(spacing: 0) {
            if !nav.settings && !nav.setup && !nav.signIn && !nav.onGamePage { TopBar(installs: model.installs).openingChrome() }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if !panelUp {
                PadFooter(hints: hints).overlay(alignment: .leading) {
                    // The checklist's grey note at the left (Setup.dc.html).
                    if onSetup, !modal.isUp { Text(SetupView.footerNote).font(.system(size: 12)).foregroundStyle(PP.muted).padding(.leading, 44) }
                    if nav.signIn, !modal.isUp { Text(SignInView.footerNote).font(.system(size: 12)).foregroundStyle(PP.muted).padding(.leading, 44) }
                }
                // A picker or the keyboard draws its own footer; this one would show
                // through its scrim beside it. Hidden, not removed, so the page keeps its height.
                .opacity(modal.isUp ? 0 : 1)
                .openingChrome()
                .padding(.bottom, Self.footerBottom)
                // Its own colour, over a game page's art too.
                .background(PP.background.ignoresSafeArea(edges: [.horizontal, .bottom]))
            }
        }
        // The layout editor (Game options › Controls › Edit on-screen layout) covers the page and its
        // footer, over the game's art; the page's items leave the focus ring meanwhile.
        .opacity(layoutEditor.isUp(.gameOptions) ? 0 : 1)
        .transformPreference(PadItemsKey.self) { if layoutEditor.isUp(.gameOptions) { $0 = [:] } }
        // The footer sits low, in the home indicator's inset, on every page.
        .ignoresSafeArea(.container, edges: .bottom)
        // Under a game page's panel the footer sits at the left, beside it (GameOptions.dc.html).
        .overlay(alignment: .bottomLeading) {
            // A picker over it draws its own there.
            if panelUp, !modal.isUp, !layoutEditor.isUp(.gameOptions) {
                PadFooter(hints: hints, leading: true).frame(maxWidth: .infinity).padding(.trailing, 410)
                    .padding(.bottom, Self.footerBottom)
            }
        }
        // A game's page: its hero art fills the screen behind it, dimmed as the launch screen
        // shows it (UI/LaunchViews.swift GameHeroArt). Clear once Play is
        // pressed: the launch screen's identical art under the diving page shows through.
        .backgroundPreferenceValue(PageArtKey.self) { art in
            if launchingFromPage {
                Color.clear
            } else if let art {
                ZStack { PP.background; GameHeroArt { art.view } }.ignoresSafeArea()
            } else {
                PP.background.ignoresSafeArea()
            }
        }
        // The layout editor over the game's art (UI/LayoutEditorView.swift), under its pickers.
        .overlay { if layoutEditor.isUp(.gameOptions) { LayoutEditorView(inGame: false) } }
        // The controller keyboard or a picker, over everything with its own footer.
        .overlay { PadModalHost().animation(.easeOut(duration: 0.15), value: modal.isUp) }
        // Download mode: black, over everything, until a button or a tap (DownloadsView.swift).
        .overlay { DownloadModeView(installs: model.installs) }
        // The opening animation, over everything until Home's cards have landed (UI/AppOpening.swift).
        .overlay { if opening.covering { OpeningView() } }
        // Dev builds: Settings › Developer › Black screen, over everything (Dev/BlackScreen.swift).
        .overlay {
            #if !PLAYPORT_RELEASE
            BlackScreenView()
            XboxSignInPresenter()
            #endif
        }
        .padFocusRoot()
        .onReceive(PadRouter.shared.presses) { press($0) }
        // Choosing a pairing file (the checklist's step on iOS 26, Setup check's import), or a
        // game to import (Library › Add a game): touch only, as Files is. One picker for both:
        // SwiftUI presents only one fileImporter per hierarchy reliably.
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: importingGame ? GameImports.contentTypes : [.propertyList, .xml, .data]) { result in
            if importingGame {
                guard case let .success(url) = result else { return }
                Task {
                    if let refusal = await GameImports.shared.picked(url) {
                        PadModal.shared.picker(title: PlayportText.choose("Can't import \(url.lastPathComponent)", zhHans: "无法导入 \(url.lastPathComponent)"), note: refusal,
                                               options: [PadOption(id: "ok", label: PlayportText.choose("OK", zhHans: "确定"))], selected: "ok") { _ in }
                    }
                }
            } else {
                BuiltInJitStatus.shared.importPairingFile(result)
            }
        }
        .onReceive(SettingsImport.requests) {
            importingGame = false
            importing = true
        }
        // GOG's and Epic's sign-in pages (touch: a web page, as iOS draws it; decision 0058).
        .sheet(isPresented: $gog.signingIn) { GOGSignInSheet() }
        .sheet(isPresented: $epic.signingIn) { EpicSignInSheet() }
        .onReceive(GameImports.requests) {
            importingGame = true
            importing = true
        }
        .environmentObject(model)
        .preferredColorScheme(.dark)
        .tint(PP.accent)
        .onAppear {
            PadRouter.shared.start()
            DownloadDimmer.shared.start(installs: model.installs)
            if scenePhase == .active { model.sceneBecameActive() }
            library.refresh()
            // Until each store has listed its games (today Steam's restore and list) and
            // Home's art is loaded, the opening animation covers the shell.
            opening.run { [model, library] in
                while !model.listedOnce || !library.scannedOnce { try? await Task.sleep(for: .milliseconds(50)) }
                await HomeView.loadArt(titles: library.catalog.titles, model: model)
            }
            // Built-in JIT's readiness check, once per launch, so Play rarely waits for the DDI mount.
            BuiltInJitStatus.shared.checkOnce()
            // A first run: the checklist (UI/SetupView.swift).
            SetupState.shared.showAtStartIfFirstRun()
            // A Play the restart after its prerequisites continues (AppRestart, decision 0084).
            AppRestart.shared.continuePlay()
            #if !PLAYPORT_RELEASE
            BlackScreen.restoreAtStart()
            XboxLapses.shared.atStart()  // an Xbox copy's removal after its licence lapsed (dev only, 0181)
            UIDriver.startIfRequested()
            UIDriver.sceneChanged(active: scenePhase == .active)
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.sceneBecameActive()
                library.refresh()
            } else {
                model.sceneLeftActive()
                DownloadDimmer.shared.sceneLeftActive()
                #if !PLAYPORT_RELEASE
                BlackScreen.shared.wake()
                #endif
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if nav.signIn {
            SignInView()
        } else if nav.settings {
            if nav.settingsControllerMap {
                // Settings › Controls › Controller, in Settings' place (UI/ControllerMapView.swift).
                ControllerMapView(target: .defaults)
            } else {
                SettingsView()
            }
        } else if nav.setup {
            SetupView()
        } else {
            switch nav.page {
            case .home: HomeView(installs: model.installs)
            case .library: LibraryView(installs: model.installs)
            case .downloads: DownloadsPage(installs: model.installs)
            }
        }
    }

    /// The footer's distance from the screen's bottom edge, inside the home indicator's inset.
    static let footerBottom: CGFloat = 9

    /// Game options or the achievements over a game page: the panel runs to the bottom.
    /// The Controller page covers the whole page instead, over the footer as every screen has it.
    private var panelUp: Bool { nav.onGamePage && !nav.gamePanels.isEmpty && nav.gamePanels.last != .controller }

    /// The first-run checklist is the screen (not Settings over it).
    private var onSetup: Bool { nav.setup && !nav.settings && !nav.signIn }

    // MARK: buttons

    /// The footer: what each button does here.
    private var hints: [PadHint] {
        if nav.signIn { return SignInState.shared.hints(model) }
        if ControllerMapRing.isUp { return ControllerMapRing.hints }
        if nav.onGamePage { return gamePageHints }
        if onSetup { return SetupView.hints() }
        var h: [PadHint] = []
        if let a = focus.hint, !a.isEmpty {
            h.append(PadHint(button: .a, label: a) { focus.activate() })
        }
        if nav.settings {
            // Settings.dc.html: A on the ringed row, B back to the list, then out.
            return h + [PadHint(button: .b, label: SettingsRing.backLabel) { _ = SettingsRing.press(.b) }]
        }
        if nav.page == .downloads {
            h += DownloadsPage.hints(model.installs, focused: focus.focused)
            // Main sections switch with LB/RB; B never leaves this page.
            return h + [PadHint(button: .menu, label: PlayportText.choose("Settings", zhHans: "设置")) { _ = nav.open("settings") }]
        }
        if !nav.settings, nav.page == .library {
            let grid = LibraryGrid.shared
            h.append(PadHint(button: .lt, label: PlayportText.choose("Store", zhHans: "商店"), action: { grid.step(1) }, also: .rt))
            h.append(PadHint(button: .view, label: PlayportText.choose("Filter & sort", zhHans: "筛选与排序")) { grid.openFilterSort() })
            h.append(PadHint(button: .y, label: PlayportText.choose("Search", zhHans: "搜索")) { grid.openSearch() })
            // Add a game (UI/Import.swift): on every filter, not only at the grid's end.
            h.append(PadHint(button: .x, label: PlayportText.choose("Add a game", zhHans: "添加游戏")) { GameImports.requests.send() })
            if !grid.search.isEmpty {
                h.append(PadHint(button: .b, label: PlayportText.choose("Clear search", zhHans: "清除搜索")) { grid.clearSearch() })
                return h + [PadHint(button: .menu, label: PlayportText.choose("Settings", zhHans: "设置")) { _ = nav.open("settings") }]
            }
        }
        if nav.canGoBack {
            h.append(PadHint(button: .b, label: PlayportText.choose("Back", zhHans: "返回")) { _ = nav.back() })
        }
        if !nav.settings {
            h.append(PadHint(button: .menu, label: PlayportText.choose("Settings", zhHans: "设置")) { _ = nav.open("settings") })
        }
        return h
    }

    /// The game page's footer (Game.dc.html, GameOptions.dc.html): A on the ringed control, X
    /// its Game options (or the version, for a game not installed), B its origin; in the
    /// options panel Y puts the ringed setting back to its default and B closes it.
    private var gamePageHints: [PadHint] {
        var h: [PadHint] = []
        if nav.gamePanels.last != .achievements, let a = focus.hint, !a.isEmpty {
            h.append(PadHint(button: .a, label: a) { focus.activate() })
        }
        switch nav.gamePanels.last {
        case .options?:
            if focus.canReset { h.append(PadHint(button: .y, label: PlayportText.choose("Back to default", zhHans: "恢复默认")) { focus.resetFocused() }) }
            h.append(PadHint(button: .b, label: PlayportText.choose("Close", zhHans: "关闭")) { _ = nav.back() })
        case .achievements?:
            h.append(PadHint(button: .b, label: nav.gamePanels.count > 1 ? PlayportText.choose("Game options", zhHans: "游戏选项") : PlayportText.choose("Close", zhHans: "关闭")) { _ = nav.back() })
        case .controller?:
            return ControllerMapRing.hints
        case .gyro?:
            // "Back", not "Game options": three hints must fit beside the test area.
            if focus.canReset { h.append(PadHint(button: .y, label: PlayportText.choose("Back to default", zhHans: "恢复默认")) { focus.resetFocused() }) }
            h.append(PadHint(button: .b, label: PlayportText.choose("Back", zhHans: "返回")) { _ = nav.back() })
        case nil:
            if let x = gamePage.x { h.append(PadHint(button: .x, label: x.label, action: x.action)) }
            h.append(PadHint(button: .b, label: nav.gameBackLabel) { _ = nav.back() })
        }
        return h
    }

    private func press(_ b: NavButton) {
        // The opening animation covers the shell: nothing to press yet.
        if opening.covering { return }
        #if !PLAYPORT_RELEASE
        // The black screen: any button wakes it, and does nothing else.
        if BlackScreen.shared.shown { return BlackScreen.shared.wake() }
        #endif
        // Download mode: any button wakes it, and does nothing else.
        let dimmer = DownloadDimmer.shared
        if dimmer.dimmed { return dimmer.wake() }
        dimmer.input()
        // A sheet over the shell (JIT setup) has the screen; alerts take touch only.
        guard !setup.presented else { return }
        // The system share sheet (Report a problem, a dev build's logs): B closes it.
        if ProblemReport.sheetUp { return ProblemReport.sheetPress(b) }
        // The controller keyboard or a picker takes every press while it is up.
        if modal.isUp { return modal.press(b) }
        // The layout editor takes every other press while it is up (UI/LayoutEditorView.swift).
        if layoutEditor.isUp(.gameOptions) { return layoutEditor.press(b) }
        // Sign in to Steam covers everything under it (UI/SignInView.swift).
        if nav.signIn { return SignInState.shared.press(b, model) }
        // The Controller page: its ring, LB and RB, A, Y and B (UI/ControllerMapView.swift).
        if ControllerMapRing.press(b) { return }
        // Settings keeps the ring on its list or in the shown section (SettingsView.swift).
        if nav.settings, SettingsRing.press(b) { return }
        // The checklist: its steps with left and right or LB and RB (UI/SetupView.swift).
        if onSetup, SetupRing.press(b) { return }
        // The Library's store column and LT/RT (UI/LibraryView.swift).
        if LibraryRing.press(b) { return }
        switch b {
        case .up: focus.move(.up)
        case .down: focus.move(.down)
        case .left: focus.move(.left)
        case .right: focus.move(.right)
        case .a: focus.activate()
        case .lb, .rb:
            guard !nav.settings, !nav.onGamePage else { return }
            nav.step(b == .lb ? -1 : 1)
        default:
            hints.first { $0.button == b }?.action()
        }
    }
}

/// LB, the three pages, RB; the controller and its battery; the gear.
private struct TopBar: View {
    @ObservedObject var installs: Downloads
    @ObservedObject private var nav = AppNavigation.shared
    @ObservedObject private var router = PadRouter.shared

    var body: some View {
        HStack(spacing: 6) {
            Button { router.send(.lb) } label: { PadGlyph(button: .lb) }.buttonStyle(.plain)
            ForEach(AppNavigation.Page.allCases, id: \.self) { p in
                Button { nav.show(p) } label: {
                    // The Downloads count sits in the page's pill, highlighted with it.
                    HStack(spacing: 5) {
                        Text(p.title)
                            .font(PP.display(15, .semibold))
                            .foregroundStyle(nav.page == p ? PP.background : PP.muted)
                        if p == .downloads, !installs.jobs.isEmpty {
                            Text("\(installs.jobs.count)")
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(PP.background)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(PP.accent, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(nav.page == p ? PP.text : .clear, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("page-\(p.rawValue)")
            }
            Button { router.send(.rb) } label: { PadGlyph(button: .rb) }.buttonStyle(.plain)
            Spacer(minLength: 8)
            if nav.page == .downloads {
                StorageBar()
            } else {
                HStack(spacing: 6) {
                    Image(systemName: router.controller == nil ? "gamecontroller" : "gamecontroller.fill")
                    Text(controllerText).lineLimit(1)
                }
                .font(.system(size: 13)).foregroundStyle(PP.muted)
            }
            Button { _ = nav.open("settings") } label: {
                Image(systemName: "gearshape").font(.system(size: 15))
                    .foregroundStyle(PP.soft)
                    .frame(width: 30, height: 30)
                    .background(PP.raised, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 10)
            .accessibilityLabel(PlayportText.choose("Settings", zhHans: "设置"))
        }
        .frame(height: 48)
    }

    private var controllerText: String {
        guard let c = router.controller else { return PlayportText.choose("No controller", zhHans: "未连接手柄") }
        guard let b = c.battery else { return c.name }
        return "\(c.name) \(b)%" + (c.charging ? " ⚡︎" : "")
    }
}
