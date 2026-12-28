import AVFoundation
import XCTest
@testable import LogicProMCP

/// A cancelled or failed render can leave a file behind, and with overwrite on it must not
/// replace a good export.
final class BouncePublishTests: XCTestCase {
    private var directory = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func writeAudio(_ name: String, rate: Double = 48_000, depth: Int = 24, frames: AVAudioFrameCount = 480) throws -> String {
        let url = directory.appendingPathComponent(name)
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: depth, AVLinearPCMIsFloatKey: depth == 32,
        ])
        if frames > 0 {
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
            buffer.frameLength = frames
            try file.write(from: buffer)
        }
        return url.path
    }

    private func request() -> BounceRequest {
        var request = BounceRequest(directory: directory.path, baseName: "mix")
        request.sampleRate = 48_000
        request.bitDepth = 24
        request.overwrite = true
        return request
    }

    func testABadRenderNeverReplacesAGoodExport() throws {
        let good = Data("good export".utf8)
        let target = URL(fileURLWithPath: request().outputPath)
        try good.write(to: target)
        let garbage = directory.appendingPathComponent("garbage.wav")
        try Data(repeating: 7, count: 4_096).write(to: garbage)
        let staged = [
            "missing": directory.appendingPathComponent("missing.wav").path,
            "not audio": garbage.path,
            "no frames": try writeAudio("empty.wav", frames: 0),
            "wrong rate": try writeAudio("rate.wav", rate: 44_100),
            "wrong depth": try writeAudio("depth.wav", depth: 16),
            "float instead of 24-bit": try writeAudio("float.wav", depth: 32),
            "wrong type": try writeAudio("type.aif"),
        ]
        for (problem, path) in staged {
            XCTAssertThrowsError(try request().publish(staged: path), problem) {
                XCTAssertTrue($0 is BounceError, "\(problem): \($0)")
            }
            XCTAssertEqual(try Data(contentsOf: target), good, problem)
        }
    }

    func testAFinishedRenderReplacesTheExportAndReportsItsLength() throws {
        try Data("old".utf8).write(to: URL(fileURLWithPath: request().outputPath))
        let audio = try request().publish(staged: try writeAudio("done.wav", frames: 24_000))
        XCTAssertEqual(audio.seconds, 0.5, accuracy: 0.0001)
        XCTAssertEqual(try ExportedAudio(path: request().outputPath), audio)
    }

    func testAnExistingFileIsKeptWithoutOverwrite() throws {
        var request = request()
        request.overwrite = false
        let old = Data("old".utf8)
        try old.write(to: URL(fileURLWithPath: request.outputPath))
        let staged = try writeAudio("done.wav")
        XCTAssertThrowsError(try request.publish(staged: staged)) { XCTAssertTrue($0 is POSIXError, "\($0)") }
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: request.outputPath)), old)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged), "a complete export is worth keeping")
    }

    private func write(_ names: [String]) throws {
        for name in names { try Data("x".utf8).write(to: directory.appendingPathComponent(name)) }
    }

    func testCleanupDeletesOnlyTheFilesThisBounceCreated() throws {
        let staged = request().staged()
        let mine = ["\(staged.baseName).wav", "\(staged.baseName).R.wav"]
        let others = ["mix.wav", "LogicProMCP-notes.wav", "\(request().staged().baseName).wav"]
        try write(mine + others)
        _ = staged.discardStaged(stillRendering: false)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(), others.sorted())
        _ = request().discardStaged(stillRendering: false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: request().outputPath), "the user's own export is not staged")
    }

    func testAFileLogicIsStillWritingIsNamedAndKept() throws {
        let staged = request().staged()
        try write(["\(staged.baseName).wav"])
        let message = staged.discardStaged(stillRendering: true)
        XCTAssertTrue(message.contains(staged.outputPath), message)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.outputPath))
    }
}
