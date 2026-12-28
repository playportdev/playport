// SPDX-License-Identifier: GPL-3.0-or-later
// Settings › Setup check: what a game needs from this phone, each a row with
// its state, and the rows that fix one. The controller; JIT, from the app's
// own helper (BuiltInJit.swift) with its pairing (on iOS 27 made on the
// phone, JitSetup; the import from Files is touch only); LocalDevVPN, which
// Playport turns on (LocalDevVPN.swift); and the memory iOS lets Playport use
// (MemoryLimit), with the JIT memory a Play gets from it; Steam, optional. Its
// first row opens the first-run checklist (SetupView.swift), which shows the
// pairing, LocalDevVPN, Increased Memory Limit and Steam (PlayportKit
// SetupChecklist) as four steps.
//
// The JIT method row picks where JIT comes from (JitMethodPicker, decision
// 0051). With StikDebug or another app, the built-in helper's rows give way
// to what that method needs; the pairing stays offered outside LiveContainer,
// since Playport restarts itself after a game with it (AppRestart).
//
// A dev build's built-in JIT rows are the full panel (the helper's raw readiness and
// reason, the disk image reset); a release build's show what a player acts
// on (decision 0009). A dev build's memory rows add the footprint and the
// phone's RAM; its simulations are in Developer.

import PlayportKit
import SwiftUI

struct SetupCheckSettings: View {
    @ObservedObject private var builtIn = BuiltInJitStatus.shared
    @ObservedObject private var setup = JitSetup.shared
    @ObservedObject private var pairing = OnDevicePairing.shared
    @ObservedObject private var router = PadRouter.shared
    @ObservedObject private var state = SetupState.shared
    @EnvironmentObject private var model: SteamAccountModel
    @State private var reading = MemoryLimit.read()
    /// Read for its changes only; JitProvider.method is the choice.
    @AppStorage(JitMethod.key) private var storedMethod = ""
    private var method: JitMethod { _ = storedMethod; return JitProvider.method }

    private var tunnelUp: Bool? { state.tunnelUp }

    var body: some View {
        SettingsNote(text: PlayportText.choose("What a game needs from this phone. Playport checks it again by itself before every game.", zhHans: "游戏运行所需的设备配置。每次启动游戏前，Playport 都会自动检查。"))
        PadRow(id: "set:setup:checklist", title: PlayportText.choose("Setup checklist", zhHans: "设置清单"),
               subtitle: PlayportText.choose("The steps a first run shows", zhHans: "查看首次启动时的设置步骤"),
               value: PlayportText.choose("\(SetupChecklist.doneCount(state.facts)) of \(SetupStep.allCases.count) done", zhHans: "已完成 \(SetupChecklist.doneCount(state.facts))/\(SetupStep.allCases.count) 项"), accessory: .chevron,
               hint: PlayportText.choose("Open", zhHans: "打开")) {
            AppNavigation.shared.openSetup()
        }
        #if !PLAYPORT_RELEASE
        // A dev build sees the checklist as a first run shows it, without deleting the
        // pairing or the Steam session: A completes each simulated step.
        PadRow(id: "set:setup:preview", title: PlayportText.choose("Preview a first run", zhHans: "预览首次启动"), subtitle: PlayportText.choose("Dev: A completes simulated steps; nothing changes on the phone", zhHans: "开发预览：按 A 模拟完成步骤，不更改设备设置"),
               accessory: .chevron, hint: PlayportText.choose("Preview", zhHans: "预览")) { preview(onPhone: SetupState.pairsOnPhone) }
        PadRow(id: "set:setup:preview26", title: PlayportText.choose("Preview a first run on iOS 26", zhHans: "预览 iOS 26 首次启动"), subtitle: PlayportText.choose("Dev: a pairing file from Files", zhHans: "开发预览：从“文件”选择配对文件"),
               accessory: .chevron, hint: PlayportText.choose("Preview", zhHans: "预览")) { preview(onPhone: false) }
        #endif
        SettingsInfoRow(id: "setup:controller", title: PlayportText.choose("Controller", zhHans: "手柄"),
                        subtitle: router.controller.map { PlayportText.choose("\($0.name) connected", zhHans: "已连接 \($0.name)") } ?? PlayportText.choose("None connected; touch works too", zhHans: "未连接，也可触屏操作"),
                        value: router.controller == nil ? PlayportText.choose("Optional", zhHans: "可选") : PlayportText.choose("Ready", zhHans: "就绪"))
        jitRows
        PadRow(id: "set:setup:vpn", title: "LocalDevVPN", subtitle: PlayportText.choose("JIT reaches this phone through it", zhHans: "通过它在本机启用 JIT"),
               value: tunnelUp.map { $0 ? PlayportText.choose("Connected", zhHans: "已连接") : PlayportText.choose("Not connected", zhHans: "未连接") } ?? PlayportText.choose("Checking…", zhHans: "检查中…"), accessory: .chevron,
               hint: PlayportText.choose("Connect", zhHans: "连接")) {
            LocalDevVPN.connect { outcome in
                if outcome != .notInstalled, builtIn.pairingFile { builtIn.check() }
                state.readTunnel()
            }
        }
        steamRow
        memoryRows
            .task { await MemoryLimit.follow { reading = $0 } }
            .onAppear { state.follow() }
            .onDisappear { state.stopFollowing() }
    }

