// SPDX-License-Identifier: GPL-3.0-or-later
// Settings (docs/design/2026-09-28-gamepad-ui/Settings.dc.html,
// SettingsGraphics.dc.html): the sections down the left (PlayportKit
// SettingsSection), the one the ring is on shown at the right. The ring moves
// down the list with up and down, which shows each section; right goes into
// it, left and B come back to the list, B there closes Settings (AppShell's
// `settingsPress`). Every row is on the ring, and a tap does what A does.
//
// - Accounts: Steam's, SteamAccountSettings (AccountView.swift); GOGAccountSettings and EpicAccountSettings after it.
// - Graphics: what every game launches with unless its Game options change
//   it (LaunchSettingsStore.global): resolution, frame rate limit and
//   Direct3D, changed with left and right, each "Default · X" while it follows
//   Playport's default; and the performance overlay (UI/PerformanceOverlay.swift).
// - Downloads: PlayportKit DownloadPreferences (the download queue reads
//   them) and Steam Cloud's switch (SteamAccountModel.cloudKey).
// - Controls: when the on-screen controls show, every game's starting layout
//   (`controls.startingLayout`; Suggested for the game, else a layout), their
//   opacity, the Gamepad layout's d-pad and right stick, and haptics
//   (PlayportKit ControlsDefaults; UI/TouchControlsView.swift), gyro aim's
//   defaults (UI/GyroAimView.swift, the `gyro.*` keys), every
//   controller connected, with its battery and whether it has a gyro (PadRouter),
//   and the Controller page for every game's default controller map
//   (UI/ControllerMapView.swift, `controls.controllerMap`, `controls.lookSpeed`).
// - Storage: free space and each game's size; A opens the game's page. Steamworks Shared
//   (Steam's redistributables) with its size and Remove, and the emulator cache with Clear.
// - Setup check: JIT, LocalDevVPN and memory (SetupCheckSettings.swift).
// - Launchers, dev builds only for now: each publisher's launcher with Open (LaunchersSettings.swift).
// - About: the build, the copyright and the licences (LicencesView.swift),
//   whose pages show in its place; B on one of their rows goes back a page.
// - Developer, dev builds only (Dev/DeveloperSettings.swift, decision 0009).

import Combine
import HostIOKit
import PlayportKit
import SteamClientKit
import SwiftUI
import UniformTypeIdentifiers
import WineHost

extension SettingsSection {
    /// The list entry's focus item.
    var navItem: String { "set:nav:" + rawValue }

    static func isNavItem(_ id: String) -> Bool { id.hasPrefix("set:nav:") }

    /// The sections this build shows.
    static var shown: [SettingsSection] {
        #if PLAYPORT_RELEASE
        all(developer: false)
        #else
        all(developer: true)
        #endif
    }
}

