// SPDX-License-Identifier: GPL-3.0-or-later
// First run (docs/design/2026-09-28-gamepad-ui/Setup.dc.html): "Let's get
// you playing", four steps side by side (PlayportKit SetupChecklist): the
// pairing JIT uses (on iOS 27 made on this iPhone, JitSetup
// and decision 0033; on iOS 26 a file chosen from Files, by touch); LocalDevVPN's
// tunnel, which A turns on (LocalDevVPN.swift); Memory, the Increased Memory
// Limit entitlement in this copy's signature (MemoryLimit), whose A says how to
// get a copy signed with it (`SetupRing.memoryHowTo`); and Accounts, optional,
// whose A asks which store: Sign in to Steam (SignInView.swift), GOG's or Epic's sign-in page. A done step has a green tick.
//
// It replaces the shell's pages (AppNavigation.setup): by itself on a first
// run (no pairing, and the checklist never left), and from Settings › Setup
// check's first row afterwards. The ring moves along the steps with left and
// right or LB and RB (the design's "RB Next"); A does the ringed step; Y (iOS
// 26) says how a pairing file is made. A first run cannot leave until pairing
// and LocalDevVPN are ready, and Memory and Steam are each on or put off with
// X (Not now).
// Then a dimmed checklist says "You're all set": A/tap Continue leaves, B
// dismisses only the overlay; B on the settled checklist leaves. Later visits
// can always leave, back to Settings when they came from there.
//
// The same facts are checked before every launch (`SetupState.beforePlay`,
// called by LibraryModel.play): a missing pairing on iOS 27 or LocalDevVPN
// down Playport fixes itself (JitSetup, which then goes on with the Play); a
// missing pairing file on iOS 26 opens this checklist on that step with the
// fix and the Play does not start. No controller and a signed-out Steam never
// stop a launch; the launch screen names them (`launchNotes`).

import HostIOKit
import PlayportKit
import SteamClientKit
import SwiftUI

@MainActor
final class SetupState: ObservableObject {
    static let shared = SetupState()

    /// A first run stays pending across restarts until the settled checklist is left.
    static let leftKey = "setup.left"
    private static let startedKey = "setup.started"
    private static let steamSkippedKey = "setup.steamSkipped"
    private static let memorySkippedKey = "setup.memorySkipped"
    @Published private(set) var firstRun = false
    @Published private(set) var steamSkipped = UserDefaults.standard.bool(forKey: steamSkippedKey)
    @Published private(set) var memorySkipped = UserDefaults.standard.bool(forKey: memorySkippedKey)
    private var completionShown = false

    /// LocalDevVPN's tunnel; nil before the first read.
    @Published private(set) var tunnelUp: Bool?
    /// Why the checklist is up, when a Play sent the player here (the fix).
    @Published var message: String?
    /// What a launch's screen names: no controller, Steam signed out (SetupChecklist.notes).
    @Published private(set) var launchNotes: [String] = []
    /// A dev build's preview of a first run (Setup check's dev rows): the checklist shows
    /// these facts; A completes a simulated step without changing the phone or Steam.
    /// Launches never read it; leaving the checklist ends it.
    @Published var preview: SetupFacts?
    private var clock: Timer?

    static var pairsOnPhone: Bool {
        if #available(iOS 27.0, *) { return true }
        return false
    }

    static func log(_ line: String) { WineHostRuntime.appendLog("setup: " + line) }

    var facts: SetupFacts {
        // Paired (signed in, offline, restoring a stored session); unknown before the first read.
        let signedIn: Bool?
        switch SteamAccountModel.current?.state {
        case nil, .unknown?: signedIn = nil
        case .restoring(let account)?: signedIn = account == nil ? nil : true
        case .signedIn?, .offline?: signedIn = true
        case .signedOut?, .pairing?, .expired?: signedIn = false
        }
        var f = SetupFacts(controller: PadRouter.shared.controller?.name, pairing: BuiltInJitStatus.shared.pairingFile,
                           pairsOnPhone: Self.pairsOnPhone, tunnelUp: tunnelUp, steamSignedIn: signedIn,
                           steamSkipped: steamSkipped, memoryEntitled: MemoryLimit.entitled,
                           memorySkipped: memorySkipped, jit: JitProvider.method)
        switch GOGAccount.shared.state {
        case .unknown: f.gogSignedIn = nil
        case .signedIn: f.gogSignedIn = true
        case .signedOut: f.gogSignedIn = false
        }
        switch EpicAccount.shared.state {
        case .unknown: f.epicSignedIn = nil
        case .signedIn: f.epicSignedIn = true
        case .signedOut: f.epicSignedIn = false
        }
        return f
    }

