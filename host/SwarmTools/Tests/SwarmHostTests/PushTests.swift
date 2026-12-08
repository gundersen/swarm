import CryptoKit
import Foundation
import Testing
@testable import SwarmHost

struct PushTests {
    static let token = String(repeating: "ab", count: 32)

    static func phone(_ extra: String = "") -> Phone {
        Phone.parse(token: token, text: "ENV=sandbox\nTOPIC=com.example.swarm\nHOST=mini\nNEEDS=1\nDONE=quiet\nSOUND=1\nQUIET=1\n" + extra)!
    }

    static let session = PushSession(name: "api", key: "/api", socket: "")

    @Test func phoneFiles() throws {
        let phone = Self.phone("S\toff\t/web\nS\teverything\treachy/bot\n")
        #expect(phone.host == "mini" && phone.env == "sandbox" && phone.topic == "com.example.swarm")
        #expect(phone.rules == ["/web": "off", "reachy/bot": "everything"])
        #expect(Phone.parse(token: "nothex", text: "ENV=sandbox\nTOPIC=t\nHOST=h") == nil)
        #expect(Phone.parse(token: Self.token, text: "ENV=staging\nTOPIC=t\nHOST=h") == nil)
        #expect(Phone.parse(token: Self.token, text: "ENV=sandbox\nHOST=h") == nil)
        #expect(Pairs.parse("  KEY_ID = \"ABC\" \nlower=x\nRELAY=box") == ["KEY_ID": "ABC", "RELAY": "box"])
    }

    @Test func settingsAndRules() {
        let phone = Self.phone("S\toff\t/off\nS\tneedsYou\t/needs\nS\teverything\t/all\n")
        #expect(phone.wants(.needs, Self.session))
        #expect(phone.wants(.done, Self.session))
        #expect(!phone.wants(.needs, PushSession(name: "off", key: "/off", socket: "")))
        #expect(phone.wants(.needs, PushSession(name: "n", key: "/needs", socket: "")))
        #expect(!phone.wants(.done, PushSession(name: "n", key: "/needs", socket: "")))
        #expect(phone.wants(.done, PushSession(name: "a", key: "/all", socket: "")))
        var typing = Self.session
        typing.typing = true
        #expect(!phone.wants(.needs, typing))
        let noDone = Phone.parse(token: Self.token, text: "ENV=sandbox\nTOPIC=t\nHOST=h\nDONE=off\nQUIET=0")!
        #expect(!noDone.wants(.done, Self.session))
        #expect(noDone.wants(.needs, typing))
    }

    @Test func focusRule() {
        let looking = Self.phone("FOCUS=1000 /api\n")
        #expect(looking.focus?.key == "/api" && looking.focus?.at == 1000)
        #expect(looking.isLooking(at: Self.session, now: 1010))
        #expect(!looking.isLooking(at: Self.session, now: 1000 + Phone.focusWindow))
        #expect(!looking.isLooking(at: PushSession(name: "web", key: "/web", socket: ""), now: 1010))
        #expect(!looking.isLooking(at: .none("Swarm"), now: 1010))
        // A focus from the future is a clock gone wrong, not a phone looking.
        #expect(!looking.isLooking(at: Self.session, now: 900))
        #expect(!Self.phone().isLooking(at: Self.session, now: 1010))
        #expect(Self.phone("FOCUS=\n").focus == nil)
        // A session name with spaces stays whole.
        let spaced = Self.phone("FOCUS=1000 /my api\n")
        #expect(spaced.isLooking(at: PushSession(name: "my api", key: "/my api", socket: ""), now: 1001))
    }

    @Test func payloadForNeedsYou() throws {
        let push = OutgoingPush.make(for: Self.phone(), session: Self.session, kind: .needs, title: "api", body: "Allow?", sound: true)
        #expect(String(decoding: push.payload, as: UTF8.self) ==
                #"{"aps":{"alert":{"body":"Allow?","title":"api"},"interruption-level":"active","relevance-score":1,"sound":"default","thread-id":"mini//api"},"session":"mini//api"}"#)
        #expect(push.collapse == "needs-mini//api")
        #expect(push.env == "sandbox" && push.topic == "com.example.swarm" && push.token == Self.token)
    }

