// SPDX-License-Identifier: GPL-3.0-or-later
// The controls' and gyro aim's settings screens (docs/design/2026-10-09-touch-controls:
// GameOptionsControls.dc.html, GyroAim.dc.html):
//
// - GameControlsOptionRows: Game options' Controls section, the game's own
//   on-screen controls (layout, d-pad, right stick, opacity), the layout editor
//   (Edit on-screen layout, UI/LayoutEditorView.swift, over the game's art) and the entries to
//   its Controller page (UI/ControllerMapView.swift) and its Gyro aim page. Each shows "Default · X" while it follows Settings ›
//   Controls, the amber dot while the game sets it, and Y puts it back.
// - GyroAimPanel: Game options › Controls › Gyro aim (AppRoutes.GamePanel.gyro),
//   the game's own gyro aim (PlayportKit GyroRow), over Game options.
// - GyroTestArea: beside it, the dot that follows the aim. While the page is
//   up and no game runs, GyroSensors runs the sensors for it (GyroRun.previewing)
//   through the same GyroAim, and the output reaches only the dot, never a guest
//   (GyroFeed.process in preview); the page going, or the app leaving the front,
//   stops them.
// - GyroDefaultsRows: Settings › Controls › Gyro aim, the `gyro.*` defaults.
//
// Every change applies at once (ControlsStore), in a running game too.

import HostIOKit
import PlayportKit
import SwiftUI

// MARK: Game options › Controls

struct GameControlsOptionRows: View {
    let titleID: String
    /// The game's name, the pickers' context.
    let context: String
    @ObservedObject private var store = ControlsStore.shared
    @ObservedObject private var navigation = AppNavigation.shared