struct SettingsView: View {
    @ObservedObject private var navigation = AppNavigation.shared
    @ObservedObject private var focus = PadFocus.shared
    @State private var scrollPosition = ScrollPosition()
    @State private var scrollOffset: CGFloat = 0

    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            sidebar.frame(width: 190)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 44).padding(.top, 12)
        // The height the shell offers, from the top: a sidebar a few points taller must
        // not push the shell's footer off its place.
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        .task(id: navigation.pageSection) {
            // A dev build's `open:settings#SECTION`.
            guard navigation.settings, let name = navigation.pageSection else { return }
            if let s = SettingsSection.named(name), SettingsSection.shown.contains(s) {
                navigation.settingsSection = s
                try? await Task.sleep(for: .milliseconds(200))
                // `gyro`: Controls, at its Gyro aim rows; `jitdump`: Developer, at its JIT pool
                // dump switch; `controller`: its Controller page.
                if name == "controller" {
                    navigation.pageSection = nil
                    return navigation.openSettingsControllerMap()
                }
                focus.ring(name == "gyro" ? "set:" + GyroDefaultsRows.id(.output) : name == "jitdump" ? "set:dev:jitDump" : s.navItem)
            }
            navigation.pageSection = nil
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(PlayportText.choose("Settings", zhHans: "设置")).font(PP.display(26)).foregroundStyle(PP.text)
                .padding(.horizontal, 14).padding(.bottom, 10)
            // The list scrolls when the sections outgrow the height (a landscape phone
            // with the developer section); the ring keeps its entry in view.
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(SettingsSection.shown, id: \.self) { s in
                            let on = navigation.settingsSection == s
                            Text(s.title)
                                .font(.system(size: 15, weight: on ? .semibold : .medium))
                                .foregroundStyle(on ? PP.background : PP.soft)
                                .padding(.horizontal, 14)
                                .frame(maxWidth: .infinity, minHeight: 37, alignment: .leading)
                                .background(on ? PP.text : .clear, in: RoundedRectangle(cornerRadius: 10))
                                .padItem(s.navItem, hint: PlayportText.choose("Open", zhHans: "打开"), cornerRadius: 10) {
                                    navigation.settingsSection = s
                                    SettingsRing.enter()
                                }
                                .id(s.navItem)
                        }
                    }
                    // Room for the ring, 6 pt outside a row, which the scroll view would clip.
                    .padding(8).padding(.bottom, 12)
                }
                .padding(-8)
                .onChange(of: navigation.settingsSection) { _, s in
                    withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(s.navItem) }
                }
            }
        }
    }

    private var content: some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        section(navigation.settingsSection)
                    }
                    // Room for the ring, 6 pt outside a row, which the scroll view would clip.
                    .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 20)
                }
                .padding(.horizontal, -8)
                .scrollPosition($scrollPosition)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
                    scrollOffset = offset
                }
                // Another section starts at its top, however it was picked (touch or pad).
                .onChange(of: navigation.settingsSection) { scrollPosition.scrollTo(edge: .top) }
                .onChange(of: focus.focused) { _, id in
                    guard let id, id.hasPrefix("set:") else { return }
                    withAnimation(.easeOut(duration: 0.12)) {
                        if SettingsSection.isNavItem(id) { proxy.scrollTo("set:top", anchor: .top) }
                        else if id.hasPrefix("set:lic") { scrollLicence(id, in: viewport.frame(in: .global)) }
                        else { proxy.scrollTo(id, anchor: .center) }
                    }
                }
                .task(id: navigation.licences) {
                    // A restored row may be offscreen. Its focus changes before the
                    // replacement page is laid out; scroll again once it is mounted,
                    // as the section-opening task above waits for its sidebar row.
                    do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                    guard let id = focus.focused, id.hasPrefix("set:lic") else { return }
                    scrollLicence(id, in: viewport.frame(in: .global))
                }
            }
        }
    }

    private func scrollLicence(_ id: String, in viewport: CGRect) {
        guard let frame = focus.items[id]?.frame else { return }
        // The focus geometry is the actual row, unlike a nested ForEach's
        // ScrollViewReader anchor (which can cover the whole licences page).
        scrollPosition.scrollTo(y: max(0, scrollOffset + frame.midY - viewport.midY))
    }

    @ViewBuilder
    private func section(_ s: SettingsSection) -> some View {
        Color.clear.frame(height: 0).id("set:top")
        switch s {
        case .accounts:
            SteamAccountSettings()
            GOGAccountSettings()
            EpicAccountSettings()
            #if !PLAYPORT_RELEASE
            XboxAccountSettings()
            #endif
        case .graphics: GraphicsSettings()
        case .downloads: DownloadSettings()
        case .controls: ControlsSettings()
        case .storage: StorageSettings()
        case .setup: SetupCheckSettings()
        case .launchers: LaunchersSettings()
        case .about:
            if let page = navigation.licences.last { LicencePageView(page: page) } else { AboutSettings() }
        case .developer:
            #if PLAYPORT_RELEASE
            EmptyView()
            #else
            DeveloperSettings()
            #endif
        }
    }
}

/// The ring inside Settings (AppShell sends its presses here): the list's entries
/// and the shown section's rows, kept apart so up and down in a section never
/// land on the list, and left from a row comes back to the section's entry.
@MainActor
enum SettingsRing {
    /// Handles a press in Settings; false leaves it to the shell's footer.
    static func press(_ b: NavButton) -> Bool {
        let focus = PadFocus.shared
        let nav = AppNavigation.shared
        let ringed = focus.focused ?? ""
        let onList = SettingsSection.isNavItem(ringed) || focus.items[ringed] == nil
        switch b {
        case .up, .down:
            if onList {
                let s = nav.settingsSection.step(b == .up ? -1 : 1, developer: SettingsSection.shown.contains(.developer))
                nav.settingsSection = s
                focus.ring(s.navItem)
            } else {
                focus.move(b == .up ? .up : .down, within: isRow)
            }
        case .right:
            if onList { enter() } else { focus.move(.right, within: isRow) }
        case .left:
            if onList { return true }
            if focus.items[ringed]?.adjustable == true { focus.move(.left) } else { focus.ring(nav.settingsSection.navItem) }
        case .b:
            if onList { _ = nav.back() } else if !nav.licences.isEmpty { nav.closeLicence() } else { focus.ring(nav.settingsSection.navItem) }
        default:
            return false
        }
        return true
    }

