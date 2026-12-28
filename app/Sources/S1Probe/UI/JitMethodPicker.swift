// SPDX-License-Identifier: GPL-3.0-or-later
// The JIT method picker (PlayportKit JitMethod, decision 0051): from Settings ›
// Setup check's JIT method row and X on the setup checklist's first step. The
// choice is stored under JitMethod.key and read by the next Play
// (JitProvider.method); inside LiveContainer the built-in helper is not offered.

import PlayportKit
import SwiftUI

@MainActor
enum JitMethodPicker {
    static func show() {
        let inLC = JitProvider.inLiveContainer
        let current = JitProvider.method
        var note = PlayportText.choose("Every method needs Developer Mode. StikDebug and another app need the universal.js script for Playport.", zhHans: "所有方式都需要开发者模式。使用 StikDebug 或其他应用时，需要 Playport 的 universal.js 脚本。")
        if inLC {
            note = PlayportText.choose("Playport runs inside LiveContainer, which cannot start Playport's own JIT helper. ", zhHans: "Playport 正在 LiveContainer 中运行，无法启动自带的 JIT 助手。")
                + PlayportText.choose("Launch Playport with JIT from LiveContainer (its JIT enabler set to StikDebug, with universal.js), ", zhHans: "请从 LiveContainer 启用 JIT 启动 Playport（JIT 工具选择 StikDebug，并配置 universal.js），")
                + PlayportText.choose("or choose StikDebug and turn on LiveContainer's Use LiveContainer's Bundle ID.", zhHans: "或选择 StikDebug 并打开 LiveContainer 的“使用 LiveContainer 的包标识符”。")
        }
        PadModal.shared.picker(
            title: PlayportText.choose("JIT method", zhHans: "JIT 方式"), context: PlayportText.choose("Where a game's JIT comes from", zhHans: "选择游戏使用的 JIT 来源"), note: note,
            options: JitMethod.choices(inLiveContainer: inLC).map { PadOption(id: $0.rawValue, label: $0.label, detail: $0.detail) },
            selected: current.rawValue) { id in
            guard let m = JitMethod(rawValue: id) else { return }
            UserDefaults.standard.set(m.rawValue, forKey: JitMethod.key)
            WineHostRuntime.appendLog("jit: method set to \(m.rawValue)" + (inLC ? " (in LiveContainer)" : ""))
        }
    }
}