    var body: some View {
        let own = store.game(titleID)
        let inherited = ControlsState.resolve(game: nil, defaults: store.defaults, controllerConnected: false)
        // The game's compatibility default (decision 0074), where it is the layout the game starts on.
        let entry = LaunchSettingsStore.compat.entry(for: titleID)
        let suggested = ControlsState.resolve(game: nil, defaults: store.defaults, controllerConnected: false,
                                              compat: entry?.controls).layout
        let compat = suggested == inherited.layout ? nil : suggested
        PadSectionHeader(text: PlayportText.choose("Controls", zhHans: "操控")).id("controls")
        if let entry, compat != nil {
            // What the marker means, as Graphics' row says it for launch settings (GameDetailView).
            PadRow(id: "opt:compatControls", title: PlayportText.choose("\(OptionValue.compatMarker) Set for this game's compatibility", zhHans: "\(OptionValue.compatMarker) 为兼容此游戏而设置"),
                   subtitle: entry.reason + PlayportText.choose(" Your own choice on the row below wins; Y on it comes back to this.", zhHans: "以下设置优先，按 Y 可恢复此选项。"),
                   subtitleLines: nil, style: .plain, hint: PlayportText.choose("Info", zhHans: "信息")) {}
        }
        choiceRow("opt:layout", PlayportText.choose("On-screen controls", zhHans: "屏幕按键"), \.layout, all: OnScreenLayout.allCases, inherited: inherited.layout,
                  compat: compat, name: \.title, detail: PlayportText.choose("Shown while no controller is connected", zhHans: "未连接手柄时显示"))
        // The Gamepad preset's d-pad and right stick: only while the game plays that preset itself
        // (no copy of its own, not another layout), where they change what is drawn.
        let plays = ControlsState.resolve(game: own, defaults: store.defaults, controllerConnected: false, compat: entry?.controls)
        if plays.hasGamepadOptions {
            choiceRow("opt:dpad", PlayportText.choose("D-pad", zhHans: "方向键"), \.dpad, all: OnScreenDpad.allCases, inherited: inherited.dpad, name: \.title,
                      detail: PlayportText.choose("Above the left stick", zhHans: "位于左摇杆上方"))
            choiceRow("opt:rightStick", PlayportText.choose("Right stick", zhHans: "右摇杆"), \.rightStick, all: OnScreenRightStick.allCases,
                      inherited: inherited.rightStick, name: \.title, detail: PlayportText.choose("Beside A/B/X/Y", zhHans: "在 A/B/X/Y 旁边"))
        }
        let opacity = OptionValue.of(own: own.opacity, inherited: inherited.opacity, name: ControlsOpacity.label)
        PadRow(id: "opt:opacity", title: PlayportText.choose("Opacity", zhHans: "不透明度"), value: opacity.text, accessory: .chevron, changed: opacity.changed,
               style: .plain, reset: opacity.changed ? { set { $0.opacity = nil } } : nil) {
            PadModal.shared.picker(
                title: PlayportText.choose("Opacity", zhHans: "不透明度"), context: PlayportText.choose("\(context) · Controls", zhHans: "\(context) · 操控"), note: Self.note,
                options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"), detail: ControlsOpacity.label(inherited.opacity) + PlayportText.choose(", from Settings", zhHans: "，来自设置"))]
                    + ControlsOpacity.steps.map { PadOption(id: String($0), label: ControlsOpacity.label($0)) },
                selected: own.opacity.map { String(ControlsOpacity.step($0, by: 0)) } ?? "") { id in set { $0.opacity = Double(id) } }
        }
        // The layout editor (UI/LayoutEditorView.swift) over the game's art; the dot and Y for the game's own copies.
        PadRow(id: LayoutEditorSession.gameRowID, title: PlayportText.choose("Edit on-screen layout", zhHans: "编辑屏幕按键布局"),
               value: own.layouts.isEmpty ? PlayportText.choose("Over the game", zhHans: "覆盖在游戏上方")
                   : PlayportText.choose("Your ", zhHans: "自定义：") + OnScreenLayout.allCases.filter { own.layouts[$0] != nil }.map(\.title).joined(separator: ", "),
               accessory: .chevron, changed: !own.layouts.isEmpty, style: .plain, hint: PlayportText.choose("Open", zhHans: "打开"),
               reset: own.layouts.isEmpty ? nil : { set { $0.layouts = [:] } }) {
            LayoutEditorSession.shared.openOverArt(titleID: titleID, title: context)
        }
        // The Controller page (UI/ControllerMapView.swift): the game's controller map and its look speed.
        // The dot and Y for its own map or look speed; "Default ·" while the mode is Settings'.
        let ownMap = own.controllerMap != nil || own.lookSpeed != nil
        PadRow(id: ControllerMapView.gameRowID, title: PlayportText.choose("Controller", zhHans: "手柄"), subtitle: nil,
               value: (own.controllerMap == nil ? PlayportText.choose("Default · ", zhHans: "默认 · ") : "") + own.controllerMap(over: store.defaults).mode.title,
               accessory: .chevron, changed: ownMap, style: .plain, hint: PlayportText.choose("Open", zhHans: "打开"),
               reset: ownMap ? {
                   ControllerMapAccess.resetToDefault(.game(titleID), context: context) {
                       set { $0.controllerMap = nil; $0.lookSpeed = nil }
                   }
               } : nil) {
            navigation.gamePanels.append(.controller)
        }
        let gyro = store.gyro(titleID)
        PadRow(id: "opt:gyro", title: PlayportText.choose("Gyro aim", zhHans: "陀螺仪瞄准"), value: GyroText.summary(gyro), accessory: .chevron, changed: own.gyro != nil,
               style: .plain, hint: PlayportText.choose("Open", zhHans: "打开"), reset: own.gyro == nil ? nil : { set { $0.gyro = nil } }) {
            navigation.gamePanels.append(.gyro)
        }
    }

    static let note = PlayportText.choose("For this game, at once, in a game too.", zhHans: "仅对此游戏生效，游戏中修改也会立即生效。")

    private func set(_ change: (inout GameControls) -> Void) {
        var c = store.game(titleID)
        change(&c)
        store.setGame(titleID, c)
    }

