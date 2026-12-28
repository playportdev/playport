// SPDX-License-Identifier: GPL-3.0-or-later
// Over the dimmed first-run checklist once every step is settled. Continue is
// always highlighted: touch or A leaves setup; B closes only this overlay.

import PlayportKit
import SwiftUI

struct SetupCompletionView: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.7).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 38)).foregroundStyle(PP.ok)
                Text(PlayportText.choose("You're all set", zhHans: "准备就绪")).font(PP.display(30))
                Text(PlayportText.choose("Choose a game and start playing.", zhHans: "选一款游戏开始玩吧。"))
                    .font(.system(size: 15)).foregroundStyle(PP.muted)
                Button { PadModal.shared.press(.a) } label: {
                    HStack(spacing: 10) {
                        PadGlyph(button: .a, inverted: true)
                        Text(PlayportText.choose("Continue", zhHans: "继续")).font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(PP.onAccent)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(PP.accent, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("setup-continue")
                PadModalHint(button: .b, label: PlayportText.choose("Back to steps", zhHans: "返回设置步骤")) { PadModal.shared.press(.b) }
            }
            .padding(28)
            .frame(width: 370)
            .background(PP.surface, in: RoundedRectangle(cornerRadius: 18))
        }
        .foregroundStyle(PP.text)
        .accessibilityIdentifier("setup-complete")
    }
}