    /// What the checklist shows: the facts, or a dev build's preview.
    var shown: SetupFacts { preview ?? facts }
    var inFirstRun: Bool { firstRun || preview != nil }
    var canLeave: Bool { SetupChecklist.canLeave(shown, firstRun: inFirstRun) }

    /// X on the Memory or Steam step of a first run.
    func skip(_ step: SetupStep) {
        guard SetupChecklist.offersNotNow(step, shown, firstRun: inFirstRun) else { return }
        switch step {
        case .memory:
            if preview != nil {
                preview?.memorySkipped = true
            } else {
                memorySkipped = true
                UserDefaults.standard.set(true, forKey: Self.memorySkippedKey)
            }
        case .steam:
            if preview != nil {
                preview?.steamSkipped = true
            } else {
                steamSkipped = true
                UserDefaults.standard.set(true, forKey: Self.steamSkippedKey)
            }
        case .pairing, .vpn: return
        }
        Self.log("\(step.rawValue): not now")
    }

    /// Only once per visit, on the steps screen (including after Steam sign-in
    /// returns). Never replace another modal; the view checks again when it closes.
    func showCompletionIfReady() {
        let nav = AppNavigation.shared
        guard inFirstRun, canLeave, !completionShown, nav.setup, !nav.signIn, !nav.settings,
              !PadModal.shared.isUp else { return }
        completionShown = true
        Self.log("all set")
        PadModal.shared.setupComplete()
    }

    /// Navigation calls this only when leaving the checklist, not while signing in.
    func leftChecklist() {
        if firstRun {
            UserDefaults.standard.set(true, forKey: Self.leftKey)
            firstRun = false
        }
        preview = nil
        completionShown = false
    }

    #if !PLAYPORT_RELEASE
    func previewFirstRun(onPhone: Bool) {
        completionShown = false
        preview = SetupFacts(pairsOnPhone: onPhone, tunnelUp: false, memoryEntitled: false)
        AppNavigation.shared.openSetup(on: .pairing)
    }

    func completePreviewStep(_ step: SetupStep) {
        guard preview != nil else { return }
        switch step {
        case .pairing: preview?.pairing = true
        case .vpn: preview?.tunnelUp = true
        case .memory: preview?.memoryEntitled = true
        case .steam: preview?.steamSignedIn = true
        }
        Self.log("preview: completed \(step.rawValue)")
    }
    #endif

    func readTunnel() {
        Task.detached {
            let up = LocalDevVPN.tunnelUp
            await MainActor.run { if SetupState.shared.tunnelUp != up { SetupState.shared.tunnelUp = up } }
        }
    }

    /// While the checklist or Setup check shows: the tunnel read every 2 s.
    func follow() {
        readTunnel()
        guard clock == nil else { return }
        clock = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { SetupState.shared.readTunnel() }
        }
    }

    func stopFollowing() {
        clock?.invalidate()
        clock = nil
    }

    /// When the shell first appears: the checklist on a first run.
    func showAtStartIfFirstRun() {
        let left = UserDefaults.standard.bool(forKey: Self.leftKey)
        let started = UserDefaults.standard.bool(forKey: Self.startedKey)
        guard SetupChecklist.showsAtStart(left: left, pairing: BuiltInJitStatus.shared.pairingFile,
                                         started: started) else { return }
        UserDefaults.standard.set(true, forKey: Self.startedKey)
        firstRun = true
        Self.log("first run: the checklist")
        AppNavigation.shared.openSetup()
    }

    /// The check a Play runs before JIT. False when the player has to act
    /// first: the checklist opens on the step, with the fix. A step Playport
    /// fixes itself (pairing on iOS 27, LocalDevVPN) goes on to JitSetup.
    func beforePlay(steamGame: Bool) -> Bool {
        var f = facts
        let up = LocalDevVPN.tunnelUp
        tunnelUp = up
        f.tunnelUp = up
        let check = SetupChecklist.beforeLaunch(f)
        launchNotes = SetupChecklist.notes(f, steamGame: steamGame)
        switch check {
        case .go:
            Self.log("before play: " + SetupChecklist.summary(f) + ": ready")
        case .fixesItself(let step):
            Self.log("before play: " + SetupChecklist.summary(f) + ": Playport sets up \(step.rawValue) first")
        case .needs(let step, let fix):
            Self.log("before play: " + SetupChecklist.summary(f) + ": needs \(step.rawValue); the checklist")
            message = fix
            AppNavigation.shared.openSetup(on: step)
            return false
        }
        return true
    }

    /// A note of the Play's own for its launch screen, after `beforePlay` set the checks' (a
    /// Battle.net copy's failed update check, PLA-521).
    func addLaunchNote(_ note: String) {
        if !launchNotes.contains(note) { launchNotes.append(note) }
    }
}