    /// `compat`: the game's compatibility default, when it is not `inherited`.
    private func choiceRow<T: RawRepresentable & CaseIterable & Equatable>(
        _ id: String, _ title: String, _ key: WritableKeyPath<GameControls, T?>, all: [T], inherited: T, compat: T? = nil,
        name: KeyPath<T, String>, detail: String
    ) -> some View where T.RawValue == String {
        let own = store.game(titleID)[keyPath: key]
        let v = OptionValue.of(own: own, compat: compat, inherited: inherited, name: { $0[keyPath: name] })
        let fallback = compat.map { $0[keyPath: name] + PlayportText.choose(", for this game's compatibility", zhHans: "，用于兼容此游戏") } ?? inherited[keyPath: name] + PlayportText.choose(", from Settings", zhHans: "，来自设置")
        return PadRow(id: id, title: title, value: v.text, accessory: .chevron, changed: v.changed, style: .plain,
                      reset: v.changed ? { set { $0[keyPath: key] = nil } } : nil) {
            PadModal.shared.picker(
                title: title, context: PlayportText.choose("\(context) · Controls", zhHans: "\(context) · 操控"), note: detail + ". " + Self.note,
                options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"), detail: fallback)]
                    + all.map { PadOption(id: $0.rawValue, label: $0[keyPath: name]) },
                selected: own?.rawValue ?? "") { choice in set { $0[keyPath: key] = T(rawValue: choice) } }
        }
    }
}

// MARK: Game options › Controls › Gyro aim

/// The page's rows, at the right where Game options was (GyroAim.dc.html).
struct GyroAimPanel: View {
    let titleID: String
    let context: String
    @ObservedObject private var store = ControlsStore.shared
    @ObservedObject private var sensors = GyroSensors.shared
    @ObservedObject private var focus = PadFocus.shared

