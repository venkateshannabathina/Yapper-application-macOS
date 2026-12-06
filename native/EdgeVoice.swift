import Foundation
import os

/// Microsoft Edge's online neural voices, the ones behind Edge's "Read aloud". Yapper sends the
/// text over Edge's WebSocket protocol and gets back MP3 audio. This is the service Edge itself
/// uses, not a published API: it needs no key, and Microsoft can change it, so callers always
/// keep an on-device voice to fall back to.
///
/// Protocol details follow the open-source edge-tts project (github.com/rany2/edge-tts).
enum EdgeVoice {
    struct Voice: Identifiable, Hashable {
        /// Edge's short name, e.g. "en-US-AvaMultilingualNeural".
        let id: String
        let name: String
        /// "US", "IN", "GB"...
        var region: String { id.split(separator: "-").dropFirst().first.map(String.init) ?? "" }
        /// "Ava · US"
        var label: String { "\(name) · \(region)" }
    }

    /// A curated set of English voices, most natural first. The multilingual US voices are
    /// Microsoft's newest and read the most like a person.
    static let voices: [Voice] = [
        Voice(id: "en-US-AvaMultilingualNeural", name: "Ava"),
        Voice(id: "en-US-AndrewMultilingualNeural", name: "Andrew"),
        Voice(id: "en-US-EmmaMultilingualNeural", name: "Emma"),
        Voice(id: "en-US-BrianMultilingualNeural", name: "Brian"),
        Voice(id: "en-US-JennyNeural", name: "Jenny"),
        Voice(id: "en-US-AriaNeural", name: "Aria"),
        Voice(id: "en-US-GuyNeural", name: "Guy"),
        Voice(id: "en-IN-NeerjaExpressiveNeural", name: "Neerja"),
        Voice(id: "en-IN-PrabhatNeural", name: "Prabhat"),
        Voice(id: "en-GB-SoniaNeural", name: "Sonia"),
        Voice(id: "en-GB-RyanNeural", name: "Ryan"),
        Voice(id: "en-AU-NatashaNeural", name: "Natasha"),
        Voice(id: "en-AU-WilliamMultilingualNeural", name: "William"),
        Voice(id: "en-CA-ClaraNeural", name: "Clara"),
    ]

    static let automatic = voices[0]
    static func voice(_ id: String) -> Voice? { voices.first { $0.id == id } }

    enum Failure: LocalizedError {
        case noAudio, rejected(Int), timedOut
        var errorDescription: String? {
            switch self {
            case .noAudio: "Edge sent no audio."
            case .rejected(let status): "Edge refused the connection (HTTP \(status))."
            case .timedOut: "Edge didn't answer in time."
            }
        }
    }

    private static let log = Logger(subsystem: "studio.yapper.local", category: "EdgeVoice")

    // MARK: Speaking

    /// How fast and how high the voice speaks, as Edge's SSML takes them.
    struct Prosody: Hashable {
        /// Percent faster (+) or slower (−) than normal.
        var rate = 0
        /// Hertz higher (+) or lower (−) than the voice's normal pitch.
        var pitch = 0

        var rateValue: String { (rate >= 0 ? "+" : "") + "\(rate)%" }
        var pitchValue: String { (pitch >= 0 ? "+" : "") + "\(pitch)Hz" }
    }