    /// Into the shown section: its top row.
    static func enter() {
        let focus = PadFocus.shared
        let rows = focus.items.filter { isRow($0.key) }.mapValues(\.frame)
        if let top = FocusMove.first(among: rows) { focus.ring(top) }
    }

    private static func isRow(_ id: String) -> Bool { id.hasPrefix("set:") && !SettingsSection.isNavItem(id) }

    /// What B does here, for the footer.
    static var backLabel: String {
        if SettingsSection.isNavItem(PadFocus.shared.focused ?? "set:nav:") { return PlayportText.choose("Back", zhHans: "返回") }
        return AppNavigation.shared.licences.isEmpty ? PlayportText.choose("Sections", zhHans: "分类") : PlayportText.choose("Back", zhHans: "返回")
    }
}

/// Asks the shell (AppShell) for the Files picker: Setup check's pairing file import, the checklist's step.
@MainActor
enum SettingsImport {
    static let requests = PassthroughSubject<Void, Never>()
}

// MARK: shared pieces

/// The grey line over a section's rows (SettingsGraphics.dc.html).
struct SettingsNote: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 13)).foregroundStyle(PP.muted).lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 2).padding(.top, 12).padding(.bottom, 2)
    }
}

/// A row that shows a fact: on the ring, A does nothing.
struct SettingsInfoRow: View {
    let id: String
    let title: String
    var subtitle: String?
    var value: String?

    var body: some View {
        PadRow(id: "set:" + id, title: title, subtitle: subtitle, value: value, hint: "") {}
    }
}

/// A switch row bound to a UserDefaults Bool.
struct SettingsSwitchRow: View {
    let id: String
    let title: String
    var subtitle: String?
    @Binding var on: Bool

    var body: some View {
        PadRow(id: "set:" + id, title: title, subtitle: subtitle, accessory: .toggle(on), hint: PlayportText.choose("Change", zhHans: "更改")) { on.toggle() }
    }
}

// MARK: Graphics

private struct GraphicsSettings: View {
    @ObservedObject private var launchSettings = LaunchSettingsStore.shared
    @AppStorage(PerformanceOverlay.key) private var performanceOverlay = false
    // On unless turned off (decision 0153; GameSocialClubEnd).
    @AppStorage(GameSocialClubEnd.key) private var endGameSocialClub = true
    @AppStorage(GameSocialClubEnd.refuseRestartKey) private var refuseGameSocialClubRestart = true
    /// Read only to redraw the donor row when it changes; DonorPool.setting reads it (Auto when unset).
    @AppStorage(DonorPool.key) private var donorPoolStored = DonorPoolSizing.Setting.autoStored

