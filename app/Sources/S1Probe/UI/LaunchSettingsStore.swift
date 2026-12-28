// SPDX-License-Identifier: GPL-3.0-or-later
// The launch settings Settings and a game's Game options edit (PlayportKit
// LaunchSettings): one global set and one per game, by catalogue id, kept in
// UserDefaults so they outlast an uninstall. LibraryModel.play resolves them
// for each launch; they take effect from the game's next launch.

import Foundation
import HostIOKit
import PlayportKit
import SwiftUI
import UIKit

@MainActor
final class LaunchSettingsStore: ObservableObject {
    static let shared = LaunchSettingsStore()

    private static let globalKey = "launchSettings.global"
    private static let gamesKey = "launchSettings.games"

    @Published var global: LaunchSettings { didSet { save(global, Self.globalKey) } }
    @Published private var games: [String: LaunchSettings] { didSet { save(games, Self.gamesKey) } }

    private init() {
        global = Self.load(LaunchSettings.self, Self.globalKey) ?? LaunchSettings()
        games = Self.load([String: LaunchSettings].self, Self.gamesKey) ?? [:]
    }

    func settings(for id: String) -> LaunchSettings { games[id] ?? LaunchSettings() }

    /// A binding to one game's settings; a game left with nothing set is dropped.
    func binding(for id: String) -> Binding<LaunchSettings> {
        Binding(get: { self.settings(for: id) },
                set: { self.games[id] = $0.isEmpty ? nil : $0 })
    }

    /// The titles' compatibility defaults (Titles/compat-defaults.json, decision 0074).
    static let compat: CompatDefaults = {
        let dir = Bundle.main.bundleURL.appendingPathComponent("Titles", isDirectory: true)
        do {
            return try CompatDefaults.load(directory: dir)
        } catch {
            WineHostRuntime.appendLog("launch settings: no compatibility defaults at Titles/\(CompatDefaults.fileName): \(error)")
            return .empty
        }
    }()

    /// A game's compatibility default, nil for none.
    func compat(for id: String) -> CompatDefaults.Entry? { Self.compat.entry(for: id) }

    /// The person's own settings for a game over its compatibility default, over Playport's
    /// defaults for every game (LaunchSettings.everyGame, decision 0153).
    func effective(for title: InstalledTitle, inheritingGraphics: Bool = false) -> LaunchSettings.Effective {
        let compat = LaunchSettings.overEveryGame(Self.compat.entry(for: title.id)?.settings)
        var game: LaunchSettings? = games[title.id].map { $0.over(compat) } ?? compat
        if inheritingGraphics { game?.graphics = compat.graphics }
        let arguments = (try? title.launchPlan(cohort: LibraryModel.cohort))?.args ?? []
        return LaunchSettings.resolve(game: game, global: global,
                                      importsDirect3D12: title.detectsDirect3D12, i386: title.isI386,
                                      arguments: arguments)
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}

/// How the pickers name a screen spec and a limit on this phone.
enum LaunchSettingsText {
    /// The resolutions this panel can show in a shape, largest first.
    static func screens(_ aspect: ScreenAspect = .phone) -> [String] {
        LaunchSettings.screenPresets.filter { size($0, aspect) != nil }
    }

    /// An aspect ratio as the pickers name it.
    static func aspect(_ a: ScreenAspect) -> String { a == .phone ? PlayportText.choose("Phone", zhHans: "本机") : a.rawValue }

    /// An aspect ratio's line in a picker.
    static func aspectDetail(_ a: ScreenAspect) -> String {
        switch a {
        case .phone: PlayportText.choose("The whole screen", zhHans: "整个屏幕")
        case .wide16x9: PlayportText.choose("Side bars; for a game that shows black on a wide screen", zhHans: "两侧留黑，适用于宽屏时黑屏的游戏")
        case .wide16x10, .standard4x3: PlayportText.choose("Side bars", zhHans: "两侧留黑")
        }
    }

    static var frameLimits: [Int] { LaunchSettings.frameLimits(maxRate: UIScreen.main.maximumFramesPerSecond) }

    /// `pixels` adds the size the guest gets on this phone.
    static func screen(_ spec: String?, pixels: Bool = true, aspect: ScreenAspect = .phone) -> String {
        guard let spec else { return PlayportText.choose("Native", zhHans: "原生") }
        let px = pixels ? size(spec, aspect).map { " (\($0.0)×\($0.1))" } ?? "" : ""
        switch spec.lowercased() {
        case "native": return PlayportText.choose("Native", zhHans: "原生") + px
        case let s where Int(s) != nil: return "\(s)p" + px
        default: return spec + px
        }
    }

    static func frameLimit(_ fps: Int) -> String { fps > 0 ? "\(fps) fps" : PlayportText.choose("Off", zhHans: "关") }

    /// The size the guest gets on this phone for a screen spec (`1600×900`).
    static func pixels(_ spec: String, _ aspect: ScreenAspect = .phone) -> String? { size(spec, aspect).map { "\($0.0)×\($0.1)" } }

    /// A picker's note: when a change applies.
    static let nextStart = PlayportText.choose("Takes effect the next time the game starts.", zhHans: "下次启动游戏时生效。")

    /// A backend's line in a picker.
    static func graphicsDetail(_ g: GraphicsBackend) -> String {
        switch g {
        case .dxmt: PlayportText.choose("Direct3D 10 and 11 on Metal", zhHans: "通过 Metal 运行 Direct3D 10 和 11")
        case .vulkan: PlayportText.choose("Direct3D 8 to 12", zhHans: "Direct3D 8 至 12")
        }
    }