    #if !PLAYPORT_RELEASE
    private func preview(onPhone: Bool) {
        SetupState.log("preview a first run" + (onPhone ? "" : " on iOS 26"))
        state.previewFirstRun(onPhone: onPhone)
    }
    #endif

    /// Accounts, optional: A opens Settings › Accounts.
    private var steamRow: some View {
        let f = state.facts
        let stores = f.signedInStores
        return PadRow(id: "set:setup:steam", title: PlayportText.choose("Accounts", zhHans: "账号"), subtitle: stores.isEmpty ? PlayportText.choose("Optional: Steam, GOG or Epic Games, for your games", zhHans: "可选：关联 Steam、GOG 或 Epic Games 查看游戏") : nil,
                      value: stores.isEmpty ? PlayportText.choose("Signed out", zhHans: "已退出登录") : stores.joined(separator: ", "), accessory: .chevron, hint: PlayportText.choose("Open", zhHans: "打开")) {
            AppNavigation.shared.openSettings(section: .accounts)
        }
    }

    // MARK: JIT

    @ViewBuilder private var jitRows: some View {
        PadRow(id: "set:setup:jitMethod", title: PlayportText.choose("JIT method", zhHans: "JIT 方式"),
               subtitle: JitProvider.inLiveContainer ? PlayportText.choose("Playport runs inside LiveContainer", zhHans: "Playport 在 LiveContainer 中运行") : nil,
               value: method.label, accessory: .chevron, hint: PlayportText.choose("Change", zhHans: "更改")) {
            guard !TitleLaunch.shared.running else { return }
            JitMethodPicker.show()
        }
        if method == .builtIn, !BuiltInJit.helperBundled {
            // Found before any check: the helper extension was removed (a re-signer, or
            // SideStore's "remove app extensions"), so nothing below can work.
            SettingsInfoRow(id: "setup:jit", title: "JIT", subtitle: JitFailureReason.helperMissingMessage,
                            value: PlayportText.choose("Helper missing", zhHans: "缺少辅助组件"))
        } else if method == .builtIn {
            builtInRows
        } else {
            SettingsInfoRow(id: "setup:jit", title: "JIT", subtitle: externalAdvice, value: method.label)
            if !JitProvider.inLiveContainer {
                pairingRow
                importRow
            }
        }
    }