    var body: some View {
        SettingsNote(text: PlayportText.choose("What every game uses unless you change it on the game's page.", zhHans: "适用于所有游戏，可在各游戏详情页单独更改。"))
        let global = $launchSettings.global
        // The aspect ratio, then the resolution, the same levels in every shape (decision 0073).
        // Left is lower, right higher: 540p … Native; 30 fps … Off.
        let shape = launchSettings.global.aspect.flatMap(ScreenAspect.init(rawValue:)) ?? .phone
        let aspects = SettingSteps(values: ScreenAspect.allCases.map(\.rawValue), defaultValue: ScreenAspect.phone.rawValue)
        valueRow("aspect", PlayportText.choose("Aspect ratio", zhHans: "宽高比"), shape == .phone ? PlayportText.choose("The phone's own shape", zhHans: "设备原生宽高比") : PlayportText.choose("Bars at the sides or above and below", zhHans: "两侧或上下留黑"),
                 aspects, name: { LaunchSettingsText.aspect(ScreenAspect(rawValue: $0) ?? .phone) }, value: global.aspect)
        let screens = SettingSteps(values: LaunchSettingsText.screens(shape).reversed(), defaultValue: LaunchSettings.defaultScreen)
        valueRow("screen", PlayportText.choose("Resolution", zhHans: "分辨率"), PlayportText.choose("Higher is sharper, lower saves battery", zhHans: "数值越高清晰度越高，越低越省电"), screens,
                 name: { LaunchSettingsText.screen($0, pixels: false) }, value: global.screen)
        let limits = SettingSteps(values: LaunchSettingsText.frameLimits + [0], defaultValue: LaunchSettings.defaultFrameLimit)
        valueRow("frameLimit", PlayportText.choose("Frame rate limit", zhHans: "帧率上限"), PlayportText.choose("Lower saves battery and heat", zhHans: "调低可省电并减少发热"), limits,
                 name: LaunchSettingsText.frameLimit, value: global.frameLimit)
        let backends = SettingSteps(values: GraphicsBackend.allCases.filter { Manifest.has($0) || $0 == launchSettings.global.graphics },
                                    defaultValue: GraphicsBackend.default)
        valueRow("graphics", "Direct3D", PlayportText.choose("Vulkan, or DXMT for Direct3D 10 and 11", zhHans: "Vulkan，或为 Direct3D 10 和 11 使用 DXMT"), backends,
                 name: LaunchSettingsText.graphics, value: global.graphics)
        SettingsSwitchRow(id: "performanceOverlay", title: PlayportText.choose("Performance overlay", zhHans: "性能监视"),
                          subtitle: PlayportText.choose("Frame rate, frame time and the phone's temperature over a game", zhHans: "在游戏画面上显示帧率、帧耗时和设备温度"),
                          on: $performanceOverlay)
        memoryRows
        SettingsNote(text: PlayportText.choose("From each game's next start. 720p at 60 fps keeps the phone cool enough to hold its ", zhHans: "下次启动游戏时生效。720p、60 帧有利于控制发热，")
                     + PlayportText.choose("frame rate; Native is the screen's full resolution, and Off runs a game as fast as the screen ", zhHans: "保持帧率稳定。“原生”使用屏幕完整分辨率，“关闭”允许游戏以屏幕支持的")
                     + PlayportText.choose("allows. Another aspect ratio than the phone's shows the game with bars at its sides or above and below; ", zhHans: "最高帧率运行。宽高比与屏幕不同时，画面两侧或上下会留黑。")
                     + PlayportText.choose("16:9 helps a game that shows only black on a screen as wide as the phone's. ", zhHans: "若宽屏下出现黑屏，可尝试 16:9。")
                     + LaunchSettingsText.graphicsFooter)
    }

    /// Every game's memory defaults (decision 0153): the donor pool, on phones with a tier pool
    /// (DonorPoolSizing.offered), and the end of a game's own Social Club after its sign-in.
    @ViewBuilder
    private var memoryRows: some View {
        if DonorPoolSizing.offered(physicalMB: Int(ProcessInfo.processInfo.physicalMemory >> 20)) {
            // Through DonorPool.setting: the driver's set: may store "auto" or "off" as a string.
            let _ = donorPoolStored
            let current = DonorPool.setting
            let options = Self.donorOptions
            PadRow(id: "set:donorPool", title: PlayportText.choose("Donor memory", zhHans: "辅助进程内存"), subtitle: PlayportText.choose("Memory from helpers that then end, for the game", zhHans: "辅助进程退出后供游戏使用的内存"),
                   value: options.first { $0.0 == current }?.1 ?? "\(current.stored) MB (fixed)", accessory: .chevron, hint: PlayportText.choose("Change", zhHans: "更改")) {
                PadModal.shared.picker(title: PlayportText.choose("Donor memory", zhHans: "辅助进程内存"), context: PlayportText.choose("Settings · Graphics", zhHans: "设置 · 图形"),
                                       note: PlayportText.choose("Auto takes the phone's default pool before the game starts and stops on low ", zhHans: "“自动”会在游戏启动前按设备默认值预留内存，内存不足时停止。")
                                           + PlayportText.choose("memory; any failure plays on ordinary memory. From each game's next start.", zhHans: "预留失败时使用普通内存。下次启动游戏时生效。"),
                                       options: options.map { PadOption(id: "\($0.0.stored)", label: $0.1) },
                                       selected: "\(current.stored)") { donorPoolStored = Int($0) ?? 0 }
            }
        }
        SettingsSwitchRow(id: "endGameSocialClub", title: PlayportText.choose("End a game's own Social Club", zhHans: "结束游戏自带的 Social Club 进程"),
                          subtitle: PlayportText.choose("Rockstar's: after its sign-in, near the memory limit; never the game", zhHans: "登录 Rockstar 后接近内存上限时结束该进程，不会结束游戏"),
                          on: $endGameSocialClub)
        SettingsSwitchRow(id: "refuseGameSocialClubRestart", title: PlayportText.choose("Refuse its restarts", zhHans: "禁止该进程重启"),
                          subtitle: PlayportText.choose("With the end on: the game's later Social Club starts fail", zhHans: "启用结束进程后，阻止游戏再次启动 Social Club"),
                          on: $refuseGameSocialClubRestart)
    }