    /// `text` spoken by `voice` (an id from `voices`, or any Edge short name), as MP3 data.
    /// Long text is sent in pieces and the audio joined.
    static func synthesize(_ text: String, voice: String, prosody: Prosody = Prosody(),
                           timeout: TimeInterval = 10) async throws -> Data {
        var audio = Data()
        for piece in pieces(of: text) {
            try Task.checkCancellation()
            audio += try await synthesizePiece(piece, voice: voice, prosody: prosody, timeout: timeout, retryAfterClockFix: true)
        }
        guard !audio.isEmpty else { throw Failure.noAudio }
        return audio
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    private static func synthesizePiece(_ escaped: String, voice: String, prosody: Prosody, timeout: TimeInterval,
                                        retryAfterClockFix: Bool) async throws -> Data {
        let socket = session.webSocketTask(with: request())
        socket.resume()
        // A stalled connection must not leave the reader waiting: closing the socket ends any
        // pending receive with an error.
        let expired = OSAllocatedUnfairLock(initialState: false)
        let watchdog = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            expired.withLock { $0 = true }
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer { watchdog.cancel(); socket.cancel(with: .normalClosure, reason: nil) }

        do {
            return try await withTaskCancellationHandler {
                try await socket.send(.string(configMessage()))
                try await socket.send(.string(ssmlMessage(escaped, voice: voice, prosody: prosody)))
                var audio = Data()
                while true {
                    switch try await socket.receive() {
                    case .string(let text):
                        if path(of: text) == "turn.end" { return audio }
                    case .data(let frame):
                        audio += audioPayload(frame)
                    @unknown default:
                        break
                    }
                }
            } onCancel: {
                socket.cancel(with: .goingAway, reason: nil)
            }
        } catch {
            try Task.checkCancellation()
            let http = socket.response as? HTTPURLResponse
            // Edge's token is tied to the clock. A 403 usually means this Mac's clock is off:
            // learn the offset from the server's Date header and try once more.
            if let http, http.statusCode == 403 {
                if retryAfterClockFix, let date = http.value(forHTTPHeaderField: "Date"), let server = httpDate(date) {
                    Clock.adjust(by: server.timeIntervalSince1970 - Clock.now())
                    log.notice("Edge refused the token; retrying with the server's clock")
                    return try await synthesizePiece(escaped, voice: voice, prosody: prosody, timeout: timeout, retryAfterClockFix: false)
                }
                throw Failure.rejected(403)
            }
            if expired.withLock({ $0 }) { throw Failure.timedOut }
            throw error
        }
    }

    // MARK: Messages

    static let trustedClientToken = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
    static let chromiumVersion = "143.0.3650.75"
    private static var chromiumMajor: String { String(chromiumVersion.prefix { $0 != "." }) }

    static func request() -> URLRequest {
        var parts = URLComponents(string: "wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1")!
        parts.queryItems = [
            URLQueryItem(name: "TrustedClientToken", value: trustedClientToken),
            URLQueryItem(name: "ConnectionId", value: randomID()),
            URLQueryItem(name: "Sec-MS-GEC", value: EdgeToken.value(unixTime: Clock.now())),
            URLQueryItem(name: "Sec-MS-GEC-Version", value: "2-\(chromiumVersion)"),
        ]
        var request = URLRequest(url: parts.url!)
        request.httpShouldHandleCookies = false
        for (field, value) in [
            ("Pragma", "no-cache"),
            ("Cache-Control", "no-cache"),
            ("Origin", "chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold"),
            ("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(chromiumMajor).0.0.0 Safari/537.36 Edg/\(chromiumMajor).0.0.0"),
            ("Accept-Encoding", "gzip, deflate, br, zstd"),
            ("Accept-Language", "en-US,en;q=0.9"),
            ("Cookie", "muid=\(randomID());"),
        ] { request.setValue(value, forHTTPHeaderField: field) }
        return request
    }

    static func configMessage() -> String {
        "X-Timestamp:\(timestamp())\r\n"
            + "Content-Type:application/json; charset=utf-8\r\n"
            + "Path:speech.config\r\n\r\n"
            + #"{"context":{"synthesis":{"audio":{"metadataoptions":{"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"},"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}"#
            + "\r\n"
    }

    static func ssmlMessage(_ escaped: String, voice: String, prosody: Prosody = Prosody()) -> String {
        // The trailing Z after the timestamp is what Edge itself sends.
        "X-RequestId:\(randomID())\r\n"
            + "Content-Type:application/ssml+xml\r\n"
            + "X-Timestamp:\(timestamp())Z\r\n"
            + "Path:ssml\r\n\r\n"
            + "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='en-US'>"
            + "<voice name='\(longName(voice))'>"
            + "<prosody pitch='\(prosody.pitchValue)' rate='\(prosody.rateValue)' volume='+0%'>\(escaped)</prosody>"
            + "</voice></speak>"
    }

    /// "en-US-AvaNeural" → "Microsoft Server Speech Text to Speech Voice (en-US, AvaNeural)"
    static func longName(_ voice: String) -> String {
        let parts = voice.split(separator: "-", maxSplits: 2).map(String.init)
        guard parts.count == 3 else { return voice }
        return "Microsoft Server Speech Text to Speech Voice (\(parts[0])-\(parts[1]), \(parts[2]))"
    }

    /// "Path:turn.end" from a text message's header block.
    static func path(of message: String) -> String? {
        let head = message.components(separatedBy: "\r\n\r\n").first ?? message
        return head.components(separatedBy: "\r\n").first { $0.hasPrefix("Path:") }.map { String($0.dropFirst(5)) }
    }

    /// A binary message is a 2-byte big-endian header length, the header, then audio.
    /// Only frames whose header says Path:audio carry sound.
    static func audioPayload(_ frame: Data) -> Data {
        let bytes = [UInt8](frame)
        guard bytes.count >= 2 else { return Data() }
        let length = Int(bytes[0]) << 8 | Int(bytes[1])
        guard bytes.count >= 2 + length else { return Data() }
        let header = String(decoding: bytes[2..<(2 + length)], as: UTF8.self)
        guard header.components(separatedBy: "\r\n").contains("Path:audio") else { return Data() }
        return Data(bytes[(2 + length)...])
    }

    // MARK: Text

    /// The text cleaned and XML-escaped, cut into pieces Edge accepts (4096 bytes each), at
    /// word boundaries.
    static func pieces(of text: String, limit: Int = 4096) -> [String] {
        let cleaned = String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            // Control characters other than tab, newline and return make Edge reject the request.
            (scalar.value < 32 && ![9, 10, 13].contains(scalar.value)) ? " " : scalar
        }))
        var pieces: [String] = []
        var current = ""
        for word in cleaned.split(whereSeparator: \.isWhitespace) {
            var escaped = escape(String(word))
            while escaped.utf8.count > limit {       // one enormous "word": cut it by characters
                if !current.isEmpty { pieces.append(current); current = "" }
                var head = ""
                for character in escaped {
                    if head.utf8.count + String(character).utf8.count > limit { break }
                    head.append(character)
                }
                // Never cut inside an entity like &amp;
                if let amp = head.lastIndex(of: "&"), !head[amp...].contains(";") { head = String(head[..<amp]) }
                if head.isEmpty { head = String(escaped.prefix(1)) }
                pieces.append(head)
                escaped.removeFirst(head.count)
            }
            if current.isEmpty { current = escaped }
            else if current.utf8.count + 1 + escaped.utf8.count <= limit { current += " " + escaped }
            else { pieces.append(current); current = escaped }
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: Helpers

    private static func randomID() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }

    /// "Sun Dec 06 2026 12:00:00 GMT+0000 (Coordinated Universal Time)"
    private static func timestamp() -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT+0000 (Coordinated Universal Time)'"
        return format.string(from: Date(timeIntervalSince1970: Clock.now()))
    }

    private static func httpDate(_ text: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "GMT")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return format.date(from: text)
    }

    /// This Mac's clock, corrected by what Edge's server reported after a refused token.
    enum Clock {
        private static let skew = OSAllocatedUnfairLock(initialState: 0.0)
        static func now() -> Double { Date().timeIntervalSince1970 + skew.withLock { $0 } }
        static func adjust(by seconds: Double) { skew.withLock { $0 += seconds } }
    }
}