    var body: some View {
        let own = store.game(titleID).gyro
        let now = store.gyro(titleID)
        let defaults = store.gyroDefaults
        VStack(alignment: .leading, spacing: 2) {
            Text(PlayportText.choose("\(context) · Controls", zhHans: "\(context) · 操控")).font(.system(size: 12)).foregroundStyle(PP.muted)
                .padding(.horizontal, 14)
            Text(PlayportText.choose("Gyro aim", zhHans: "陀螺仪瞄准")).font(PP.display(22)).foregroundStyle(PP.text)
                .padding(.horizontal, 14).padding(.bottom, 2)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(GyroRow.allCases.filter { $0.isShown(in: now) }, id: \.self) { row in
                            gyroRow(row, own: own, now: now, defaults: defaults)
                        }
                        PadRow(id: "gyro:calibration", title: PlayportText.choose("Calibration", zhHans: "校准"), value: PlayportText.choose("Automatic · when still", zhHans: "自动 · 静止时"), style: .plain,
                               hint: "") {}
                    }
                    .padding(.bottom, 18)
                }
                .onChange(of: focus.focused) { _, id in
                    guard let id, id.hasPrefix("gyro:"), id != GyroTestArea.itemID else { return }
                    withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) }
                }
            }
        }
        .padding(.top, 18).padding(.leading, 20).padding(.trailing, 28)
    }

    @ViewBuilder
    private func gyroRow(_ row: GyroRow, own: GameGyro?, now: GyroSettings, defaults: GyroSettings) -> some View {
        let id = "gyro:" + row.rawValue
        let changed = row.isSet(in: own)
        let reset: (() -> Void)? = changed ? { save(row.cleared(own)) } : nil
        if row.isSwitch {
            let on = row.id(in: now) == "true"
            PadRow(id: id, title: row.title, accessory: .toggle(on), changed: changed, style: .plain,
                   hint: on ? PlayportText.choose("Turn off", zhHans: "关闭") : PlayportText.choose("Turn on", zhHans: "开启"), reset: reset) {
                // Back to following the default when that is what it becomes.
                let next = String(!on)
                save(next == row.id(in: defaults) ? row.cleared(own) : row.setting(next, in: own))
            }
        } else {
            let text: (value: String, why: String?) = switch row {
            case .source: GyroText.sourceInUse(now.source, device: sensors.device(for: now))
            case .smoothing: (GyroText.smoothingInUse(now.smoothing, device: sensors.device(for: now)), nil)
            default: (row.text(now), nil)
            }
            PadRow(id: id, title: row.title, subtitle: text.why ?? Self.subtitle(row),
                   value: changed ? text.value : PlayportText.choose("Default · ", zhHans: "默认 · ") + text.value, accessory: .chevron, changed: changed,
                   style: .plain, reset: reset,
                   adjust: row.isNumber ? { by in save(row.setting(row.step(now, by: by), in: own)) } : nil) {
                PadModal.shared.picker(
                    title: row.title, context: PlayportText.choose("\(context) · Gyro aim", zhHans: "\(context) · 陀螺仪瞄准"), note: GameControlsOptionRows.note,
                    options: [PadOption(id: "", label: PlayportText.choose("Default", zhHans: "默认"), detail: row.text(defaults) + PlayportText.choose(", from Settings", zhHans: "，来自设置"))]
                        + row.choices.map { PadOption(id: $0.id, label: $0.label, detail: Self.detail(row, $0.id)) },
                    selected: changed ? row.choices[row.index(in: now)].id : "") { choice in
                    save(row.setting(choice.isEmpty ? nil : choice, in: own))
                }
            }
        }
    }

    private func save(_ gyro: GameGyro?) {
        var c = store.game(titleID)
        c.gyro = gyro
        store.setGame(titleID, c)
    }

    /// The grey line under a row.
    static func subtitle(_ row: GyroRow) -> String? {
        switch row {
        case .output: PlayportText.choose("Always on while chosen: no button to hold", zhHans: "选中后始终启用，无需按住按键")
        case .pauseButton: PlayportText.choose("Held, the aim stops (to recentre)", zhHans: "按住暂停瞄准（方便回正）")
        case .sensitivity: PlayportText.choose("Left and right change it", zhHans: "左右调整")
        case .antiDeadZone: PlayportText.choose("Where the stick starts: past the game's own dead zone", zhHans: "摇杆起点：越过游戏自身的死区")
        case .smoothing: PlayportText.choose("Steadies slow turns; a little delay", zhHans: "稳定缓慢转动，略有延迟")
        case .turnAxis: PlayportText.choose("Player space works however you hold it", zhHans: "玩家空间模式适用于各种握持姿势")
        default: nil
        }
    }

    /// A choice's grey text in the picker.
    static func detail(_ row: GyroRow, _ id: String) -> String? {
        switch (row, id) {
        case (.output, "mouse"): PlayportText.choose("For games that aim with the mouse", zhHans: "适用于鼠标瞄准的游戏")
        case (.output, "rightStick"): PlayportText.choose("For games that read only a controller", zhHans: "适用于仅支持手柄的游戏")
        case (.antiDeadZone, "0.0"): PlayportText.choose("The stick starts at rest", zhHans: "摇杆初始位置为静止状态")
        case (.antiDeadZone, "0.27"): PlayportText.choose("XInput's dead zone: most games", zhHans: "XInput 死区：适用于大多数游戏")
        case (.smoothing, "auto"): PlayportText.choose("Off for a controller's gyro, Normal for the iPhone's", zhHans: "手柄陀螺仪默认关闭，本机默认为普通")
        case (.smoothing, "off"): PlayportText.choose("Every turn as it comes: no delay", zhHans: "即时响应每次转动，无延迟")
        case (.smoothing, "light"): PlayportText.choose("Half Normal's, for a steadier hand", zhHans: "普通灵敏度的一半，操作更稳")
        case (.smoothing, "normal"): PlayportText.choose("Steadies a held aim; slow turns lag a little", zhHans: "稳定瞄准，缓慢转动时略有延迟")
        case (.source, "auto"): PlayportText.choose("A controller's gyro when it has one, else the iPhone's", zhHans: "优先使用手柄陀螺仪，否则使用本机陀螺仪")
        case (.source, "controller"): PlayportText.choose("DualSense, DualShock 4 and others with a gyro", zhHans: "DualSense、DualShock 4 等带陀螺仪的手柄")
        case (.turnAxis, "playerSpace"): PlayportText.choose("Turns about the world's up, however you hold it", zhHans: "无论怎样握持，均绕垂直于地面的轴旋转")
        case (.turnAxis, "yaw"): PlayportText.choose("Turns about the device's own up", zhHans: "绕设备自身的竖轴旋转")
        case (.turnAxis, "roll"): PlayportText.choose("Turns like a steering wheel", zhHans: "像方向盘一样转动")
        default: nil
        }
    }
}