    /// Off and Auto; a dev build also offers the fixed sizes to experiment with.
    private static var donorOptions: [(DonorPoolSizing.Setting, String)] {
        var options: [(DonorPoolSizing.Setting, String)] = [(.off, PlayportText.choose("Off", zhHans: "关")), (.auto, PlayportText.choose("Auto", zhHans: "自动"))]
        #if !PLAYPORT_RELEASE
        options += DonorPoolSizing.fixedSizesMB.map { (.fixed($0), ByteCount.format(mb: $0) + " (fixed)") }
        #endif
        return options
    }

    private func valueRow<T: Equatable & Sendable>(_ id: String, _ title: String, _ subtitle: String, _ steps: SettingSteps<T>,
                                                   name: @escaping (T) -> String, value: Binding<T?>) -> some View {
        PadValueRow(id: "set:" + id, title: title, subtitle: subtitle, values: steps.labels(name),
                    index: steps.index(of: value.wrappedValue)) { value.wrappedValue = steps.stored(at: $0) }
    }
}

// MARK: Downloads

private struct DownloadSettings: View {
    @AppStorage(DownloadPreferences.autoUpdateKey) private var autoUpdate = true
    @AppStorage(DownloadPreferences.cellularKey) private var cellular = false
    @AppStorage(DownloadPreferences.dimKey) private var dim = true
    @AppStorage(SteamAccountModel.cloudKey) private var steamCloud = true
    @ObservedObject private var network = NetworkPath.shared

    var body: some View {
        Color.clear.frame(height: 42)
        SettingsSwitchRow(id: "autoUpdate", title: PlayportText.choose("Update games by themselves", zhHans: "自动更新游戏"),
                          subtitle: PlayportText.choose("Queued when Steam has a new version", zhHans: "Steam 发布新版本后自动加入队列"), on: $autoUpdate)
        SettingsSwitchRow(id: "cellular", title: PlayportText.choose("Download over cellular", zhHans: "允许使用蜂窝网络下载"),
                          subtitle: PlayportText.choose("Wi-Fi only when off · ", zhHans: "关闭后仅通过无线局域网下载 · ") + network.summary, on: $cellular)
        SettingsSwitchRow(id: "dim", title: PlayportText.choose("Dim the screen while downloading", zhHans: "下载时调暗屏幕"),
                          subtitle: PlayportText.choose("After a minute without input", zhHans: "一分钟无操作后生效"), on: $dim)
        SettingsSwitchRow(id: "steamCloud", title: PlayportText.choose("Sync saves with Steam Cloud", zhHans: "与 Steam 云同步存档"),
                          subtitle: PlayportText.choose("For every game that supports it", zhHans: "适用于所有支持云存档的游戏"), on: $steamCloud)
        SettingsNote(text: PlayportText.choose("A game's saves come from Steam Cloud when its page opens, and go back after a play. ", zhHans: "打开游戏详情页时从 Steam 云下载存档，结束游戏后上传。")
                     + PlayportText.choose("A game's options can turn Steam Cloud off for that game alone.", zhHans: "可在游戏选项中单独关闭该游戏的云同步。"))
    }
}

// MARK: Controls