/// The Sec-MS-GEC value Edge sends with each connection: "<CS64>-<SHA-256>", both upper-case hex,
/// over the current 5-minute window in Windows ticks followed by the client token.
///
/// The SHA-256 is of a fixed 57-byte prefix Edge keeps secret, then that text. Only the hash
/// state partway through the first block is known, so this resumes the standard SHA-256
/// compression from there (round 14) instead of hashing the prefix. Constants and steps are
/// those of edge-tts's drm.py.
enum EdgeToken {
    static func value(unixTime: Double) -> String {
        var ticks = (unixTime + 11_644_473_600).rounded(.down)
        ticks -= ticks.truncatingRemainder(dividingBy: 300)
        let text = String(format: "%.0f", ticks * 10_000_000) + EdgeVoice.trustedClientToken
        let data = [UInt8](text.utf8)
        let digest = sha256(data)
        let (low, high) = cs64(data, digest: digest)
        return hex(littleEndian(low) + littleEndian(high)) + "-" + hex(digest)
    }

    // MARK: SHA-256 (FIPS 180-4), resumable

    static let initial: [UInt32] = [0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A, 0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19]
    /// The working registers after rounds 0–13 of the first block (the secret prefix).
    private static let midState: [UInt32] = [0xFD9FBEA2, 0x91243CE7, 0xBE499094, 0xCD2E1E0A, 0x6C006F49, 0x04BD35AB, 0xFEB0A7E4, 0x03EFFBD2]
    /// What the secret words contribute to message-schedule words 16–29.
    private static let midSchedule: [UInt32] = [0xEB24BF9E, 0x1558691F, 0xA0C09EE2, 0x0CFA32BA, 0xA622EE8C, 0xD1DD9491, 0xC0DD25A0,
                                                0xF9E70AB6, 0xF0C31573, 0x7058CE4E, 0x7188E606, 0x00E5AB33, 0xD258B060, 0x72766564]
    static let roundConstants: [UInt32] = [
        0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
        0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
        0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
        0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
        0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
        0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
        0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
        0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2,
    ]
    /// The prefix's last byte shares message word 14 with the text's first three bytes; its
    /// effect is folded into round 14's constant and two schedule terms.
    private static let round14Constant: UInt32 = 0xC9DC06A7
    private static let sigma0Adjustment: UInt32 = 0x059C0B80
    private static let sigma1Adjustment: UInt32 = 0x000B92C0

