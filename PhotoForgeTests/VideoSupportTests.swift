import AVFoundation
import CoreVideo
import Foundation
import UIKit
import XCTest
@testable import PhotoForge

final class VideoSupportTests: XCTestCase {
    func testVideoExtensionsAndMediaClassification() {
        for ext in ["mp4", "MP4", "mov", "MOV", "m4v", "mts", "M2TS"] {
            let name = "CLIP_001.\(ext)"
            XCTAssertTrue(PhotoFileFormat.isVideo(name), "Expected \(name) to be classified as video")
            XCTAssertTrue(PhotoFileFormat.isMedia(name), "Expected \(name) to be classified as media")
            XCTAssertEqual(PhotoFileFormat.mediaKind(for: name), .video)
            XCTAssertFalse(PhotoFileFormat.isPhoto(name), "Video \(name) must not be classified as photo")
        }

        for name in ["DSC0001.ARW", "DSC0001.JPG", "DSC0001.HEIC", "DSC0001.HIF", "DSC0001.DNG"] {
            XCTAssertFalse(PhotoFileFormat.isVideo(name))
            XCTAssertTrue(PhotoFileFormat.isMedia(name))
            XCTAssertEqual(PhotoFileFormat.mediaKind(for: name), .photo)
        }
    }

    func testSonyCompanionMatchingXMLParseAndRenameStem() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-video-comp-\(UUID().uuidString)", isDirectory: true)
        let subDir = tmp.appendingPathComponent("SUB", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let mainClip = tmp.appendingPathComponent("C0001.MP4")
        let xmlSidecar = tmp.appendingPathComponent("C0001M01.XML")
        let proxyClip = tmp.appendingPathComponent("C0001S03.MP4")
        let subProxyClip = subDir.appendingPathComponent("C0001S03_1.MP4")
        let xmpSidecar = tmp.appendingPathComponent("C0001.XMP")
        let unrelatedClip = tmp.appendingPathComponent("C0002.MP4")

        try Data("video".utf8).write(to: mainClip)
        try Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <NonRealTimeMeta>
          <Device manufacturer="Sony" modelName="ILCE-1M2" serialNo="123456"/>
        </NonRealTimeMeta>
        """.utf8).write(to: xmlSidecar)
        try Data("proxy".utf8).write(to: proxyClip)
        try Data("subproxy".utf8).write(to: subProxyClip)
        try Data("<xmp/>".utf8).write(to: xmpSidecar)
        try Data("other".utf8).write(to: unrelatedClip)

        let companions = VideoCompanionMatcher.companionFiles(for: mainClip)
        let companionNames = Set(companions.map(\.lastPathComponent))
        XCTAssertEqual(companionNames, Set(["C0001.XMP", "C0001M01.XML", "C0001S03.MP4", "C0001S03_1.MP4"]))
        XCTAssertFalse(companionNames.contains("C0002.MP4"))

        let model = VideoCompanionMatcher.parseSonyXMLCameraModel(from: xmlSidecar)
        XCTAssertEqual(model, "ILCE-1M2")

        XCTAssertEqual(
            VideoCompanionMatcher.companionTargetFilename(
                for: xmlSidecar,
                renamedVideoStem: "Monza_Quali_001",
                originalVideoURL: mainClip
            ),
            "Monza_Quali_001M01.XML"
        )
        XCTAssertEqual(
            VideoCompanionMatcher.companionTargetFilename(
                for: proxyClip,
                renamedVideoStem: "Monza_Quali_001",
                originalVideoURL: mainClip
            ),
            "Monza_Quali_001S03.MP4"
        )
    }

    func testVideoMetadataThumbnailAndFrameGrabOnSyntheticMP4() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-video-render-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let videoURL = tmp.appendingPathComponent("synthetic_clip.mp4")
        try await Self.writeSyntheticMP4(to: videoURL, width: 128, height: 96, frameCount: 6, fps: 30)

        let metadata = await VideoToolkit.loadMetadata(url: videoURL)
        XCTAssertGreaterThan(metadata.durationSeconds, 0.05)
        XCTAssertEqual(metadata.width, 128)
        XCTAssertEqual(metadata.height, 96)

        let thumbnail = VideoToolkit.generateThumbnailSync(url: videoURL, maxPixel: 160)
        XCTAssertNotNil(thumbnail)

        let grabURL = tmp.appendingPathComponent("frame_grab.jpg")
        try await VideoToolkit.extractFrame(
            from: videoURL,
            atSeconds: 0.05,
            format: .jpeg,
            quality: 0.92,
            to: grabURL
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: grabURL.path))
        let grabData = try Data(contentsOf: grabURL)
        XCTAssertGreaterThan(grabData.count, 100)
        XCTAssertNotNil(UIImage(data: grabData))
    }

    func testLegacyAnnotationAndMotorsportMetadataBackwardDecode() throws {
        let legacyAnnotationJSON = """
        {
          "rating": 4,
          "rejected": false,
          "event": "Spa 24h",
          "track": "Spa",
          "session": "Race",
          "carNumber": "51",
          "driver": "Pier Guidi",
          "corner": "Eau Rouge",
          "captureDetails": "1/500 f/4"
        }
        """
        let decodedAnnotation = try JSONDecoder().decode(PhotoAnnotation.self, from: Data(legacyAnnotationJSON.utf8))
        XCTAssertEqual(decodedAnnotation.rating, 4)
        XCTAssertEqual(decodedAnnotation.mediaType, .photo)
        XCTAssertNil(decodedAnnotation.fieldTimestamps)

        let legacyMotorsportJSON = """
        {
          "rating": 5,
          "colorLabel": "red",
          "rejected": false,
          "driver": "Leclerc",
          "carNumber": "16",
          "carClass": "F1",
          "position": "Ascari"
        }
        """
        let decodedMS = try JSONDecoder().decode(MotorsportPhotoMetadata.self, from: Data(legacyMotorsportJSON.utf8))
        XCTAssertEqual(decodedMS.rating, 5)
        XCTAssertEqual(decodedMS.colorLabel, .red)
        XCTAssertEqual(decodedMS.mediaType, .photo)
        XCTAssertNil(decodedMS.fieldTimestamps)
    }

    private static func writeSyntheticMP4(
        to url: URL,
        width: Int,
        height: Int,
        frameCount: Int,
        fps: Int32
    ) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false

        let pixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: pixelAttrs
        )
        XCTAssertTrue(writer.canAdd(input))
        writer.add(input)

        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        let pool = adaptor.pixelBufferPool
        for idx in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            var buffer: CVPixelBuffer?
            if let pool {
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            } else {
                CVPixelBufferCreate(
                    nil,
                    width,
                    height,
                    kCVPixelFormatType_32ARGB,
                    pixelAttrs as CFDictionary,
                    &buffer
                )
            }
            let pixelBuffer = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
                let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
                memset(base, Int32((idx * 40) % 255), bytesPerRow * height)
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

            let pts = CMTime(value: CMTimeValue(idx), timescale: fps)
            adaptor.append(pixelBuffer, withPresentationTime: pts)
        }

        input.markAsFinished()
        await withCheckedContinuation { continuation in
            writer.finishWriting {
                continuation.resume()
            }
        }
        if let error = writer.error {
            throw error
        }
    }
}
