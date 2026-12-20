import Foundation
import Testing
@testable import Swarm

@MainActor
@Suite(.serialized)
struct TerminalAppearanceTests {
    @Test func sessionOverrideBeatsGlobalTerminalAppearance() {
        let savedGlobal = UserDefaults.standard.object(forKey: DefaultsKey.terminalAppearance)
        let savedSessions = UserDefaults.standard.object(forKey: DefaultsKey.terminalSessionAppearances)
        defer {
            UserDefaults.standard.set(savedGlobal, forKey: DefaultsKey.terminalAppearance)
            UserDefaults.standard.set(savedSessions, forKey: DefaultsKey.terminalSessionAppearances)
        }
        UserDefaults.standard.removeObject(forKey: DefaultsKey.terminalAppearance)
        UserDefaults.standard.removeObject(forKey: DefaultsKey.terminalSessionAppearances)

        let prefs = Preferences()
        #expect(prefs.terminalAppearance == .matchApp)
        #expect(prefs.effectiveTerminalAppearance(for: "mini:work") == .matchApp)

        prefs.terminalAppearance = .dark
        #expect(prefs.effectiveTerminalAppearance(for: "mini:work") == .dark)
        #expect(prefs.effectiveTerminalAppearance(for: "mini:docs") == .dark)

        prefs.setTerminalAppearance(.light, for: "mini:work")
        #expect(prefs.terminalAppearanceOverride(for: "mini:work") == .light)
        #expect(prefs.effectiveTerminalAppearance(for: "mini:work") == .light)
        #expect(prefs.effectiveTerminalAppearance(for: "mini:docs") == .dark)

        // Setting back to default removes the per-session entry and falls back to the global setting.
        prefs.setTerminalAppearance(.matchApp, for: "mini:work")
        #expect(prefs.sessionTerminalAppearances["mini:work"] == nil)
        #expect(prefs.effectiveTerminalAppearance(for: "mini:work") == .dark)
    }

    @Test func terminalAppearancePersistsAcrossReload() {
        let savedGlobal = UserDefaults.standard.object(forKey: DefaultsKey.terminalAppearance)
        let savedSessions = UserDefaults.standard.object(forKey: DefaultsKey.terminalSessionAppearances)
        defer {
            UserDefaults.standard.set(savedGlobal, forKey: DefaultsKey.terminalAppearance)
            UserDefaults.standard.set(savedSessions, forKey: DefaultsKey.terminalSessionAppearances)
        }
        UserDefaults.standard.removeObject(forKey: DefaultsKey.terminalAppearance)
        UserDefaults.standard.removeObject(forKey: DefaultsKey.terminalSessionAppearances)

        let first = Preferences()
        first.terminalAppearance = .light
        first.setTerminalAppearance(.dark, for: "mini:kernels")

        let reloaded = Preferences()
        #expect(reloaded.terminalAppearance == .light)
        #expect(reloaded.terminalAppearanceOverride(for: "mini:kernels") == .dark)
        #expect(reloaded.effectiveTerminalAppearance(for: "mini:kernels") == .dark)
        #expect(reloaded.effectiveTerminalAppearance(for: "mini:other") == .light)
    }
}
