import Foundation
import Speech

// Optional integration check. Run with "swift tests/local-speech.swift".
// Exit 77 means the host cannot perform this check. No permission prompt or network fallback.
func skip(_ reason: String) -> Never {
    print("SKIP prerecorded speech: " + reason)
    exit(77)
}

guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
    skip("this test process does not have speech-recognition permission.")
}
guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
      recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
    skip("on-device English recognition is unavailable.")
}
let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let sample = folder.appendingPathComponent("speech.aiff")
let generator = Process()
generator.executableURL = URL(fileURLWithPath: "/usr/bin/say")
generator.arguments = ["-o", sample.path, "Hello from the blue garden."]
try generator.run()
generator.waitUntilExit()
guard generator.terminationStatus == 0 else {
    try? FileManager.default.removeItem(at: folder)
    skip("macOS speech synthesis could not create a sample.")
}
let request = SFSpeechURLRecognitionRequest(url: sample)
request.requiresOnDeviceRecognition = true
request.shouldReportPartialResults = false
request.taskHint = .dictation
var outcome: String?
var passed = false
let task = recognizer.recognitionTask(with: request) { result, error in
    if let result, result.isFinal {
        let words = result.bestTranscription.formattedString.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        passed = words == ["hello", "from", "the", "blue", "garden"]
        outcome = (passed ? "PASS" : "FAIL") + " prerecorded speech: " + words.joined(separator: " ")
    } else if let error {
        outcome = "FAIL prerecorded speech: " + error.localizedDescription
    }
}
let deadline = Date().addingTimeInterval(35)
while outcome == nil && Date() < deadline {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
}
task.cancel()
try? FileManager.default.removeItem(at: folder)
print(outcome ?? "FAIL prerecorded speech: timed out.")
exit(passed ? 0 : 1)
