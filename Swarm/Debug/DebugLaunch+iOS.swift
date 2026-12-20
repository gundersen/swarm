import Foundation
import UIKit

#if DEBUG && targetEnvironment(simulator)
/// Simulator-only launch shortcuts for screenshots, driven by `DebugFlag`.
enum DebugLaunch {
    @MainActor static func apply(to model: AppModel) {
        if DebugFlag.landscape.isSet {
            Task {
                try? await Task.sleep(for: .seconds(1))
                // The Simulator has no command to rotate, and iPadOS ignores a polite request
                // from a full-screen app, so the screenshots set the device orientation itself.
                UIDevice.current.setValue(UIInterfaceOrientation.landscapeRight.rawValue, forKey: "orientation")
                for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
                    scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                }
            }
        }
        if DebugFlag.settings.isSet {
            Task { try? await Task.sleep(for: .seconds(2)); model.showSettings = true }
        }
        if DebugFlag.newSession.isSet {
            Task { try? await Task.sleep(for: .seconds(2)); model.showNewSession = true }
        }
        if let name = DebugFlag.screen.value {
            Task {
                try? await Task.sleep(for: .seconds(2))
                model.screenHost = model.hosts.host(named: name)
            }
        }
        if DebugFlag.listOpen.isSet && !DebugFlag.open.isSet {
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                model.selectedID = nil
                model.isSessionDrawerOpen = true
            }
        }
        if let id = DebugFlag.open.value {
            Task {
                for _ in 0..<160 where model.session(id: id) == nil {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                if DebugFlag.forceConversation.isSet { model.chosenModes[id] = .conversation }
                model.selectedID = id
                if DebugFlag.hideKeyboard.isSet {
                    try? await Task.sleep(for: .seconds(2))
                    _ = model.terminals.existing(id)?.view.resignFirstResponder()
                }
                if DebugFlag.sidebarHidden.isSet { model.keyWindow?.columns = .detailOnly }
                if let text = DebugFlag.demoSend.value, let s = model.session(id: id) {
                    try? await Task.sleep(for: .seconds(4))
                    await model.existingConversation(for: s)?.demoSend(text)
                }
                if let text = DebugFlag.demoArrive.value, let s = model.session(id: id) {
                    try? await Task.sleep(for: .seconds(5))
                    await model.existingConversation(for: s)?.demoSend(text, sent: false)
                }
                if DebugFlag.sessionInfo.isSet {
                    try? await Task.sleep(for: .seconds(3))
                    model.keyWindow?.sessionInfo = id
                }
                if DebugFlag.agentSheet.isSet, let s = model.session(id: id) {
                    try? await Task.sleep(for: .seconds(3))
                    model.existingConversation(for: s)?.sheet = .settings
                }
                if let name = DebugFlag.screenPanel.value, let host = model.hosts.host(named: name) {
                    try? await Task.sleep(for: .seconds(2))
                    model.screenInPanel[id] = host
                }
                if let start = DebugFlag.files.value {
                    try? await Task.sleep(for: .seconds(3))
                    model.files.browseFiles(for: id, from: start)
                    if DebugFlag.filesClose.isSet {
                        try? await Task.sleep(for: .seconds(3))
                        model.files.closeFilesPanel(for: id)
                    }
                }
                if let times = DebugFlag.toggleSidebar.value.flatMap(Int.init) {
                    try? await Task.sleep(for: .seconds(3))
                    for n in 0..<times {
                        let start = Date.now
                        guard let window = model.keyWindow else { break }
                        window.columns = window.columns == .detailOnly ? .all : .detailOnly
                        window.isSessionDrawerOpen.toggle()
                        await Task.yield()
                        NSLog("SWARMDEBUG toggle %d columns=%@ took %.0f ms", n, String(describing: window.columns), Date.now.timeIntervalSince(start) * 1000)
                        try? await Task.sleep(for: .milliseconds(1500))
                    }
                    NSLog("SWARMDEBUG toggles done")
                }
                if DebugFlag.listOpen.isSet {
                    try? await Task.sleep(for: .seconds(2))
                    model.isSessionDrawerOpen = true
                }
                if let file = DebugFlag.openFile.value, let s = model.session(id: id), let host = model.hosts.host(named: s.host) {
                    try? await Task.sleep(for: .seconds(1))
                    model.files.open(file: file, for: id, host: host)
                }
            }
        }
    }
}
#endif