    @Test func finishedComesQuietlyAndSilent() throws {
        let push = OutgoingPush.make(for: Self.phone(), session: Self.session, kind: .done, title: "api", body: "Done", sound: true)
        let json = try #require(JSONSerialization.jsonObject(with: push.payload) as? [String: Any])
        let aps = try #require(json["aps"] as? [String: Any])
        #expect(aps["interruption-level"] as? String == "passive")
        #expect(aps["sound"] == nil)
        #expect(aps["relevance-score"] as? Double == 0.4)
        let banner = Phone.parse(token: Self.token, text: "ENV=sandbox\nTOPIC=t\nHOST=h\nDONE=banner\nSOUND=0")!
        let loud = OutgoingPush.make(for: banner, session: Self.session, kind: .done, title: "api", body: "Done", sound: true)
        let loudAps = try #require((JSONSerialization.jsonObject(with: loud.payload) as? [String: Any])?["aps"] as? [String: Any])
        #expect(loudAps["interruption-level"] as? String == "active")
        #expect(loudAps["sound"] == nil)
    }

    @Test func noSessionNoThread() throws {
        let push = OutgoingPush.make(for: Self.phone(), session: .none("Swarm"), kind: .needs, title: "Swarm", body: "Test", sound: false)
        let json = try #require(JSONSerialization.jsonObject(with: push.payload) as? [String: Any])
        #expect(json["session"] == nil)
        #expect((json["aps"] as? [String: Any])?["thread-id"] == nil)
        #expect(push.collapse == "")
    }

    @Test func collapseIDs() {
        #expect(OutgoingPush.collapseID("needs-mini//api") == "needs-mini//api")
        #expect(OutgoingPush.collapseID("needs-mini//my api") == "")
        #expect(OutgoingPush.collapseID("needs-") == "")
        #expect(OutgoingPush.collapseID("other") == "")
        #expect(OutgoingPush.collapseID("needs-" + String(repeating: "a", count: 59)) == "")
        #expect(OutgoingPush.collapseID("needs-" + String(repeating: "a", count: 58)).count == 64)
    }

    @Test func relayLines() throws {
        let push = OutgoingPush.make(for: Self.phone(), session: Self.session, kind: .needs, title: "api", body: "x\ty", sound: true)
        let line = push.relayLine
        #expect(line.split(separator: "\t").count == 6)
        #expect(OutgoingPush.fromRelayLine(line) == push)
        #expect(OutgoingPush.fromRelayLine("bad\tsandbox\tt\t-\tAAAA") == nil)
        let answers = OutgoingPush.relayResults("Welcome!\n\(Self.token) ok\nmotd \(String(repeating: "cd", count: 32)) fail:BadTopic\n")
        #expect(answers == [Self.token: "ok", String(repeating: "cd", count: 32): "fail:BadTopic"])
    }

    @Test func text() {
        #expect(PushText.oneLine("  a \n b\tc ", limit: 500) == "a b c")
        #expect(PushText.oneLine(String(repeating: "x", count: 600), limit: 500).count == 500)
        let transcript = """
        {"type":"user","message":{"content":"hi"}}
        {"type":"assistant","message":{"content":[{"type":"text","text":"**First** reply"}]}}
        {"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash"}]}}
        {"type":"assistant","message":{"content":[{"type":"text","text":"## Done:\\n all `tests` pass"}]}}
        """
        #expect(PushText.lastReply(transcriptTail: Data(transcript.utf8)) == "Done: all tests pass")
        #expect(PushText.lastReply(transcriptTail: Data("{\"type\":\"user\"}".utf8)) == nil)
    }

