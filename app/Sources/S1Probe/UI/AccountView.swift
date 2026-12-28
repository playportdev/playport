// SPDX-License-Identifier: GPL-3.0-or-later
// Settings › Steam account: the sign-in's status, Sign in to Steam
// (SignInView.swift: the account name on this phone, or a QR code a second
// device scans), refreshing the library, and sign-out (confirmed in a
// picker). Every control is a row on the ring.

import PlayportKit
import SteamClientKit
import SwiftUI

struct SteamAccountSettings: View {
    @EnvironmentObject private var model: SteamAccountModel

    var body: some View {
        SettingsNote(text: PlayportText.choose("Your Steam library, cloud saves and achievements come from this account.", zhHans: "通过此账号获取 Steam 游戏库、云存档和成就。"))
        SettingsInfoRow(id: "steam:status", title: AccountCopy.status(model.state), subtitle: detail)
        switch model.state {
        case let .signedIn(a), let .offline(a, _):
            signedIn(a)
        case .unknown, .restoring:
            EmptyView()
        case .signedOut, .pairing, .expired:
            // Sign in to Steam (SignInView.swift): the account name on this phone, or a QR code.
            PadRow(id: "set:steam:signin", title: PlayportText.choose("Sign in to Steam", zhHans: "登录 Steam"), subtitle: PlayportText.choose("With your account name, or a QR code from another device", zhHans: "输入账号名，或用另一台设备扫码"),
                   accessory: .chevron, hint: PlayportText.choose("Sign in", zhHans: "登录")) { SignInState.shared.open(preview: false) }
        }
    }

    private var detail: String? {
        switch model.state {
        case let .signedIn(a), let .offline(a, _):
            AccountCopy.pairedUntil(a) { $0.formatted(date: .abbreviated, time: .omitted) }
        case .unknown, .restoring: PlayportText.choose("Checking…", zhHans: "检查中…")
        default: nil
        }
    }

    @ViewBuilder
    private func signedIn(_ a: SteamService.Account) -> some View {
        #if !PLAYPORT_RELEASE
        // The service's raw renewal result ("not-due", "failed: …"); a release build shows none.
        if let r = model.lastRenewal {
            SettingsInfoRow(id: "steam:renewal", title: PlayportText.choose("Last renewal check", zhHans: "上次续期检查"),
                            subtitle: r.at.formatted(.relative(presentation: .named)), value: r.result)
        }
        #endif
        PadRow(id: "set:steam:refresh", title: PlayportText.choose("Refresh library", zhHans: "刷新游戏库"),
               subtitle: model.gamesError ?? model.gamesFetchedAt.map { PlayportText.choose("Fetched ", zhHans: "更新于") + $0.formatted(.relative(presentation: .named)) },
               value: model.gamesLoading ? PlayportText.choose("Asking Steam…", zhHans: "正在请求 Steam…") : nil, hint: PlayportText.choose("Refresh", zhHans: "刷新")) {
            guard !model.gamesLoading else { return }
            Task { await model.loadGames(refresh: true) }
        }
        PadRow(id: "set:steam:signout", title: model.signingOut ? PlayportText.choose("Signing out…", zhHans: "正在退出登录…") : PlayportText.choose("Sign out", zhHans: "退出登录"), subtitle: AccountCopy.signOutNote,
               destructive: true, hint: PlayportText.choose("Sign out", zhHans: "退出登录")) {
            guard !model.signingOut else { return }
            PadModal.shared.picker(
                title: PlayportText.choose("Sign out of Steam?", zhHans: "退出 Steam 账号？"), context: PlayportText.choose("Settings · Steam account", zhHans: "设置 · Steam 账号"), note: AccountCopy.signOutNote,
                options: [PadOption(id: "keep", label: PlayportText.choose("Stay signed in", zhHans: "保持登录")), PadOption(id: "out", label: PlayportText.choose("Sign out", zhHans: "退出登录"))],
                selected: "keep") { if $0 == "out" { Task { await model.signOut() } } }
        }
        #if !PLAYPORT_RELEASE
        // The sign-in screen while signed in: its steps shown, and nothing goes to Steam.
        PadRow(id: "set:steam:signinPreview", title: PlayportText.choose("Preview sign-in", zhHans: "预览登录"), subtitle: PlayportText.choose("The sign-in screen; nothing goes to Steam", zhHans: "预览登录界面，不会向 Steam 发送任何信息"),
               accessory: .chevron, hint: PlayportText.choose("Preview", zhHans: "预览")) { SignInState.shared.open(preview: true) }
        #endif
    }
}
