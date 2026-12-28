// SPDX-License-Identifier: GPL-3.0-or-later
// Playport's app (docs/ARCHITECTURE.md): the product UI (UI/AppShell.swift).
// A dev build can also be driven through that UI from the workstation
// (S1_MODE=ui, Dev/UIDriver.swift); a release build cannot (decisions 0009, 0012).

import PlayportKit
import Foundation
import SwiftUI
import UIKit

@main
struct PlayportApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate

    init() {
        // Both fix the container's Documents before anything can move HOME.
        _ = WineHostRuntime.documents
        AppLog.start()
        #if !PLAYPORT_RELEASE
        // A driven run that restarted Playport goes on in this process (its
        // environment, before anything reads it), then settings an earlier
        // driver session changed go back before anything reads them.
        DriverContinuation.adoptAtStart()
        DriverUndo.restoreAtStart()
        // A text bar secret a run pushed and never got to read goes, unread (Dev/TextBarDriver.swift).
        TextBarDriver.clearAtStart()
        #endif
        // A restart after a game (AppRestart): why that game did not end cleanly, once.
        TitleLaunch.shared.message = AppRestart.noteLaunch()
        #if !PLAYPORT_RELEASE
        MetalHUD.loadAtStart()
        GPUCapture.loadAtStart()
        MetalValidation.loadAtStart()
        RuntimeCounters.loadAtStart()
        #endif
        MemoryLimit.logAtStart()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

struct RootView: View {
    @ObservedObject private var launch = TitleLaunch.shared
    @ObservedObject private var menu = InGameMenu.shared
    @ObservedObject private var textBar = GameTextBar.shared
    @ObservedObject private var web = GameWebSheet.shared
    @ObservedObject private var restart = AppRestart.shared
    @ObservedObject private var setup = JitSetup.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The page has dived away after Play (0.7 s): the shell leaves the hierarchy.
    @State private var pageGone = false

    var body: some View {
        ZStack {
            if launch.running {
                // A title started from the library: the whole screen is the guest's swap chain (HostIO.swift).
                GameSurface().ignoresSafeArea()
                    // Under the launch screen, covered black; on the first frame it fades in at its
                    // own size as the launch screen flies off (UI/LaunchTransition.swift). A cover,
                    // not the Metal layer's own opacity: the game presents into it all along.
                    .overlay { Color.black.opacity(launch.showsSheet ? 1 : 0).ignoresSafeArea().allowsHitTesting(false) }
                    .animation(LaunchMotion.gameIn, value: launch.showsSheet)
                    // The launch screen covers it until the game is up (UI/LaunchViews.swift): the
                    // game's art as its page showed it, which only fades on the first frame, and
                    // the name, bar and step over it, which fly off towards the player.
                    .overlay {
                        ZStack {
                            if launch.showsSheet {
                                LaunchBackdrop(art: launch.art, title: launch.title)
                                    .transition(.opacity.animation(LaunchMotion.backdropOut))
                                LaunchScreen().transition(LaunchMotion.dive(scale: 1.3, blur: 10, reduceMotion: reduceMotion))
                            }
                        }
                        .animation(LaunchMotion.sheetOut, value: launch.showsSheet)
                    }
                    // The text bar over the running game, above the iOS keyboard (UI/TextBarView.swift).
                    .overlay { if textBar.isOpen { TextBarView() } }
                    // Playport's menu over the paused game, on a long press of Home (UI/InGameMenuView.swift).
                    .overlay { if menu.isOpen || menu.quitting { InGameMenuView() } }
                    // A web page the game opened, over the running game (UI/GameWebSheet.swift).
                    .overlay { if web.isUp { GameWebSheetView() } }
                    #if !PLAYPORT_RELEASE
                    // An Xbox game's save conflict, asked by its runtime (Dev/XboxCloudSaves.swift).
                    .overlay { XboxSaveConflictView() }
                    #endif
                    .statusBarHidden().persistentSystemOverlays(.hidden)
                    // A swipe from the top or bottom edge reaches the game and its on-screen controls
                    // first; a second swipe opens Control Centre or goes Home. SwiftUI sets the hosting
                    // controller's preferredScreenEdgesDeferringSystemGestures and asks for an update
                    // as the game starts and stops.
                    .defersSystemGestures(on: .vertical)
                    .transition(.identity)
            } else if restart.restarting {
                // After a game, until the phone replaces this process (AppRestart): black
                // as the game left the screen, with nothing to read (decision 0034).
                Color.black.ignoresSafeArea().statusBarHidden().persistentSystemOverlays(.hidden)
                    .transition(.identity)
            }
            if !restart.restarting && (!launch.running || !pageGone) {
                // On Play the page dives away over the launch screen, live (it drops its art and
                // background at once), then goes (UI/LaunchTransition.swift).
                AppShell()
                    .environment(\.launchingFromPage, launch.running)
                    .animation(LaunchMotion.pageOut) { page in
                        page.modifier(launch.running
                                      ? (reduceMotion ? DiveEffect(scale: 1, blur: 0, opacity: 0) : DiveEffect(scale: 1.12, blur: 6, opacity: 0))
                                      : DiveEffect(scale: 1, blur: 0, opacity: 1))
                    }
                    .allowsHitTesting(!launch.running)
                    .zIndex(1)
                    .transition(.identity)
            }
            if let next = restart.continuing, !launch.running {
                // Across the restart after a title's prerequisites, until its game's launch
                // screen (decision 0084): the game's name, not black.
                PlayContinuingScreen(next: next)
                    .statusBarHidden().persistentSystemOverlays(.hidden)
                    .zIndex(2)
                    .transition(.identity)
            }
        }
        .onChange(of: launch.running) { _, running in
            pageGone = false
            guard running else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(LaunchMotion.pageSeconds + 0.05))
                if launch.running { pageGone = true }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .sheet(isPresented: Binding(get: { setup.presented }, set: { if !$0 && setup.phase != .ready && setup.phase != .cancelled { setup.cancel() } }),
               onDismiss: { setup.dismissed() }) { JitSetupSheet() }
        .onChange(of: scenePhase) { _, phase in
            #if !PLAYPORT_RELEASE
            // AppShell is removed during play; the root must revoke driver input too.
            UIDriver.sceneChanged(active: phase == .active)
            #endif
            if phase == .active {
                restart.sceneBecameActive()
                setup.sceneBecameActive()
            }
            // Back from LocalDevVPN after Playport turned it on (LocalDevVPN.swift).
            LocalDevVPN.scenePhaseChanged(phase)
        }
        // `playport://` only brings Playport back to the front (LocalDevVPN's
        // return); what a URL carries does nothing (decision 0012).
        .onOpenURL { _ in }
        // Why a launch did not end cleanly (here, or in the process before a restart),
        // or why Playport could not restart itself (UI/LaunchViews.swift, LaunchMessage).
        // A step that failed shows on the launch failure screen instead (PadModal).
        .alert(item: Binding(get: { launch.message?.step == nil ? launch.message : nil }, set: { launch.message = $0 })) { m in
            Alert(title: Text(m.title), message: Text(m.text), dismissButton: .default(Text(PlayportText.choose("OK", zhHans: "确定"))))
        }
    }
}

/// The whole app is landscape, a title (TitleScreen.swift) and the gamepad UI
/// alike (UI/AppShell.swift), whichever way the phone is held; except while a
/// store's sign-in page is up (UI/GOGAccount.swift), when portrait is allowed
/// too: a password manager's AutoFill sheet draws only grey in a landscape-only app.
final class AppDelegate: NSObject, UIApplicationDelegate {
    @MainActor static var allowsPortrait = false {
        didSet {
            guard allowsPortrait != oldValue else { return }
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                for w in scene.windows { w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
                if !allowsPortrait { scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { _ in } }
            }
        }
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated { Self.allowsPortrait } ? .allButUpsideDown : .landscape
    }
}