extension SetupStep {
    var item: String { "setup:step:" + rawValue }

    var number: Int { (SetupStep.allCases.firstIndex(of: self) ?? 0) + 1 }
}

struct SetupView: View {
    @ObservedObject private var state = SetupState.shared
    @ObservedObject private var focus = PadFocus.shared
    @ObservedObject private var builtIn = BuiltInJitStatus.shared
    @ObservedObject private var router = PadRouter.shared
    @ObservedObject private var modal = PadModal.shared
    @EnvironmentObject private var model: SteamAccountModel
    @ObservedObject private var gog = GOGAccount.shared
    @ObservedObject private var epic = EpicAccount.shared
    /// The JIT method (JitMethodPicker) changes the first two steps.
    @AppStorage(JitMethod.key) private var storedMethod = ""

    var body: some View {
        let _ = storedMethod
        let f = state.shown
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(PlayportText.choose("Let's get you playing", zhHans: "开始游戏前的准备")).font(PP.display(30))
                Text(PlayportText.choose("A few steps, once. Playport checks them again by itself before every game.", zhHans: "只需设置一次。每次启动游戏前，Playport 都会自动检查。"))
                    .font(.system(size: 13)).foregroundStyle(PP.muted)
                if let m = state.message {
                    Text(m).font(.system(size: 13, weight: .semibold)).foregroundStyle(PP.accent)
                        .accessibilityIdentifier("setup-message")
                }
            }
            .padding(.top, 24).padding(.bottom, 16)
            HStack(alignment: .top, spacing: 12) {
                ForEach(SetupChecklist.items(f), id: \.step) { item in
                    card(item)
                }
            }
            // The cards as tall as the tallest, 190 pt at least (Setup.dc.html: 176, with room for the button).
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(PP.text)
        .padding(.horizontal, 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            state.follow()
            state.showCompletionIfReady()
        }
        .onDisappear {
            state.stopFollowing()
            state.message = nil
        }
        .onChange(of: SetupChecklist.complete(f)) { _, _ in state.showCompletionIfReady() }
        .onChange(of: modal.isUp) { _, up in if !up { state.showCompletionIfReady() } }
        // `pad:` log lines name the steps' states (a dev build's driver reads them).
        .onChange(of: SetupChecklist.summary(f)) { _, s in SetupState.log("checklist: " + s) }
    }

    private func card(_ item: SetupItem) -> some View {
        let ringed = focus.focused == item.step.item
        return VStack(alignment: .leading, spacing: 8) {
            Group {
                if item.done {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(PP.background).frame(width: 26, height: 26)
                        .background(Color(hex: 0x7FD49A), in: Circle())
                } else {
                    Text("\(item.step.number)").font(.system(size: 13, weight: .bold))
                        .frame(width: 26, height: 26).background(PP.line, in: Circle())
                }
            }
            Text(item.title).font(PP.display(18))
            Text(item.detail).font(.system(size: 12)).foregroundStyle(PP.muted).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if ringed, let action = item.action {
                HStack(spacing: 6) {
                    PadGlyph(button: .a, inverted: true)
                    Text(action).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .foregroundStyle(PP.onAccent)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PP.accent, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 190, maxHeight: .infinity, alignment: .topLeading)
        .background(PP.surface, in: RoundedRectangle(cornerRadius: 14))
        .padItem(item.step.item, hint: item.action == nil ? "" : PlayportText.choose("Do this step", zhHans: "执行此步骤"), cornerRadius: 14) { run(item) }
    }

    private func run(_ item: SetupItem) {
        guard item.action != nil else { return }
        #if !PLAYPORT_RELEASE
        // The preview's Memory step shows the real fix; the others complete.
        if state.preview != nil, item.step != .memory { return state.completePreviewStep(item.step) }
        #endif
        SetupState.log("do \(item.step.rawValue)")
        switch item.step {
        case .pairing:
            guard !builtIn.busy, !OnDevicePairing.shared.busy, !TitleLaunch.shared.spent else { return }
            if SetupState.pairsOnPhone {
                JitSetup.shared.begin(repair: builtIn.pairingFile)
            } else {
                SettingsImport.requests.send()
            }
        case .vpn:
            LocalDevVPN.connect { outcome in
                SetupState.log("LocalDevVPN: \(outcome)")
                if outcome != .notInstalled, BuiltInJitStatus.shared.pairingFile { BuiltInJitStatus.shared.check() }
                SetupState.shared.readTunnel()
            }
        case .memory:
            SetupRing.memoryHowTo()
        case .steam:
            // Which store: Steam's own sign-in screen, or GOG's or Epic's page in a sheet.
            PadModal.shared.picker(
                title: PlayportText.choose("Sign in", zhHans: "登录"), context: PlayportText.choose("Accounts", zhHans: "账号"), note: PlayportText.choose("One is enough, and you can add the others later in Settings › Accounts.", zhHans: "只需关联一个账号，其他账号可稍后在“设置 › 账号”添加。"),
                options: [PadOption(id: "steam", label: "Steam", detail: SteamAccountModel.current?.state.account == nil ? nil : PlayportText.choose("Signed in", zhHans: "已登录")),
                          PadOption(id: "gog", label: "GOG", detail: GOGAccount.shared.state == .signedIn ? PlayportText.choose("Signed in", zhHans: "已登录") : nil),
                          PadOption(id: "epic", label: "Epic Games", detail: EpicAccount.shared.state == .signedIn ? PlayportText.choose("Signed in", zhHans: "已登录") : nil)],
                selected: "steam") { picked in
                switch picked {
                case "gog": GOGAccount.shared.signingIn = true
                case "epic": EpicAccount.shared.signingIn = true
                default: SignInState.shared.open(preview: false)
                }
            }
        }
    }

    /// The footer (Setup.dc.html): A the ringed step, RB the next, Y how a pairing
    /// file is made (iOS 26), X Not now (Memory, Steam), B out.
    static func hints() -> [PadHint] {
        var h: [PadHint] = []
        let focus = PadFocus.shared
        if let a = focus.hint, !a.isEmpty { h.append(PadHint(button: .a, label: a) { focus.activate() }) }
        h.append(PadHint(button: .rb, label: PlayportText.choose("Next", zhHans: "下一步")) { _ = SetupRing.press(.rb) })
        if !SetupState.shared.shown.pairsOnPhone { h.append(PadHint(button: .y, label: PlayportText.choose("How to make the file", zhHans: "如何制作配对文件")) { SetupRing.howTo() }) }
        let state = SetupState.shared
        // X on the first step: JIT from StikDebug or another app (LiveContainer) instead.
        if focus.focused == SetupStep.pairing.item, state.preview == nil {
            h.append(PadHint(button: .x, label: PlayportText.choose("JIT method", zhHans: "JIT 方式")) { JitMethodPicker.show() })
        }
        if let step = SetupRing.ringed, SetupChecklist.offersNotNow(step, state.shown, firstRun: state.inFirstRun) {
            h.append(PadHint(button: .x, label: PlayportText.choose("Not now", zhHans: "暂不")) { state.skip(step) })
        }
        if state.canLeave {
            h.append(PadHint(button: .b, label: SetupChecklist.complete(state.shown) ? PlayportText.choose("Done", zhHans: "完成") : PlayportText.choose("Back", zhHans: "返回")) {
                _ = AppNavigation.shared.back()
            })
        }
        return h
    }

    /// The footer's grey note at the left.
    static var footerNote: String {
        if SetupState.shared.preview != nil { return PlayportText.choose("Preview: A completes a step; nothing changes on the phone", zhHans: "预览：按 A 完成步骤，不会修改设备") }
        return SetupState.shared.shown.pairsOnPhone ? PlayportText.choose("Pairing asks for your approval in iOS Settings", zhHans: "请在系统设置中批准配对") : PlayportText.choose("Choosing a file uses touch", zhHans: "请触屏选择文件")
    }
}

/// Presses on the checklist (AppShell sends them here).
@MainActor
enum SetupRing {
    static func press(_ b: NavButton) -> Bool {
        let focus = PadFocus.shared
        switch b {
        case .left, .lb: step(-1)
        case .right, .rb: step(1)
        case .up, .down: break
        case .a: focus.activate()
        case .y: if !SetupState.shared.shown.pairsOnPhone { howTo() }
        case .b: _ = AppNavigation.shared.back()
        case .x:
            if let step = ringed { SetupState.shared.skip(step) }
            if focus.focused == SetupStep.pairing.item, SetupState.shared.preview == nil { JitMethodPicker.show() }
        case .menu, .view, .lt, .rt: break
        }
        return true
    }

    /// The step the ring is on.
    static var ringed: SetupStep? { SetupStep.allCases.first { $0.item == PadFocus.shared.focused } }

    private static func step(_ by: Int) {
        let all = SetupStep.allCases
        let at = all.firstIndex { $0.item == PadFocus.shared.focused } ?? 0
        let next = min(max(at + by, 0), all.count - 1)
        PadFocus.shared.ring(all[next].item)
    }

    /// Y: how a pairing file is made, for a phone that cannot pair with itself.
    static func howTo() {
        PadModal.shared.picker(
            title: PlayportText.choose("Making a pairing file", zhHans: "制作配对文件"),
            note: PlayportText.choose("A pairing file comes from a computer the iPhone trusts: connect it by cable, ", zhHans: "配对文件来自受信任的电脑。用数据线连接电脑，")
                + PlayportText.choose("tap Trust on the iPhone, and make an RP pairing file with a pairing tool there. ", zhHans: "在设备上点“信任”，再用电脑上的配对工具生成 RP 配对文件。")
                + PlayportText.choose("Send the file to the iPhone (AirDrop or Files), then choose it here. ", zhHans: "通过隔空投送或“文件”将文件发送到本机，然后在此选取。")
                + PlayportText.choose("Keep it private: it lets that computer debug this iPhone.", zhHans: "请妥善保管，持有该文件的电脑能调试此设备。"),
            options: [PadOption(id: "ok", label: PlayportText.choose("OK", zhHans: "确定"))], selected: "ok") { _ in }
    }

    /// A on Memory: how to get a copy signed with Increased Memory Limit
    /// (README "Install", docs/DISTRIBUTION.md section 6).
    static func memoryHowTo() {
        PadModal.shared.picker(
            title: PlayportText.choose("Increased Memory Limit", zhHans: "提高内存上限"),
            note: PlayportText.choose("Your sideloader decides it: the capability must be turned on for Playport's App ID. ", zhHans: "取决于签名工具，须为 Playport 的应用标识符开启此权限。")
                + PlayportText.choose("AltStore Classic 2.2 or later, Impactor and Xcode keep it. SideStore does not turn it on for a free ", zhHans: "AltStore Classic 2.2 及以上版本、Impactor 和 Xcode 会保留此权限。SideStore 默认不会为免费")
                + PlayportText.choose("Apple ID: run GetMoreRam once with the same Apple ID, turn Increased Memory Limit on for ", zhHans: "Apple ID 启用。请使用同一 Apple ID 运行一次 GetMoreRam，为")
                + PlayportText.choose("Playport's App ID, then reinstall Playport from SideStore. Then this step shows a tick.", zhHans: "Playport 的 App ID 启用提高内存上限权限，再从 SideStore 重新安装 Playport，此步骤即可通过。"),
            options: [PadOption(id: "ok", label: PlayportText.choose("OK", zhHans: "确定"))], selected: "ok") { _ in }
    }
}
