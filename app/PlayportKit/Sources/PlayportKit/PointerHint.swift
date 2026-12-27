// SPDX-License-Identifier: GPL-3.0-or-later
import HostIOKit

/// The note Point & click shows at the bottom of the screen as a side-bar tool
/// or the Tap to click / Trackpad switch is pressed (TouchPointer.dc.html): what
/// a finger on the game does now. A tool turned off says nothing.
public enum PointerHint {
    /// The tool and the trackpad mode before and after the press.
    public static func text(from before: (tool: PointerTool?, trackpad: Bool),
                            to after: (tool: PointerTool?, trackpad: Bool)) -> String? {
        if after.trackpad != before.trackpad {
            return after.trackpad ? "Trackpad: drag to move the pointer, tap to click" : PlayportText.choose("Tap to click: the pointer goes where you touch", zhHans: "轻点即单击，指针会移到触摸的位置")
        }
        guard after.tool != before.tool, let tool = after.tool else { return nil }
        return switch tool {
        case .rightClick: PlayportText.choose("Right click is on: your next tap right-clicks", zhHans: "右键模式已开启，下次轻点相当于单击鼠标右键")
        case .hover: PlayportText.choose("Hover is on: your finger moves the pointer without clicking", zhHans: "悬停已开启：手指只移动指针，不会点击")
        case .scroll: PlayportText.choose("Scroll is on: drag to scroll", zhHans: "滚动模式已开启，拖动即可滚动")
        case .trackpad: nil
        }
    }
}