    /// What JIT from another app needs; its own setup is that app's.
    private var externalAdvice: String {
        let lc = JitProvider.inLiveContainer
        switch method {
        case .stikDebug:
            return lc ? PlayportText.choose("Play opens StikDebug. Turn on Use LiveContainer's Bundle ID in LiveContainer's settings.", zhHans: "启动时会打开 StikDebug。请在 LiveContainer 设置中启用“使用 LiveContainer 的包标识符”。")
                : PlayportText.choose("Play opens StikDebug, which enables JIT with its universal.js script and comes back to Playport.", zhHans: "启动时会打开 StikDebug，运行 universal.js 启用 JIT 后返回 Playport。")
        default:
            return lc ? PlayportText.choose("Launch Playport with JIT from LiveContainer, with the universal.js script. Each game needs a fresh launch.", zhHans: "请在 LiveContainer 中使用 universal.js 脚本启用 JIT 并启动 Playport。每次玩游戏前都需重新启动。")
                : PlayportText.choose("Play waits for JIT from another app. Its script must be universal.js.", zhHans: "等待其他应用启用 JIT，必须使用 universal.js。")
        }
    }

    #if PLAYPORT_RELEASE
    /// The built-in helper's rows. What it reports is worded for a
    /// player; its raw reason stays in the log.
    @ViewBuilder private var builtInRows: some View {
        SettingsInfoRow(id: "setup:jit", title: "JIT", subtitle: advice, value: statusText)
        pairingRow
        importRow
        if builtIn.pairingFile, !builtIn.busy, builtIn.status != "ready" {
            PadRow(id: "set:setup:check", title: PlayportText.choose("Check again", zhHans: "重新检查"), hint: PlayportText.choose("Check", zhHans: "检查")) { builtIn.check() }
        }
        if builtIn.pairingFile, !builtIn.busy, builtIn.status == "not ready" {
            PadRow(id: "set:setup:ddi", title: PlayportText.choose("Download the disk image again", zhHans: "重新下载磁盘映像"), hint: PlayportText.choose("Download", zhHans: "下载")) { builtIn.resetDDI() }
        }
    }

    private var statusText: String {
        if !builtIn.pairingFile {
            if #available(iOS 27.0, *) { return PlayportText.choose("Needs setup", zhHans: "需要设置") }
            return PlayportText.choose("Needs a pairing file", zhHans: "需要配对文件")
        }
        if builtIn.busy { return PlayportText.choose("Checking…", zhHans: "检查中…") }
        switch builtIn.status {
        case "ready": return PlayportText.choose("Ready", zhHans: "就绪")
        case "unreachable": return PlayportText.choose("Can't connect", zhHans: "无法连接")
        case "not ready": return PlayportText.choose("Not ready", zhHans: "尚未就绪")
        default: return PlayportText.choose("Not checked yet", zhHans: "尚未检查")
        }
    }

    private var advice: String? {
        if builtIn.detail?.hasPrefix("import failed") ?? false { return PlayportText.choose("That file is not a pairing file.", zhHans: "所选文件不是配对文件。") }
        guard builtIn.pairingFile, !builtIn.busy else { return PlayportText.choose("Games need it to run fast", zhHans: "游戏需要它来提升运行速度") }
        switch builtIn.status {
        case "unreachable": return PlayportText.choose("LocalDevVPN is not connected. Playport turns it on when you press Play.", zhHans: "LocalDevVPN 未连接，点“开始游戏”时 Playport 会自动连接。")
        case "not ready":
            return (builtIn.failureReason?.message ?? PlayportText.choose("Playport could not prepare the phone.", zhHans: "设备准备失败。")) + PlayportText.choose(" Check again.", zhHans: "请重新检查。")
        default: return PlayportText.choose("Games need it to run fast", zhHans: "游戏需要它来提升运行速度")
        }
    }
    #else
    /// The full panel: the helper's raw readiness and reason, the reset.
    @ViewBuilder private var builtInRows: some View {
        SettingsInfoRow(id: "setup:jit", title: "JIT", subtitle: builtIn.detail,
                        value: builtIn.busy ? PlayportText.choose("Checking…", zhHans: "检查中…") : builtIn.readiness)
        SettingsInfoRow(id: "setup:pairingFile", title: PlayportText.choose("Pairing file", zhHans: "配对文件"), value: builtIn.pairingFile ? PlayportText.choose("Imported", zhHans: "已导入") : PlayportText.choose("Missing", zhHans: "缺失"))
        pairingRow
        importRow
        PadRow(id: "set:setup:check", title: PlayportText.choose("Check readiness", zhHans: "检查就绪状态"), hint: PlayportText.choose("Check", zhHans: "检查")) {
            if builtIn.pairingFile, !builtIn.busy { builtIn.check() }
        }
        PadRow(id: "set:setup:ddi", title: PlayportText.choose("Reset Developer Disk Image", zhHans: "重置开发者磁盘映像"),
               subtitle: PlayportText.choose("It downloads and mounts by itself once per boot", zhHans: "设备每次开机后会自动下载并挂载一次"), hint: PlayportText.choose("Reset", zhHans: "重置")) {
            if builtIn.pairingFile, !builtIn.busy { builtIn.resetDDI() }
        }
    }
    #endif

