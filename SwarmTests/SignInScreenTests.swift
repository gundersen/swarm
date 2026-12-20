import Foundation
import Testing
@testable import Swarm

/// Claude Code's /login screen at 100 columns, as tmux shows it: the link broken over five lines.
struct SignInScreenTests {
    static let url = "https://claude.com/cai/oauth/authorize?code=true&client_id=9d1c250a-e61b-44d9-88ed-5944d1962f5e&response_type=code"
        + "&redirect_uri=https%3A%2F%2Fplatform.claude.com%2Foauth%2Fcode%2Fcallback&scope=org%3Acreate_api_key+user%3Aprofile"
        + "+user%3Ainference+user%3Asessions%3Aclaude_code+user%3Amcp_servers+user%3Afile_upload&code_challenge=abcdefghijklmnop"
        + "qrstuvwxyz0123456789ABCDEFG&code_challenge_method=S256&state=STATE0123456789"

    static var screen: [String] {
        var rows = [String(repeating: "▔", count: 100), "   Login", "   Browser didn't open? Use the url below to sign in (c to copy)"]
        var rest = Substring(url)
        while !rest.isEmpty {
            rows.append(String(rest.prefix(100)))
            rest = rest.dropFirst(100)
        }
        return rows + ["   Paste code here if prompted >", "   Esc to cancel"]
    }

    @Test func claudesWrappedLinkComesBackWhole() throws {
        #expect(Self.screen.count > 6)
        let signIn = try #require(ClaudeScreen.signIn(in: Self.screen))
        #expect(signIn.url?.absoluteString == Self.url)
        #expect(signIn.asksForCode)
    }

    /// Claude Code's newer wording, "the URL", with the code box under the prompt.
    @Test func theNewerScreenStillAsksForTheCode() throws {
        let link = "https://claude.ai/oauth/authorize?code=true&state=STATE0123456789"
        let lines = [String(repeating: "▔", count: 100), "   Login", "",
                     "   Browser didn't open? Use the URL below to sign in (c to copy)", "", link, "",
                     "   Hold Shift (Option in iTerm2, Fn in Terminal.app) while selecting to use your", "   terminal's native copy", "",
                     "   Paste code here if prompted", "  ╭" + String(repeating: "─", count: 94) + "╮",
                     "  │ ▯" + String(repeating: " ", count: 92) + "│", "  ╰" + String(repeating: "─", count: 94) + "╯", "", "   Esc to cancel"]
        let signIn = try #require(ClaudeScreen.signIn(in: lines))
        #expect(signIn.url?.absoluteString == link)
        #expect(signIn.asksForCode)
    }

    @Test func aShortLinkKeepsTheCodeBelowItApart() {
        let lines = [String(repeating: "─", count: 80), "  Enter this one-time code", "  https://auth.openai.com/codex/device", "  ABCD-EFGHI"]
        let signIn = ScreenText.signIn(in: lines, marker: "Enter this one-time code", message: "Sign in to Codex")
        #expect(signIn?.url?.absoluteString == "https://auth.openai.com/codex/device")
        #expect(signIn?.code == "ABCD-EFGHI")
    }

    @Test func claudeLimitAndAPIErrorsSurfaceAsNotice() {
        let claude = ClaudePlugin()
        let rule = String(repeating: "─", count: 80)
        let limit = ["❯ fix the bug", "  ⎿  You've hit your limit · resets 5pm (UTC)", rule, "❯", rule]
        #expect(claude.read(screen: limit).notice == "You've hit your limit · resets 5pm (UTC)")

        let apiError = ["❯ fix the bug", "  ⎿  API Error: 529 Overloaded. Please try", "     again shortly.", rule, "❯", rule]
        #expect(claude.read(screen: apiError).notice == "API Error: 529 Overloaded. Please try again shortly.")

        let toolResult = ["⏺ Read(App.swift)", "  ⎿  Read 42 lines", rule, "❯", rule]
        #expect(claude.read(screen: toolResult).notice == nil)

        let expired = ["❯ fix the bug", "  ⎿  OAuth token has expired. Please run /login.", rule, "❯", rule]
        let expiredScreen = claude.read(screen: expired)
        #expect(expiredScreen.signIn != nil)
        #expect(expiredScreen.notice == nil)
    }

    @Test func codexErrorLineSurfacesAsNoticeUnlessSignIn() {
        let codex = CodexPlugin()
        let limit = ["• Ran git status", "", "■ You've hit your usage limit. Try again later.", "› Ask Codex anything"]
        #expect(codex.read(screen: limit).notice == "You've hit your usage limit. Try again later.")

        let expired = ["■ Token expired, please sign in again.", "› Ask Codex anything"]
        let expiredScreen = codex.read(screen: expired)
        #expect(expiredScreen.signIn != nil)
        #expect(expiredScreen.notice == nil)
    }
}