    /// A push names the entry it's about: Claude's last words for a reply, its last step for a question.
    @Test func messageIsTheEntryThePushIsAbout() throws {
        let transcript = """
        {"type":"user","uuid":"u1","message":{"content":"hi"}}
        {"type":"assistant","uuid":"a1","message":{"content":[{"type":"text","text":"Reply"}]}}
        {"type":"assistant","uuid":"a2","message":{"content":[{"type":"tool_use","name":"AskUserQuestion"}]}}
        """
        #expect(PushText.lastEntry(transcriptTail: Data(transcript.utf8), withText: true) == "a1")
        #expect(PushText.lastEntry(transcriptTail: Data(transcript.utf8), withText: false) == "a2")
        let push = OutgoingPush.make(for: Self.phone(), session: Self.session, kind: .done, title: "api", body: "Reply", sound: true, message: "a1")
        let payload = try #require(JSONSerialization.jsonObject(with: push.payload) as? [String: Any])
        #expect(payload["message"] as? String == "a1")
    }

    /// Signed with a key made for the test, then checked with its public half.
    @Test func providerTokenIsES256() throws {
        let key = P256.Signing.PrivateKey()
        let jwt = try ProviderToken.make(keyPEM: key.pemRepresentation, keyID: "ABC123DEFG", teamID: "XYZ987TEAM", issuedAt: 1_700_000_000)
        let parts = jwt.split(separator: ".").map(String.init)
        #expect(parts.count == 3)
        func decode(_ s: String) -> Data {
            var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while b.count % 4 != 0 { b += "=" }
            return Data(base64Encoded: b)!
        }
        #expect(String(decoding: decode(parts[0]), as: UTF8.self) == #"{"alg":"ES256","kid":"ABC123DEFG"}"#)
        #expect(String(decoding: decode(parts[1]), as: UTF8.self) == #"{"iat":1700000000,"iss":"XYZ987TEAM"}"#)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: decode(parts[2]))
        #expect(key.publicKey.isValidSignature(signature, for: Data("\(parts[0]).\(parts[1])".utf8)))
        #expect(!jwt.contains("=") && !jwt.contains("+") && !jwt.contains("/"))
        #expect(throws: ProviderToken.Failure.self) { try ProviderToken.make(keyPEM: "not a key", keyID: "k", teamID: "t", issuedAt: 0) }
    }

    @Test func cachedTokenLastsFortyMinutes() {
        #expect(ProviderToken.cached("1000 abc.def.ghi\n", now: 1000 + 2399) == "abc.def.ghi")
        #expect(ProviderToken.cached("1000 abc.def.ghi\n", now: 1000 + 2400) == nil)
        #expect(ProviderToken.cached("garbage", now: 1000) == nil)
    }

    @Test func aLiveActivityPhoneIsWoken() throws {
        let live = Self.phone("LIVE=1\n")
        #expect(live.isLive && !Self.phone().isLive)
        let wake = OutgoingPush.wake(for: live)
        #expect(wake.isBackground && wake.collapse.isEmpty)
        let aps = try #require((try JSONSerialization.jsonObject(with: wake.payload) as? [String: Any])?["aps"] as? [String: Any])
        #expect(aps.count == 1 && aps["content-available"] as? Int == 1)
        let alert = OutgoingPush.make(for: live, session: Self.session, kind: .done, title: "api", body: "Done.", sound: false)
        let alertAps = try #require((try JSONSerialization.jsonObject(with: alert.payload) as? [String: Any])?["aps"] as? [String: Any])
        #expect(alertAps["content-available"] as? Int == 1)
        #expect(alert.wakesApp && wake.wakesApp)
        let plain = OutgoingPush.make(for: Self.phone(), session: Self.session, kind: .done, title: "api", body: "Done.", sound: false)
        #expect(!String(decoding: plain.payload, as: UTF8.self).contains("content-available") && !plain.wakesApp)
    }

    @Test func theRelayKeepsThePushType() {
        let wake = OutgoingPush.wake(for: Self.phone("LIVE=1\n"))
        #expect(OutgoingPush.fromRelayLine(wake.relayLine) == wake)
        let old = wake.relayLine.split(separator: "\t").prefix(5).joined(separator: "\t")
        #expect(OutgoingPush.fromRelayLine(old)?.type == "alert")
    }
}