private struct ControlsSettings: View {
    @ObservedObject private var router = PadRouter.shared
    @ObservedObject private var store = ControlsStore.shared
    @AppStorage(ControlsDefaults.showKey) private var show = ControlsShow.automatic.rawValue
    @AppStorage(ControlsDefaults.opacityKey) private var opacity = ControlsOpacity.defaultValue
    @AppStorage(ControlsDefaults.hapticsKey) private var haptics = true
    @AppStorage(ControlsDefaults.dpadKey) private var dpad = OnScreenDpad.off.rawValue
    @AppStorage(ControlsDefaults.rightStickKey) private var rightStick = OnScreenRightStick.off.rawValue
    /// A layout's name, or "" for Suggested for the game.
    @AppStorage(ControlsDefaults.startingLayoutKey) private var startingLayout = ""

    var body: some View {
        Color.clear.frame(height: 42)
        let shows = ControlsShow.allCases
        let current = ControlsShow(rawValue: show) ?? .automatic
        PadValueRow(id: "set:controlsShow", title: PlayportText.choose("On-screen controls", zhHans: "屏幕按键"), subtitle: Self.showSubtitle(current),
                    values: shows.map(\.title), index: shows.firstIndex(of: current) ?? 0) { show = shows[$0].rawValue }
        // Every game's layout unless it has its own or a compatibility default (SettingsControls.dc.html).
        let starts = OnScreenLayout.startingChoices
        PadValueRow(id: "set:controlsStartingLayout", title: PlayportText.choose("Starting layout", zhHans: "初始布局"), subtitle: PlayportText.choose("Each game can pick its own", zhHans: "每款游戏可单独设置"),
                    values: starts.map(OnScreenLayout.startingTitle),
                    index: starts.firstIndex(of: OnScreenLayout(rawValue: startingLayout)) ?? 0) {
            startingLayout = starts[$0]?.rawValue ?? ""
        }
        let steps = ControlsOpacity.steps
        PadValueRow(id: "set:controlsOpacity", title: PlayportText.choose("Opacity", zhHans: "不透明度"), subtitle: PlayportText.choose("How much of the game shows through", zhHans: "调整屏幕按键的透明程度"),
                    values: steps.map(ControlsOpacity.label),
                    index: steps.firstIndex(of: ControlsOpacity.step(opacity, by: 0)) ?? 0) { opacity = steps[$0] }
        let dpads = OnScreenDpad.allCases
        PadValueRow(id: "set:controlsDpad", title: PlayportText.choose("D-pad", zhHans: "方向键"), subtitle: PlayportText.choose("Above the left stick", zhHans: "位于左摇杆上方"),
                    values: dpads.map(\.title),
                    index: dpads.firstIndex(of: OnScreenDpad(rawValue: dpad) ?? .off) ?? 0) { dpad = dpads[$0].rawValue }
        let sticks = OnScreenRightStick.allCases
        PadValueRow(id: "set:controlsRightStick", title: PlayportText.choose("Right stick", zhHans: "右摇杆"), subtitle: PlayportText.choose("Where it goes beside A/B/X/Y", zhHans: "设置相对于 A/B/X/Y 的位置"),
                    values: sticks.map(\.title),
                    index: sticks.firstIndex(of: OnScreenRightStick(rawValue: rightStick) ?? .off) ?? 0) {
            rightStick = sticks[$0].rawValue
        }
        SettingsSwitchRow(id: "controlsHaptics", title: PlayportText.choose("A tap you can feel", zhHans: "触感反馈"), subtitle: PlayportText.choose("Haptics when a control is pressed", zhHans: "按下屏幕按键时振动"),
                          on: $haptics)
        SettingsNote(text: PlayportText.choose("Each game can turn them off or change these in the in-game menu's Controls; a ", zhHans: "可在游戏内菜单的“控制”中单独关闭或修改这些选项。")
                     + PlayportText.choose("three-finger tap on the game opens that menu, as holding a controller's Home button does. Connect a controller in iOS ", zhHans: "三指轻点游戏画面或长按手柄主屏幕键打开菜单。如需连接手柄，请前往系统")
                     + PlayportText.choose("Settings › Bluetooth. Playport and its games use the one you pressed last.", zhHans: "设置 › 蓝牙。Playport 和游戏将使用你最后按过按键的手柄。"))
        if router.controllers.isEmpty {
            SettingsInfoRow(id: "controller:none", title: PlayportText.choose("No controller", zhHans: "未连接手柄"), subtitle: PlayportText.choose("Touch works everywhere meanwhile", zhHans: "未连接手柄时可使用触控操作"))
        }
        ForEach(Array(router.controllers.enumerated()), id: \.offset) { i, c in
            SettingsInfoRow(id: "controller:\(i)", title: c.name,
                            subtitle: ([i == 0 ? PlayportText.choose("In use", zhHans: "使用中") : nil, c.gyro ? PlayportText.choose("has a gyro", zhHans: "配有陀螺仪") : nil].compactMap { $0 }
                                .joined(separator: " · ")).nilIfEmpty,
                            value: battery(c))
        }
        // The Controller page for every game (UI/ControllerMapView.swift).
        PadRow(id: ControllerMapView.settingsRowID, title: PlayportText.choose("Controller", zhHans: "手柄"), subtitle: PlayportText.choose("What a controller does in every game", zhHans: "设置所有游戏的默认手柄操作"),
               value: store.defaults.controllerMap.mode.title, accessory: .chevron, hint: PlayportText.choose("Open", zhHans: "打开")) {
            AppNavigation.shared.openSettingsControllerMap()
        }
        GyroDefaultsRows()
        Color.clear.frame(height: 0).onAppear { router.refreshControllers() }
    }

