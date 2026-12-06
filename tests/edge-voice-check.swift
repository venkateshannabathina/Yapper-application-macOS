import CryptoKit
import Foundation

// Offline checks of Yapper's Edge voice code. With EDGE_LIVE=1 it also asks Microsoft's
// service for real audio (a fixed test sentence) and checks every curated voice still exists.

@main struct EdgeVoiceCheck {
    static func main() async {
        // The SHA-256 rounds, run from the standard start, must match CryptoKit exactly.
        for message in ["", "abc", String(repeating: "Yapper ", count: 200)] {
            let bytes = [UInt8](message.utf8)
            var padded = bytes + [0x80]
            padded += [UInt8](repeating: 0, count: ((55 - bytes.count) % 64 + 64) % 64)
            padded += (0..<8).reversed().map { UInt8(truncatingIfNeeded: UInt64(bytes.count * 8) >> (8 * UInt64($0))) }
            let ours = EdgeToken.blocks(padded, from: EdgeToken.initial)
                .flatMap { w in (0..<4).reversed().map { UInt8(truncatingIfNeeded: w >> (8 * UInt32($0))) } }
            assert(ours == Array(SHA256.hash(data: bytes)), "SHA-256 rounds differ for \(bytes.count) bytes")
        }
        print("PASS Edge token: SHA-256 rounds match CryptoKit")

        // Same 5-minute window, same token; the next window, a different one.
        let start = 1_796_558_400.0   // a multiple of 300 s in Windows time
        let token = EdgeToken.value(unixTime: start + 12)
        assert(token.range(of: #"^[0-9A-F]{16}-[0-9A-F]{64}$"#, options: .regularExpression) != nil, token)
        assert(token == EdgeToken.value(unixTime: start + 299.9))
        assert(token != EdgeToken.value(unixTime: start + 300))
        print("PASS Edge token: <CS64>-<SHA-256> format, one value per 5-minute window")

        assert(EdgeVoice.longName("en-US-AvaMultilingualNeural") == "Microsoft Server Speech Text to Speech Voice (en-US, AvaMultilingualNeural)")
        assert(EdgeVoice.path(of: "X-RequestId:1\r\nPath:turn.end\r\n\r\n{}") == "turn.end")
        let header = Array("X-RequestId:1\r\nContent-Type:audio/mpeg\r\nPath:audio\r\n".utf8)
        let frame = Data([0, UInt8(header.count)] + header + [0xFF, 0xF3, 0x01])
        assert(EdgeVoice.audioPayload(frame) == Data([0xFF, 0xF3, 0x01]))
        let meta = Array("Path:audio.metadata\r\n".utf8)
        assert(EdgeVoice.audioPayload(Data([0, UInt8(meta.count)] + meta + [1, 2])).isEmpty)
        assert(EdgeVoice.audioPayload(Data([0x01])).isEmpty)
        let plain = EdgeVoice.ssmlMessage("Hi", voice: "en-US-AvaNeural")
        assert(plain.contains("<prosody pitch='+0Hz' rate='+0%' volume='+0%'>Hi</prosody>"))
        let tuned = EdgeVoice.ssmlMessage("Hi", voice: "en-US-AvaNeural", prosody: .init(rate: 40, pitch: -15))
        assert(tuned.contains("<prosody pitch='-15Hz' rate='+40%' volume='+0%'>Hi</prosody>"), tuned)
        assert(EdgeVoice.Prosody(rate: -50, pitch: 50).rateValue == "-50%" && EdgeVoice.Prosody(rate: -50, pitch: 50).pitchValue == "+50Hz")
        print("PASS Edge messages: voice name, rate and pitch, turn.end, audio frames")

        assert(EdgeVoice.pieces(of: "Fix <login> & ship\u{0}it") == ["Fix &lt;login&gt; &amp; ship it"])
        assert(EdgeVoice.pieces(of: "  \n ").isEmpty)
        let long = (0..<3000).map { "w\($0)" }.joined(separator: " ")
        let pieces = EdgeVoice.pieces(of: long)
        assert(pieces.count > 1 && pieces.allSatisfy { $0.utf8.count <= 4096 })
        assert(pieces.joined(separator: " ") == long)
        let blob = EdgeVoice.pieces(of: String(repeating: "&", count: 3000), limit: 100)
        assert(blob.allSatisfy { $0.utf8.count <= 100 && !$0.hasSuffix("&") && !$0.hasSuffix("&amp") })
        assert(blob.joined() == String(repeating: "&amp;", count: 3000))
        print("PASS Edge text: escaped, cleaned, split under 4096 bytes at words and never inside an entity")

        guard ProcessInfo.processInfo.environment["EDGE_LIVE"] == "1" else { return }
        do {
            let started = Date()
            let audio = try await EdgeVoice.synthesize("Hello from Yapper. This is a voice test.", voice: EdgeVoice.automatic.id)
            let bytes = [UInt8](audio.prefix(3))
            let mp3 = bytes.starts(with: Array("ID3".utf8)) || (bytes[0] == 0xFF && bytes[1] & 0xE0 == 0xE0)
            assert(audio.count > 4000 && mp3, "not MP3 audio: \(audio.count) bytes")
            if let out = ProcessInfo.processInfo.environment["EDGE_OUT"] { try audio.write(to: URL(fileURLWithPath: out)) }
            print(String(format: "PASS Edge live: %d bytes of MP3 in %.1f s", audio.count, Date().timeIntervalSince(started)))
        } catch {
            print("FAIL Edge live: \(error)"); exit(1)
        }

        // Rate reaches the voice: +60% reads the same sentence in clearly less audio (the MP3 is
        // constant-bitrate, so bytes track duration).
        do {
            let sentence = "Claude fixed the login bug. Two files changed, and all the tests pass."
            let normal = try await EdgeVoice.synthesize(sentence, voice: EdgeVoice.automatic.id)
            let fast = try await EdgeVoice.synthesize(sentence, voice: EdgeVoice.automatic.id, prosody: .init(rate: 60, pitch: 10))
            assert(Double(fast.count) < Double(normal.count) * 0.8, "fast \(fast.count) vs normal \(normal.count)")
            print("PASS Edge live: rate +60% gives \(fast.count) bytes vs \(normal.count) at normal speed")
        } catch {
            print("FAIL Edge prosody: \(error)"); exit(1)
        }

        // A Mac clock two hours off: Edge refuses the token, Yapper takes the time from the
        // server's reply and succeeds on the retry.
        EdgeVoice.Clock.adjust(by: -7200)
        do {
            let audio = try await EdgeVoice.synthesize("Clock test.", voice: "en-IN-PrabhatNeural")
            assert(abs(EdgeVoice.Clock.now() - Date().timeIntervalSince1970) < 120, "clock not corrected")
            print("PASS Edge live: recovered from a 2-hour clock error (\(audio.count) bytes)")
        } catch {
            print("FAIL Edge clock recovery: \(error)"); exit(1)
        }

        // Every curated voice is still offered.
        var parts = URLComponents(string: "https://speech.platform.bing.com/consumer/speech/synthesize/readaloud/voices/list")!
        parts.queryItems = [URLQueryItem(name: "trustedclienttoken", value: EdgeVoice.trustedClientToken),
                            URLQueryItem(name: "Sec-MS-GEC", value: EdgeToken.value(unixTime: EdgeVoice.Clock.now())),
                            URLQueryItem(name: "Sec-MS-GEC-Version", value: "2-\(EdgeVoice.chromiumVersion)")]
        var request = URLRequest(url: parts.url!)
        request.setValue(EdgeVoice.request().value(forHTTPHeaderField: "User-Agent"), forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
            let offered = Set(list.compactMap { $0["ShortName"] as? String })
            let missing = EdgeVoice.voices.map(\.id).filter { !offered.contains($0) }
            assert(missing.isEmpty, "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0); not offered: \(missing)")
            print("PASS Edge live: all \(EdgeVoice.voices.count) curated voices offered (of \(offered.count))")
        } catch {
            print("FAIL Edge voice list: \(error)"); exit(1)
        }
    }
}
