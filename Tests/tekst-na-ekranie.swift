import Foundation
import Vision

// Wypisuje do logu kompilacji tekst odczytany ze zrzutów ekranu, od góry do dołu.
for path in CommandLine.arguments.dropFirst() {
    print("== \(path)")
    let request = VNRecognizeTextRequest()
    request.recognitionLanguages = ["pl-PL", "en-US"]
    try VNImageRequestHandler(url: URL(fileURLWithPath: path)).perform([request])
    for line in (request.results ?? []).sorted(by: { $0.boundingBox.maxY > $1.boundingBox.maxY }) {
        let top = Int((1 - line.boundingBox.maxY) * 100)
        print("\(top)% \(line.topCandidates(1).first?.string ?? "")")
    }
}
