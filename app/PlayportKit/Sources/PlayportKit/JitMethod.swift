// SPDX-License-Identifier: GPL-3.0-or-later
// Where a Play's JIT comes from (decision 0051; docs/ARCHITECTURE.md, "JIT
// activation"). Each method ends in the same universal brk #0xf00d protocol
// (wine_host_jit_pool_acquire); only what attaches the debugger differs:
//
// - builtIn: the app's own helper extension (PlayportJIT.appex) with the
//   pairing Playport keeps. The default.
// - stikDebug: Play opens StikDebug (stikdebug://enable-jit) with this
//   process's bundle ID and PID and StikDebug's own universal.js, then waits.
// - external: Play only waits for a debugger, from whatever the player uses:
//   LiveContainer's "Launch with JIT", SideStore, StikDebug started by hand.
//   Its script must be universal.js (or one speaking the same protocol).
//
// Inside LiveContainer the helper extension cannot run (LiveContainer starts
// no app extension), so builtIn is not offered there and a stored builtIn
// reads as external: a launch LiveContainer made with JIT already has its
// debugger attached.

import Foundation

public enum JitMethod: String, CaseIterable, Sendable {
    case builtIn, stikDebug, external

    /// The UserDefaults key the choice is stored under.
    public static let key = "jit.method"

    /// The script StikDebug runs: its own copy of the universal protocol.
    public static let stikDebugScript = "universal.js"

    /// What Settings offers: no built-in helper inside LiveContainer.
    public static func choices(inLiveContainer: Bool) -> [JitMethod] {
        inLiveContainer ? [.stikDebug, .external] : allCases
    }

    /// The stored choice, or the default; never one this environment cannot run.
    public static func effective(stored: String?, inLiveContainer: Bool) -> JitMethod {
        let m = stored.flatMap(JitMethod.init(rawValue:)) ?? .builtIn
        return choices(inLiveContainer: inLiveContainer).contains(m) ? m : .external
    }

    /// Whether JIT needs Playport's own pairing and LocalDevVPN (the setup checklist's first two steps).
    public var usesPairing: Bool { self == .builtIn }
    /// Whether the method needs LocalDevVPN's tunnel (StikDebug reaches the phone through it too).
    public var usesTunnel: Bool { self != .external }

    public var label: String {
        switch self {
        case .builtIn: PlayportText.choose("Built-in", zhHans: "内置")
        case .stikDebug: "StikDebug"
        case .external: PlayportText.choose("Another app", zhHans: "其他应用")
        }
    }

    /// The picker's grey text at the row's right.
    public var detail: String {
        switch self {
        case .builtIn: PlayportText.choose("Playport's own helper", zhHans: "Playport 内置助手")
        case .stikDebug: PlayportText.choose("Play opens StikDebug", zhHans: "启动时打开 StikDebug")
        case .external: PlayportText.choose("Play waits for it", zhHans: "启动时等待就绪")
        }
    }

    /// Only these explicitly player-facing reasons bypass the release
    /// screen's filtering of raw helper errors.
    public static let debuggerFailurePrefix = "JIT setup: "

    public static func debuggerFailure(in reason: String) -> String? {
        guard reason.hasPrefix(debuggerFailurePrefix) else { return nil }
        return String(reason.dropFirst(debuggerFailurePrefix.count))
    }

    /// An absent live tracer is not the same as a process's persistent
    /// CS_DEBUGGED flag. Explain the next UI step, without claiming to know
    /// which script the other app ran.
    public func debuggerFailureMessage(detached: Bool, inLiveContainer: Bool) -> String {
        let why = detached ? PlayportText.choose("The debugger is no longer attached.", zhHans: "调试器已断开。") : PlayportText.choose("No live debugger arrived.", zhHans: "没有调试器接入。")
        switch self {
        case .builtIn:
            return why + PlayportText.choose(" Check Built-in JIT in Settings › Setup check, then close Playport and try again.", zhHans: "请在“设置 › 设置检查”中检查内置 JIT，关闭 Playport 后重试。")
        case .stikDebug, .external:
            let target = inLiveContainer ? "LiveContainer" : "Playport"
            let launch = inLiveContainer ? PlayportText.choose("launch Playport again from LiveContainer with JIT", zhHans: "从 LiveContainer 启用 JIT 并重新启动 Playport") : PlayportText.choose("relaunch Playport with JIT", zhHans: "启用 JIT 并重新启动 Playport")
            return why + PlayportText.choose(" In StikDebug, assign universal.js to \(target), then \(launch). A plain attach-and-detach does not prepare Playport's JIT pool.", zhHans: "请在 StikDebug 中为 \(target) 指定 universal.js，然后\(launch)。仅连接后断开无法为 Playport 准备 JIT 内存池。")
        }
    }

    /// StikDebug's request (StikJIT INTEGRATION.md, "Configure the JIT methods"):
    /// the bundle ID to return to, the PID to attach to, and the script.
    public static func stikDebugURL(bundleID: String, pid: Int32) -> URL? {
        var c = URLComponents()
        c.scheme = "stikdebug"
        c.host = "enable-jit"
        c.queryItems = [URLQueryItem(name: "bundle-id", value: bundleID),
                        URLQueryItem(name: "pid", value: String(pid)),
                        URLQueryItem(name: "script-name", value: stikDebugScript)]
        return c.url
    }
}