    static func graphics(_ g: GraphicsBackend) -> String {
        switch g {
        case .dxmt: "DXMT"
        case .vulkan: "Vulkan"
        }
    }

    /// A backend as a picker row: its name, and why it cannot be picked.
    @ViewBuilder
    static func graphicsRow(_ g: GraphicsBackend) -> some View {
        if Manifest.has(g) {
            Text(graphics(g))
        } else {
            Text(graphics(g) + PlayportText.choose(" (not in this build)", zhHans: "（当前版本未包含）")).foregroundStyle(.secondary)
        }
    }

    static func graphicsDetection(_ title: InstalledTitle) -> String {
        if title.isI386 { return PlayportText.choose("A 32-bit game: DXMT cannot run it, so the default is Vulkan.", zhHans: "DXMT 不支持此 32 位游戏，默认使用 Vulkan。") }
        guard let detection = title.direct3D, !detection.apis.isEmpty else {
            return PlayportText.choose("The game's Direct3D version could not be detected.", zhHans: "无法检测游戏的 Direct3D 版本。")
        }
        return PlayportText.choose("Found references to \(detection.summary). This does not identify a dual-renderer game's active API.", zhHans: "检测到对 \(detection.summary) 的引用。若游戏支持两种渲染器，无法据此判断实际使用的接口。")
    }

    static let graphicsFooter = PlayportText.choose("The default is Vulkan: Direct3D 8 to 11 through DXVK and Direct3D 12 through vkd3d-proton, ", zhHans: "默认使用 Vulkan。Direct3D 8 至 11 通过 DXVK 运行，Direct3D 12 通过 vkd3d-proton 运行，")
        + PlayportText.choose("on Mesa's KosmicKrisp driver. DXMT runs Direct3D 10 and 11 straight on Metal.", zhHans: "均使用 Mesa 的 KosmicKrisp 驱动。DXMT 可直接在 Metal 上运行 Direct3D 10 和 11。")

    static func ordering(_ s: MemoryOrdering.Setting) -> String {
        switch s {
        case .tso: PlayportText.choose("Loads and stores", zhHans: "读取和写入")
        case .halfBarrier: PlayportText.choose("Unaligned atomics", zhHans: "未对齐的原子操作")
        case .vector: PlayportText.choose("Vector loads and stores", zhHans: "向量读取和写入")
        case .memcpySet: PlayportText.choose("Block copies and fills", zhHans: "块复制与填充")
        }
    }

    static let orderingFooter = PlayportText.choose("How closely the x86 emulator keeps the order in which x86 cores make memory ", zhHans: "控制 x86 模拟器在多大程度上保留各核心的内存写入")
        + PlayportText.choose("writes visible to other threads. Default is the game's profile, from Proton's settings for it. Ordering more ", zhHans: "对其他线程可见的顺序。默认采用源自 Proton 的游戏配置。顺序越严格，")
        + PlayportText.choose("costs frame time; ordering less can make a multithreaded game compute wrong results or hang. Vector covers ", zhHans: "每帧耗时越长。放宽顺序可能让多线程游戏计算错误或卡死。向量包括")
        + PlayportText.choose("SSE and AVX, block copies and fills cover rep movs and rep stos, and unaligned atomics are kept atomic ", zhHans: " SSE 和 AVX，块复制与填充包括 rep movs 和 rep stos。非对齐原子操作")
        + PlayportText.choose("with half barriers. Block size is the most x86 instructions the emulator translates at once: smaller ", zhHans: "通过半屏障保持原子性。块大小指一次翻译的 x86 指令数上限。")
        + PlayportText.choose("blocks compile in shorter bursts, larger ones run with fewer jumps between blocks. Changes apply from ", zhHans: "小块的单次编译耗时较短，大块运行时的块间跳转较少。更改将在")
        + PlayportText.choose("the game's next launch.", zhHans: "下次启动游戏时生效。")

    static let diskCacheFooter = PlayportText.choose("Whether the x86 emulator keeps the code it translates on the phone, in the ", zhHans: "是否将 x86 模拟器翻译后的代码保存在本机 Windows 环境的")
        + PlayportText.choose("prefix's AppData\\Local\\fex-emu, so a later start of the game reuses it instead of translating it again. ", zhHans: " AppData\\Local\\fex-emu 中，以便下次启动时复用。")
        + PlayportText.choose("Changes apply from the game's next launch.", zhHans: "更改将在下次启动游戏时生效。")

    static let x87Footer = PlayportText.choose("The precision at which the x86 emulator runs a game's x87 floating point. 80-bit is ", zhHans: "控制 x86 模拟器的 x87 浮点精度。80 位精度准确，")
        + PlayportText.choose("exact but done in software, many instructions for each one; 64-bit uses the CPU's own and is far cheaper, ", zhHans: "但软件模拟需要执行更多指令。64 位使用 CPU 原生计算，开销低得多，")
        + PlayportText.choose("and can differ from Windows where a game relies on the extra digits. Default is the game's profile. ", zhHans: "但依赖高精度的游戏可能与 Windows 下表现不同。默认采用游戏配置。")
        + PlayportText.choose("Changes apply from the game's next launch.", zhHans: "更改将在下次启动游戏时生效。")

    private static func size(_ spec: String, _ aspect: ScreenAspect = .phone) -> (Int, Int)? {
        let px = UIScreen.main.nativeBounds.size
        return Display.guestSize(panelLong: Int(px.width), panelShort: Int(px.height), spec: aspect.spec(level: spec))
    }
}
