import AudioToolbox
import Foundation

/// What a finished bounce contains, read from the file itself.
struct ExportedAudio: Equatable {
    let fileType: BounceRequest.FileType
    let sampleRate: Double
    let bitDepth: Int
    let isFloat: Bool
    let frames: Int64

    var seconds: Double { Double(frames) / sampleRate }

    init(path: String) throws {
        var opened: AudioFileID?
        guard AudioFileOpenURL(URL(fileURLWithPath: path) as CFURL, .readPermission, 0, &opened) == noErr,
              let file = opened else {
            throw BounceError("Logic's file is not readable audio")
        }
        defer { AudioFileClose(file) }

        var type = AudioFileTypeID()
        var format = AudioStreamBasicDescription()
        var packets = Int64()
        var typeSize = UInt32(MemoryLayout.size(ofValue: type))
        var formatSize = UInt32(MemoryLayout.size(ofValue: format))
        var packetsSize = UInt32(MemoryLayout.size(ofValue: packets))
        guard AudioFileGetProperty(file, kAudioFilePropertyFileFormat, &typeSize, &type) == noErr,
              AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &formatSize, &format) == noErr,
              AudioFileGetProperty(file, kAudioFilePropertyAudioDataPacketCount, &packetsSize, &packets) == noErr,
              format.mFormatID == kAudioFormatLinearPCM, format.mSampleRate > 0, format.mBytesPerPacket > 0 else {
            throw BounceError("Logic's file is not readable PCM audio")
        }
        guard packets > 0 else { throw BounceError("Logic's file has no audio in it") }

        var byteCount = format.mBytesPerPacket
        var readCount: UInt32 = 1
        var last = [UInt8](repeating: 0, count: Int(byteCount))
        guard AudioFileReadPacketData(file, false, &byteCount, nil, packets - 1, &readCount, &last) == noErr,
              readCount == 1 else {
            throw BounceError("Logic's file ends before its audio does")
        }
        switch type {
        case kAudioFileWAVEType, kAudioFileRF64Type, kAudioFileBW64Type, kAudioFileWave64Type: fileType = .wav
        case kAudioFileAIFFType, kAudioFileAIFCType: fileType = .aiff
        case kAudioFileCAFType: fileType = .caf
        default: throw BounceError("Logic's file is not WAV, AIFF or CAF")
        }
        sampleRate = format.mSampleRate
        bitDepth = Int(format.mBitsPerChannel)
        isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        frames = packets * Int64(format.mFramesPerPacket)
    }
}

extension BounceRequest {
    /// Why `audio` is not what was asked for, or nil.
    func mismatch(with audio: ExportedAudio) -> String? {
        if audio.fileType != fileType { return "it is \(audio.fileType.rawValue), not \(fileType.rawValue)" }
        if let sampleRate, abs(audio.sampleRate - Double(sampleRate)) >= 1 {
            return "its sample rate is \(Int(audio.sampleRate)), not \(sampleRate)"
        }
        if let bitDepth, audio.bitDepth != bitDepth || audio.isFloat != (bitDepth == 32) {
            return "its bit depth is \(audio.bitDepth)\(audio.isFloat ? " float" : ""), not \(bitDepth)"
        }
        return nil
    }
}