/// The dot that follows the aim (GyroAim.dc.html's "Try it"): runs the sensors
/// for itself while it is on screen and no game runs, with `target`'s settings.
struct GyroTestArea: View {
    static let itemID = "gyro:test"
    let target: GyroPreviewTarget
    @ObservedObject private var sensors = GyroSensors.shared
    @ObservedObject private var store = ControlsStore.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let settings: GyroSettings = switch target {
        case .game(let id): store.gyro(id)
        case .defaults: store.gyroDefaults
        }
        VStack(alignment: .leading, spacing: 8) {
            Text(PlayportText.choose("TRY IT · THE DOT IS YOUR AIM", zhHans: "试一试 · 圆点代表瞄准位置")).font(.system(size: 10, weight: .semibold)).tracking(0.8)
                .foregroundStyle(PP.muted)
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(PP.background)
                RoundedRectangle(cornerRadius: 14).stroke(PP.line, lineWidth: 1)
                // The middle: where the dot starts, and where a tap brings it back.
                Circle().stroke(PP.text.opacity(0.4), lineWidth: 1.5).frame(width: 40, height: 40)
                Circle().stroke(PP.text.opacity(0.6), lineWidth: 1.5).frame(width: 10, height: 10)
                if case .previewing = sensors.run {
                    TimelineView(.animation) { _ in
                        let p = sensors.feed.preview
                        GeometryReader { geo in
                            let w = geo.size.width / 2 - 12, h = geo.size.height / 2 - 12
                            Circle().fill(PP.accent).frame(width: 14, height: 14).shadow(color: PP.accent, radius: 7)
                                .position(x: geo.size.width / 2 + p.dot.x * w, y: geo.size.height / 2 - p.dot.y * h)
                        }
                        .overlay(alignment: .bottomTrailing) {
                            // The bias learnt while still (GyroAim's calibration).
                            Text(p.calibrated ? "● Calibrated" : PlayportText.choose("Hold still a moment to calibrate", zhHans: "请保持静止片刻以校准"))
                                .font(.system(size: 10)).foregroundStyle(p.calibrated ? PP.ok : PP.muted)
                                .padding(8)
                        }
                    }
                } else {
                    Text(status(settings)).font(.system(size: 13)).foregroundStyle(PP.soft).multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
            .frame(maxHeight: .infinity)
            .padItem(Self.itemID, hint: PlayportText.choose("Centre", zhHans: "居中"), cornerRadius: 14) { sensors.feed.centreDot() }
            .accessibilityIdentifier("gyro-test-area")
            Text(hint(settings)).font(.system(size: 12)).foregroundStyle(PP.muted).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(PP.surface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(PP.raised, lineWidth: 1))
        .onAppear { sensors.preview(target, active: scenePhase == .active) }
        .onDisappear { sensors.preview(nil, active: true) }
        .onChange(of: scenePhase) { _, phase in sensors.preview(target, active: phase == .active) }
    }

    /// Why the dot is not shown.
    private func status(_ s: GyroSettings) -> String {
        if s.output == .off { return PlayportText.choose("Gyro aim is off. Choose Mouse or Right stick to try it.", zhHans: "陀螺仪瞄准已关闭。选择鼠标或右摇杆即可试用。") }
        if let why = GyroText.sourceInUse(s.source, device: sensors.device(for: s)).why { return why + "." }
        return PlayportText.choose("Starting…", zhHans: "正在启动…")
    }

    private func hint(_ s: GyroSettings) -> String {
        switch s.output {
        case .rightStick: PlayportText.choose("Turn to push the stick: the dot comes back to the middle when you stop. Tap to centre.", zhHans: "转动设备推动摇杆，停止后圆点会回中。轻点回中。")
        default: PlayportText.choose("Turn to move across, tilt to move up and down. Tap to centre. It calibrates itself while you hold still.", zhHans: "转动设备左右移动，倾斜设备上下移动。轻点回中，保持静止可自动校准。")
        }
    }
}

// MARK: Settings › Controls › Gyro aim

/// What every game's gyro aim follows unless its Game options change it.
struct GyroDefaultsRows: View {
    @ObservedObject private var store = ControlsStore.shared
    @ObservedObject private var sensors = GyroSensors.shared

