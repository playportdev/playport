// SPDX-License-Identifier: GPL-3.0-or-later
// Settings › About › Licences, pages shown in place of the About section
// (AppNavigation.licences; SettingsView.swift). The list: Playport's copyright,
// licence, warranty notice and where its source is (the GPL's Appropriate Legal
// Notices), then every component the app carries with its licence, the credit
// lines and, until the selection is reviewed, its open questions. A component:
// its licence files. A file: its text, one row a paragraph so the ring scrolls
// through it. The list comes from the bundled Licenses/components.json
// (PlayportKit Licences, docs/NOTICES.md); a build without it says so rather
// than showing a placeholder. Every row is on Settings' ring: A opens, B goes
// back a page.

import PlayportKit
import SwiftUI

extension LicencePage {
    /// The row that opens this page on the page under it; the ring goes back to it.
    var row: String {
        switch self {
        case .list: "set:licences"
        case .component(let name): "set:lic:c:" + name
        case .text(let file): "set:lic:f:" + file
        }
    }

    /// Where the ring starts on this page.
    var firstItem: String {
        switch self {
        case .list: "set:lic:playport"
        case .component: "set:lic:head"
        case .text: "set:lic:p:0"
        }
    }
}

@MainActor
enum BundledLicences {
    static let copyright = "Copyright (C) 2026 The Playport authors"
    static let directory = Bundle.main.bundleURL.appendingPathComponent(PlayportText.choose("Licenses", zhHans: "许可协议"), isDirectory: true)
    static let loaded: Result<Licences, Error> = Result { try Licences.load(directory: directory) }
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
    }
}

struct LicencePageView: View {
    let page: LicencePage

    var body: some View {
        switch page {
        case .list: LicencesList()
        case .component(let name): LicenceComponentPage(name: name)
        case .text(let file): LicenceTextPage(file: file)
        }
    }
}

/// A paragraph on the ring: A does nothing, the ring moving onto it scrolls it into view.
private struct LicenceParagraph: View {
    let id: String
    let text: String
    var monospaced = false
    var warning = false

    var body: some View {
        Text(text)
            .font(monospaced ? .system(size: 12, design: .monospaced) : .system(size: 13))
            .foregroundStyle(warning ? Color(hex: 0xFF9A8A) : PP.soft)
            .lineSpacing(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(PP.surface, in: RoundedRectangle(cornerRadius: 10))
            .padItem("set:lic:" + id, hint: "", cornerRadius: 10) {}
    }
}

private struct LicencesList: View {
    var body: some View {
        VStack(spacing: 8) {
            SettingsNote(text: "Playport \(BundledLicences.version) · \(BundledLicences.copyright)")
            LicenceParagraph(id: "playport", text: PlayportText.choose("Playport is free software: you can redistribute it and/or modify it ", zhHans: "Playport 是自由软件，您可以依据自由软件基金会发布的")
                             + PlayportText.choose("under the terms of the GNU General Public License as published by the Free Software ", zhHans: "《GNU 通用公共许可证》")
                             + PlayportText.choose("Foundation, either version 3 of the License, or (at your option) any later version, ", zhHans: "第 3 版或您选择的任何后续版本重新分发和修改它，")
                             + PlayportText.choose("with the additional permission of its licence exception.", zhHans: "并享有许可例外条款授予的额外权限。"))
            LicenceParagraph(id: "warranty", text: PlayportText.choose("Playport is distributed in the hope that it will be useful, but ", zhHans: "我们希望 Playport 对您有所帮助，但不提供任何担保，")
                             + PlayportText.choose("WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS ", zhHans: "包括对适销性或特定用途适用性的默示担保。")
                             + PlayportText.choose("FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.", zhHans: "详情请参阅《GNU 通用公共许可证》。"))
            if case .success(let licences) = BundledLicences.loaded {
                if licences.contains(Licences.playportLicence) { fileRow(PlayportText.choose("GNU General Public License", zhHans: "GNU 通用公共许可证"), Licences.playportLicence) }
                if licences.contains(Licences.playportException) { fileRow(PlayportText.choose("Additional permission", zhHans: "额外权限"), Licences.playportException) }
            }
            PadSectionHeader(text: PlayportText.choose("Source code", zhHans: "源代码"))
            LicenceParagraph(id: "source", text: PlayportText.choose("The complete source code of this version, with every change Playport ", zhHans: "本版本的完整源代码包含 Playport")
                             + PlayportText.choose("makes to the projects it is built from and how to build it, is published free of charge ", zhHans: "对所依赖项目的全部修改及构建说明，免费")
                             + PlayportText.choose("beside it, on the release it came from, as Playport-\(BundledLicences.version)-source.tar. ", zhHans: "放在该版本的发布页，文件名为 Playport-\(BundledLicences.version)-source.tar。")
                             + PlayportText.choose("You may copy, change and share Playport under these licences.", zhHans: "可根据这些许可协议复制、修改和分享 Playport。"))
            switch BundledLicences.loaded {
            case .success(let licences):
                PadSectionHeader(text: PlayportText.choose("Components", zhHans: "组件"))
                ForEach(licences.components) { c in
                    PadRow(id: LicencePage.component(c.name).row, title: c.name, value: c.licence, accessory: .chevron,
                           hint: PlayportText.choose("Open", zhHans: "打开")) {
                        AppNavigation.shared.openLicence(.component(c.name))
                    }
                }
                SettingsNote(text: PlayportText.choose("Each part of Playport keeps its own licence. These are the texts it carries.", zhHans: "Playport 各组件保留各自的许可协议，以下为随附原文。"))
                if !licences.credits.isEmpty {
                    PadSectionHeader(text: PlayportText.choose("Credits", zhHans: "致谢"))
                    ForEach(licences.credits.indices, id: \.self) { i in
                        LicenceParagraph(id: "credit:\(i)", text: licences.credits[i])
                    }
                }
                if !licences.reviewed {
                    PadSectionHeader(text: PlayportText.choose("Not yet reviewed", zhHans: "尚未审核"))
                    ForEach(licences.open.indices, id: \.self) { i in
                        LicenceParagraph(id: "open:\(i)", text: licences.open[i])
                    }
                    SettingsNote(text: PlayportText.choose("This build's notices have not had their release review (status: \(licences.status)).", zhHans: "此版本的许可声明尚未通过发布审核（状态：\(licences.status)）。"))
                }
            case .failure(let error):
                PadSectionHeader(text: PlayportText.choose("Components", zhHans: "组件"))
                LicenceParagraph(id: "missing", text: PlayportText.choose("This build carries no licence notices: \(String(describing: error))", zhHans: "此版本不含许可声明：\(String(describing: error))"),
                                 warning: true)
            }
        }
    }