    private static func showSubtitle(_ s: ControlsShow) -> String {
        switch s {
        case .automatic: PlayportText.choose("Shown while no controller is connected", zhHans: "未连接手柄时显示")
        case .always: PlayportText.choose("Shown with a controller too", zhHans: "连接手柄时也显示")
        case .never: PlayportText.choose("Off unless a game turns them on", zhHans: "默认关闭，游戏可单独启用")
        }
    }

    private func battery(_ c: PadRouter.Controller) -> String {
        guard let b = c.battery else { return c.charging ? PlayportText.choose("Charging", zhHans: "充电中") : PlayportText.choose("Battery not reported", zhHans: "电量未知") }
        return PlayportText.choose("Battery \(b)%", zhHans: "电量 \(b)%") + (c.charging ? ", charging" : "")
    }
}

// MARK: Storage

private struct StorageSettings: View {
    @ObservedObject private var library = LibraryModel.shared

    var body: some View {
        SettingsNote(text: PlayportText.choose("Games and their saves live inside Playport. Deleting the app deletes them.", zhHans: "游戏和存档保存在 Playport 内，删除应用会将它们一并删除。"))
        SettingsInfoRow(id: "free", title: PlayportText.choose("Free on this phone", zhHans: "本机可用空间"), value: library.freeBytes.map(ByteCount.format) ?? PlayportText.choose("Unknown", zhHans: "未知"))
        let used = library.catalog.titles.compactMap(\.sizeBytes).reduce(0, +)
        SettingsInfoRow(id: "games", title: PlayportText.choose("Games", zhHans: "游戏"), subtitle: "\(library.catalog.titles.count) installed",
                        value: ByteCount.format(used))
        ForEach(library.catalog.titles.sorted { ($0.sizeBytes ?? 0) > ($1.sizeBytes ?? 0) }) { t in
            PadRow(id: "set:title:\(t.id)", title: t.name, value: t.sizeBytes.map(ByteCount.format) ?? PlayportText.choose("Unknown", zhHans: "未知"),
                   accessory: .chevron, hint: PlayportText.choose("Open", zhHans: "打开")) {
                AppNavigation.shared.openTitle(t.id)
            }
        }
        // Steam's shared redistributables (decision 0081), which the library does not list: their
        // size, and the one way to remove them (PLA-171); a game that lists them downloads them again.
        if let sharedBytes {
            PadRow(id: "set:steamworks-shared", title: CommonRedistributables.installDir,
                   subtitle: PlayportText.choose("Steam's redistributables, downloaded again when needed", zhHans: "Steam 公共运行库，需要时会重新下载"),
                   value: ByteCount.format(sharedBytes), destructive: true,
                   hint: launch.running || removingShared ? "" : PlayportText.choose("Remove", zhHans: "移除")) {
                guard !launch.running, !removingShared else { return }
                removingShared = true
                Task {
                    self.sharedBytes = await library.removeSteamworksShared()
                    removingShared = false
                }
            }
        }
        // FEX's disk cache (decision 0056) and the runtime's image copies (decision 0167): their
        // size, and the one way to clear them (decision 0012).
        PadRow(id: "set:emulator-cache", title: PlayportText.choose("Emulator cache", zhHans: "模拟器缓存"),
               subtitle: PlayportText.choose("Speeds up later starts; cleared past 5 GB or when space is low", zhHans: "加快后续启动速度。超过 5 GB 或空间不足时自动清理"),
               value: cacheBytes.map(ByteCount.format) ?? "…", hint: launch.running ? "" : PlayportText.choose("Clear", zhHans: "清除")) {
            guard !launch.running, !clearing else { return }
            clearing = true
            Task {
                cacheBytes = await Task.detached(priority: .userInitiated) { () -> UInt64 in
                    EmulatorCache.clear()
                    return EmulatorCache.size()
                }.value
                clearing = false
            }
        }
        // The graphics backends' shader caches (PLA-279): their size, and the one way to clear them.
        PadRow(id: "set:shader-cache", title: PlayportText.choose("Shader cache", zhHans: "着色器缓存"),
               subtitle: PlayportText.choose("Speeds up later starts; Mesa's part is capped at 1 GB", zhHans: "加快后续启动速度。Mesa 缓存上限为 1 GB"),
               value: shaderBytes.map(ByteCount.format) ?? "…", hint: launch.running ? "" : PlayportText.choose("Clear", zhHans: "清除")) {
            guard !launch.running, !clearingShaders else { return }
            clearingShaders = true
            Task {
                shaderBytes = await Task.detached(priority: .userInitiated) { () -> UInt64 in
                    ShaderCache.clear()
                    return ShaderCache.size()
                }.value
                clearingShaders = false
            }
        }
        .task {
            cacheBytes = await Task.detached(priority: .utility) { EmulatorCache.size() }.value
            shaderBytes = await Task.detached(priority: .utility) { ShaderCache.size() }.value
            sharedBytes = await library.steamworksSharedBytes()
        }
    }