    var body: some View {
        let d = store.gyroDefaults
        PadSectionHeader(text: PlayportText.choose("Gyro aim", zhHans: "陀螺仪瞄准")).id("set:gyro")
        ForEach(GyroRow.allCases.filter { $0.isShown(in: d) }, id: \.self) { row in
            if row.isSwitch {
                SettingsSwitchRow(id: Self.id(row), title: row.title, subtitle: nil,
                                  on: Binding(get: { row.id(in: store.gyroDefaults) == "true" },
                                              set: { UserDefaults.standard.set($0, forKey: row.key) }))
            } else {
                let choices = row.choices
                let i = row.index(in: d)
                // A number between the steps (from the driver's set:) shows as itself.
                let labels = choices.indices.map { $0 == i ? row.text(d) : choices[$0].label }
                let source = GyroText.sourceInUse(d.source, device: sensors.device(for: d))
                let subtitle = switch row {
                case .source: source.why ?? PlayportText.choose("Now: ", zhHans: "当前：") + source.value
                case .smoothing: PlayportText.choose("Now: ", zhHans: "当前：") + GyroText.smoothingInUse(d.smoothing, device: sensors.device(for: d))
                    + PlayportText.choose(". Auto is Off for a controller's gyro, Normal for the iPhone's", zhHans: "。自动模式下，手柄陀螺仪默认关闭平滑，设备陀螺仪使用标准平滑")
                default: GyroAimPanel.subtitle(row)
                }
                PadValueRow(id: "set:" + Self.id(row), title: row.title, subtitle: subtitle,
                            values: labels, index: i) {
                    UserDefaults.standard.set(row.stored(choices[$0].id), forKey: row.key)
                }
            }
        }
        SettingsNote(text: PlayportText.choose("Gyro aim turns the view as you turn the phone or a controller with a gyro, and is always on ", zhHans: "转动设备或带陀螺仪的手柄即可调整视角。选中后")
                     + PlayportText.choose("while chosen. Each game can change these in its Game options › Controls › Gyro aim, which has ", zhHans: "将持续生效。在“游戏选项 › 控制 › 陀螺仪瞄准”中可为每款游戏单独设置。这里有")
                     + PlayportText.choose("a test area, or turn it on and change its sensitivity in the in-game menu's Controls.", zhHans: "测试区，也可以在游戏内菜单的“控制”中开启并调整灵敏度。"))
    }

    /// `gyroOutput`, `gyroInvertX`: the row's driver id after `set:`.
    static func id(_ row: GyroRow) -> String {
        "gyro" + row.rawValue.prefix(1).uppercased() + row.rawValue.dropFirst()
    }
}