    private func fileRow(_ title: String, _ file: String) -> some View {
        PadRow(id: LicencePage.text(file).row, title: title, accessory: .chevron, hint: PlayportText.choose("Read", zhHans: "阅读")) {
            AppNavigation.shared.openLicence(.text(file))
        }
    }
}

private struct LicenceComponentPage: View {
    let name: String

    var body: some View {
        VStack(spacing: 8) {
            if case .success(let licences) = BundledLicences.loaded,
               let component = licences.components.first(where: { $0.name == name }) {
                SettingsNote(text: "\(component.name) · \(component.licence)")
                SettingsInfoRow(id: "lic:head", title: component.name, value: component.licence)
                ForEach(component.files, id: \.self) { file in
                    PadRow(id: LicencePage.text(file).row, title: file, accessory: .chevron, hint: PlayportText.choose("Read", zhHans: "阅读")) {
                        AppNavigation.shared.openLicence(.text(file))
                    }
                }
            } else {
                LicenceParagraph(id: "head", text: PlayportText.choose("\(name) is not in this build's licences.", zhHans: "当前版本的许可列表中没有 \(name)。"), warning: true)
            }
        }
    }
}

private struct LicenceTextPage: View {
    let file: String
    @State private var paragraphs: [String]?
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 8) {
            SettingsNote(text: file)
            if let failure {
                LicenceParagraph(id: "p:0", text: failure, warning: true)
            } else if let paragraphs {
                // Lazy: a long text draws the paragraphs near the ring, and the ring
                // moving down scrolls the next ones into being.
                LazyVStack(spacing: 8) {
                    ForEach(paragraphs.indices, id: \.self) { i in
                        LicenceParagraph(id: "p:\(i)", text: paragraphs[i], monospaced: true)
                    }
                }
            } else {
                // Keep the first row on the ring while the text loads. A spinner
                // left only the sidebar focusable, so the ring fell onto Steam
                // and B closed Settings instead of returning to the file list.
                LicenceParagraph(id: "p:0", text: PlayportText.choose("Loading licence text…", zhHans: "正在加载许可协议…"))
            }
        }
        .task(id: file) {
            guard case .success(let licences) = BundledLicences.loaded else {
                failure = PlayportText.choose("This build carries no licence notices.", zhHans: "此版本不含许可声明。")
                return
            }
            do {
                let p = Licences.paragraphs(try licences.text(of: file))
                if p.isEmpty { failure = PlayportText.choose("\(file) is empty.", zhHans: "\(file) 为空。") } else { paragraphs = p }
            } catch {
                failure = PlayportText.choose("\(file) could not be read: \(String(describing: error))", zhHans: "无法读取 \(file)：\(String(describing: error))")
            }
        }
    }
}