    private static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
    private static func sigma0(_ x: UInt32) -> UInt32 { rotr(x, 7) ^ rotr(x, 18) ^ (x >> 3) }
    private static func sigma1(_ x: UInt32) -> UInt32 { rotr(x, 17) ^ rotr(x, 19) ^ (x >> 10) }

    /// Message words 16–63 from 0–15 (or from `first` on, when earlier ones are already set).
    static func expand(_ words: inout [UInt32], from first: Int = 16) {
        for i in first..<64 {
            let next = sigma1(words[i - 2]) &+ words[i - 7] &+ sigma0(words[i - 15]) &+ words[i - 16]
            if i < words.count { words[i] = next } else { words.append(next) }
        }
    }

    /// Rounds `first`..<64 on `state`, then the feed-forward add of `base`.
    static func compress(_ state: [UInt32], words: [UInt32], from first: Int = 0,
                         constants: [UInt32] = roundConstants, base: [UInt32]) -> [UInt32] {
        var (a, b, c, d, e, f, g, h) = (state[0], state[1], state[2], state[3], state[4], state[5], state[6], state[7])
        for i in first..<64 {
            let t1 = h &+ (rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)) &+ (g ^ (e & (f ^ g))) &+ constants[i] &+ words[i]
            let t2 = (rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)) &+ ((a & b) | (c & (a | b)))
            (h, g, f, e, d, c, b, a) = (g, f, e, d &+ t1, c, b, a, t1 &+ t2)
        }
        return zip(base, [a, b, c, d, e, f, g, h]).map { $0 &+ $1 }
    }

    /// Standard SHA-256 blocks over `padded` (a multiple of 64 bytes) from `state`.
    static func blocks(_ padded: [UInt8], from state: [UInt32]) -> [UInt32] {
        var state = state
        for offset in stride(from: 0, to: padded.count, by: 64) {
            var words = (0..<16).map { i in
                padded[offset + 4 * i ..< offset + 4 * i + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            }
            expand(&words)
            state = compress(state, words: words, base: state)
        }
        return state
    }

    /// SHA-256 of the secret prefix followed by `data` (at least 7 bytes).
    static func sha256(_ data: [UInt8]) -> [UInt8] {
        precondition(data.count >= 7)
        // First block: the prefix's 57 bytes, then data[0..<7].
        func bigEndian(_ bytes: ArraySlice<UInt8>) -> UInt32 { bytes.reduce(0) { $0 << 8 | UInt32($1) } }
        var words = [UInt32](repeating: 0, count: 14) + [bigEndian(data[0..<3]), bigEndian(data[3..<7])]
        for i in 16..<30 {
            var value = midSchedule[i - 16]
            if i - 2 >= 14 { value &+= i == 16 ? sigma1(words[i - 2]) ^ sigma1Adjustment : sigma1(words[i - 2]) }
            if i - 7 >= 14 { value &+= words[i - 7] }
            if i - 15 >= 14 { value &+= i == 29 ? sigma0(words[i - 15]) ^ sigma0Adjustment : sigma0(words[i - 15]) }
            words.append(value)
        }
        words.append(sigma1(words[28]) &+ words[23] &+ sigma0(words[15]) &+ words[14] &+ round14Constant &- roundConstants[14])
        expand(&words, from: 31)
        var constants = roundConstants
        constants[14] = round14Constant
        let first = compress(midState, words: words, from: 14, constants: constants, base: initial)

        // The rest of the data, padded as for a message of 57 + data.count bytes.
        let length = 57 + data.count
        var rest = Array(data[7...]) + [0x80]
        rest += [UInt8](repeating: 0, count: ((55 - length) % 64 + 64) % 64)
        rest += (0..<8).reversed().map { UInt8(truncatingIfNeeded: UInt64(length * 8) >> (8 * UInt64($0))) }
        return blocks(rest, from: first).flatMap { word in (0..<4).reversed().map { UInt8(truncatingIfNeeded: word >> (8 * UInt32($0))) } }
    }

    // MARK: CS64

    private static let cs64Coefficients: [(UInt32, UInt32)] = [
        (0xE82E91B1, 0xB32700D0), (0x44DE24C6, 0x88DFF51D), (0x3BEB65BC, 0x29514038), (0xC89C5933, 0xB328CBDF),
        (0x8D1EC211, 0xD405B4D5), (0x314EF5D5, 0x26E55F3C), (0xE92491B1, 0x607801C6), (0xF0A5B9D5, 0x82B2C1FB),
        (0x06064CF3, 0xFA51A3DA), (0xDA79FA60, 0x207CC464), (0xBED20560, 0x3C3C74F3), (0x89F9C9F8, 0xD2D14B61),
        (0x35FA38C6, 0xBB04A2C1), (0xCB49E3C6, 0xC5626167),
    ]

    private static func rol16(_ x: UInt32) -> UInt32 { (x << 16) | (x >> 16) }

    static func cs64(_ data: [UInt8], digest: [UInt8]) -> (UInt32, UInt32) {
        func littleEndianWord(_ bytes: ArraySlice<UInt8>) -> UInt32 { bytes.reversed().reduce(0) { $0 << 8 | UInt32($1) } }
        let keyA = littleEndianWord(digest[0..<4]) | 1
        let keyB = littleEndianWord(digest[4..<8]) | 1
        let factors = [keyA &* 0x82893933, keyB &* 0x82893933]

        var terms = cs64Coefficients.enumerated().map { $1.0 &* factors[$0 % 2] }
        var offsets = cs64Coefficients.map(\.1)
        // A zero byte, then the data, as little-endian words padded to an even count.
        var bytes = [0] + data
        bytes += [UInt8](repeating: 0, count: (4 - bytes.count % 4) % 4)
        var words = stride(from: 0, to: bytes.count, by: 4).map { littleEndianWord(bytes[$0 ..< $0 + 4]) }
        if words.count % 2 == 1 { words.append(0) }
        for (i, word) in words.enumerated() {
            var term = word &* (i % 2 == 0 ? keyA : keyB)
            var offset = rol16(word) &* (i % 2 == 0 ? 0xEF0569FB : 0xC31713DB)
            if i == 0 {
                term &+= 0xF2F90B1A &* factors[0]
                offset &+= 0x0B1A0000
            }
            terms.append(term)
            offsets.append(offset)
        }

        var swapAcc: UInt32 = 0, swapLast: UInt32 = 0, state: UInt32 = 0, acc: UInt32 = 0
        for i in stride(from: 0, to: terms.count, by: 2) {
            let x = terms[i], y = terms[i + 1]
            var q = rol16(offsets[i] &+ x) &* 0x76F50F34
            swapAcc &+= rol16(q) &* 0xC3EFEA97 &+ q
            q = rol16(offsets[i + 1] &+ y) &* 0x1881CE3C
            swapLast = rol16(q) &* 0x35BD1EC9 &+ q
            swapAcc &+= swapLast

            state = state &* keyA &+ x
            state = rol16(state) &* 0xCF98B111
            state = rol16(state) &* 0x87085B9F
            state = rol16(state) &* 0x12CEB96D
            state = rol16(state) &* 0x257E1D83
            acc &+= state
            var t = state &* keyB &+ y
            t = rol16(t) &* 0xA27416F5
            t = rol16(t) &* 0xD38396FF
            state = rol16(rol16(t) &* 0x7C932B89) &* 0xBFA49F69
            acc &+= state
        }
        return (swapLast ^ state, swapAcc ^ acc)
    }

    private static func littleEndian(_ word: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: word >> (8 * UInt32($0))) } }
    private static func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02X", $0) }.joined() }
}