    @ObservedObject private var launch = TitleLaunch.shared
    @State private var cacheBytes: UInt64?
    @State private var clearing = false
    @State private var shaderBytes: UInt64?
    @State private var clearingShaders = false
    @State private var sharedBytes: UInt64?
    @State private var removingShared = false
}

// MARK: About

private struct AboutSettings: View {
    var body: some View {
        SettingsNote(text: PlayportText.choose("Playport runs Windows games on this iPhone. It is built on willfaust/Madeira: ", zhHans: "Playport 在本机运行 Windows 游戏，基于 willfaust/Madeira 构建，")
                     + PlayportText.choose("Wine, FEX-Emu and DXMT in one process.", zhHans: "在同一进程中运行 Wine、FEX-Emu 和 DXMT。"))
        SettingsInfoRow(id: "version", title: PlayportText.choose("Version", zhHans: "版本"), value: version)
        #if PLAYPORT_RELEASE
        SettingsInfoRow(id: "variant", title: PlayportText.choose("Build", zhHans: "构建版本"), value: PlayportText.choose("Release", zhHans: "正式版"))
        #else
        SettingsInfoRow(id: "variant", title: PlayportText.choose("Build", zhHans: "构建版本"), value: PlayportText.choose("Development", zhHans: "开发版"))
        #endif
        SettingsInfoRow(id: "abi", title: PlayportText.choose("Runtime interface", zhHans: "运行时接口"), value: "wine_host ABI \(wine_host_abi_version())")
        PadRow(id: LicencePage.list.row, title: PlayportText.choose("Licences", zhHans: "许可协议"), subtitle: PlayportText.choose("GPL-3.0-or-later, and each component's own", zhHans: "GPL-3.0 或更新版本及各组件的许可协议"),
               accessory: .chevron, hint: PlayportText.choose("Open", zhHans: "打开")) {
            AppNavigation.shared.openLicence(.list)
        }
        SettingsNote(text: PlayportText.choose("\(BundledLicences.copyright). Playport is free software under the GNU GPL and comes ", zhHans: "\(BundledLicences.copyright)。Playport 是遵循 GNU GPL 的自由软件，")
                     + PlayportText.choose("with ABSOLUTELY NO WARRANTY.", zhHans: "不提供任何担保。"))
    }

    private var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String
        let build = info["CFBundleVersion"] as? String
        return [short, build.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ").nilIfEmpty ?? PlayportText.choose("Unknown", zhHans: "未知")
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