    @ViewBuilder private var pairingRow: some View {
        if #available(iOS 27.0, *) {
            PadRow(id: "set:setup:pair", title: builtIn.pairingFile ? PlayportText.choose("Pair again", zhHans: "重新配对") : PlayportText.choose("Pair this iPhone", zhHans: "配对此设备"),
                   subtitle: method == .builtIn ? PlayportText.choose("Developer Mode and LocalDevVPN need your approval", zhHans: "请授权开发者模式和 LocalDevVPN")
                       : PlayportText.choose("Lets Playport restart itself after a game", zhHans: "允许 Playport 在游戏结束后自行重启"), accessory: .chevron, hint: PlayportText.choose("Pair", zhHans: "配对")) {
                guard !builtIn.busy, !pairing.busy, !TitleLaunch.shared.spent else { return }
                setup.begin(repair: builtIn.pairingFile)
            }
        }
    }

    private var importRow: some View {
        PadRow(id: "set:setup:import", title: PlayportText.choose("Import pairing file", zhHans: "导入配对文件"), subtitle: PlayportText.choose("Advanced; choosing a file uses touch", zhHans: "高级选项，需通过触控选择文件"),
               accessory: .chevron, hint: PlayportText.choose("Choose file", zhHans: "选择文件")) {
            guard !builtIn.busy, !pairing.busy else { return }
            SettingsImport.requests.send()
        }
    }

    // MARK: memory

    @ViewBuilder private var memoryRows: some View {
        SettingsInfoRow(id: "setup:memory", title: PlayportText.choose("Memory limit", zhHans: "内存上限"), subtitle: PlayportText.choose("For a game and Playport's JIT memory together", zhHans: "游戏和 Playport 的 JIT 共用内存"),
                        value: reading.effectiveMB.map { ByteCount.format(mb: $0) } ?? "Not reported")
        SettingsInfoRow(id: "setup:iml", title: PlayportText.choose("Increased Memory Limit", zhHans: "提高内存上限"),
                        subtitle: reading.entitled == false ? PlayportText.choose("This copy was signed without it", zhHans: "签名时未包含此权限") : nil,
                        value: reading.entitled.map { $0 ? PlayportText.choose("On", zhHans: "开") : PlayportText.choose("Off", zhHans: "关") } ?? PlayportText.choose("Unknown", zhHans: "未知"))
        SettingsInfoRow(id: "setup:pool", title: "JIT memory", value: ByteCount.format(mb: MemoryLimit.poolMB(reading)))
        #if !PLAYPORT_RELEASE
        if reading.simulatedMB != nil {
            SettingsInfoRow(id: "setup:realLimit", title: PlayportText.choose("Real limit", zhHans: "实际限制"),
                            value: reading.limitMB.map { ByteCount.format(mb: $0) } ?? "Not reported")
        }
        SettingsInfoRow(id: "setup:footprint", title: "In use now", value: ByteCount.format(mb: reading.footprintMB))
        SettingsInfoRow(id: "setup:phone", title: "Phone", value: ByteCount.format(mb: reading.physicalMB))
        #endif
        SettingsNote(text: reading.entitled == false ? MemoryNote.notEntitled + " " + MemoryNote.footer : MemoryNote.footer)
    }
}
