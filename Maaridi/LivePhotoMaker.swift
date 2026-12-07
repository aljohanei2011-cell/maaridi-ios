import AVFoundation
import CoreImage
import ImageIO
import Photos
import UIKit
import UniformTypeIdentifiers

/// Where the video sits inside a 9:16 canvas. x and y run from 0 to 1, zoom starts at 1 (the video just covers the canvas).
struct Framing: Codable, Equatable {
    var zoom: CGFloat = 1, x: CGFloat = 0.5, y: CGFloat = 0.5
    func rect(video: CGSize, canvas: CGSize) -> CGRect {
        let k = max(canvas.width / max(1, video.width), canvas.height / max(1, video.height)) * zoom
        let w = video.width * k, h = video.height * k
        return CGRect(x: (canvas.width - w) * x, y: (canvas.height - h) * y, width: w, height: h)
    }
}

struct LivePhotoFiles { let photo: URL; let video: URL }

/// Lock Screen motion needs a short 60 fps 1080×1920 clip plus the live-photo-info metadata track.
/// The Lock Screen slows the clip down again, so the chosen seconds are squeezed into 0.92 s.
enum LivePhotoMaker {
    enum Failure: LocalizedError {
        case noVideo, writing
        var errorDescription: String? { self == .noVideo ? "لا يوجد مقطع فيديو في هذا الملف." : "تعذّر إنشاء الخلفية من هذا الفيديو. جرّب مقطعًا آخر." }
    }
    static let canvas = CGSize(width: 1080, height: 1920)
    private static let length = CMTime(value: 550, timescale: 600)

    static func displaySize(_ track: AVAssetTrack) async throws -> CGSize {
        let (size, t) = try await track.load(.naturalSize, .preferredTransform)
        let r = CGRect(origin: .zero, size: size).applying(t); return CGSize(width: abs(r.width), height: abs(r.height))
    }

    static func make(asset: AVAsset, start: Double, end: Double, framing: Framing, progress: @escaping @Sendable (Double) -> Void) async throws -> LivePhotoFiles {
        guard let source = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noVideo }
        let (natural, preferred, available) = try await source.load(.naturalSize, .preferredTransform, .timeRange)
        let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: CMTime(seconds: end, preferredTimescale: 600)).intersection(available)
        guard range.duration.seconds > 0.1 else { throw Failure.noVideo }

        let comp = AVMutableComposition()
        guard let track = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Failure.writing }
        try track.insertTimeRange(range, of: source, at: .zero)
        track.scaleTimeRange(CMTimeRange(start: .zero, duration: range.duration), toDuration: length)

        let shown = CGRect(origin: .zero, size: natural).applying(preferred)
        let place = framing.rect(video: shown.size, canvas: canvas), k = place.width / shown.width
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(preferred.concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY)).concatenating(CGAffineTransform(scaleX: k, y: k)).concatenating(CGAffineTransform(translationX: place.minX, y: place.minY)), at: .zero)
        let step = AVMutableVideoCompositionInstruction(); step.timeRange = CMTimeRange(start: .zero, duration: length); step.layerInstructions = [layer]
        let vc = AVMutableVideoComposition(); vc.renderSize = canvas; vc.frameDuration = CMTime(value: 1, timescale: 60); vc.instructions = [step]
        vc.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2; vc.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2; vc.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2

        let reader = try AVAssetReader(asset: comp)
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        out.videoComposition = vc; out.alwaysCopiesSampleData = false; reader.add(out)

        guard let metaURL = Bundle.main.url(forResource: "LivePhotoMetadata", withExtension: "mov") else { throw Failure.writing }
        let meta = AVURLAsset(url: metaURL), metaReader = try AVAssetReader(asset: meta)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Live-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let files = LivePhotoFiles(photo: dir.appendingPathComponent("live.heic"), video: dir.appendingPathComponent("live.mov")), id = UUID().uuidString
        let writer = try AVAssetWriter(outputURL: files.video, fileType: .mov)
        let tag = AVMutableMetadataItem(); tag.keySpace = .quickTimeMetadata; tag.key = "com.apple.quicktime.content.identifier" as NSString; tag.value = id as NSString; tag.dataType = kCMMetadataBaseDataType_UTF8 as String
        writer.metadata = [tag]
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(canvas.width), AVVideoHeightKey: Int(canvas.height), AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 24_000_000]])
        writer.add(video)
        var pairs: [(AVAssetWriterInput, AVAssetReaderTrackOutput)] = []
        for t in try await meta.loadTracks(withMediaType: .metadata) {
            let o = AVAssetReaderTrackOutput(track: t, outputSettings: nil), i = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: try await t.load(.formatDescriptions).first)
            metaReader.add(o); writer.add(i); pairs.append((i, o))
        }
        guard writer.startWriting(), reader.startReading(), metaReader.startReading() else { throw writer.error ?? reader.error ?? metaReader.error ?? Failure.writing }
        writer.startSession(atSourceTime: .zero)

        let still = Still()
        await withTaskGroup(of: Void.self) { g in
            g.addTask {
                await pump(video, label: "video") {
                    guard let b = out.copyNextSampleBuffer() else { return nil }
                    let t = CMSampleBufferGetPresentationTimeStamp(b).seconds
                    if (still.buffer == nil || t <= 0.5), let p = CMSampleBufferGetImageBuffer(b) { still.take(p) }
                    progress(min(1, t / length.seconds)); return b
                }
            }
            for (i, o) in pairs { g.addTask { await pump(i, label: "meta") { o.copyNextSampleBuffer() } } }
        }
        guard reader.status == .completed else { writer.cancelWriting(); throw reader.error ?? Failure.writing }
        await writer.finishWriting()
        guard writer.status == .completed, let image = still.image() else { throw writer.error ?? Failure.writing }
        guard let d = CGImageDestinationCreateWithURL(files.photo as CFURL, UTType.heic.identifier as CFString, 1, nil) else { throw Failure.writing }
        CGImageDestinationAddImage(d, image, [kCGImagePropertyMakerAppleDictionary: ["17": id], kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(d) else { throw Failure.writing }
        progress(1); return files
    }

    private final class Still: @unchecked Sendable {
        var buffer: CVPixelBuffer?
        func take(_ b: CVPixelBuffer) { buffer = b }
        func image() -> CGImage? { buffer.flatMap { let c = CIImage(cvPixelBuffer: $0); return CIContext().createCGImage(c, from: c.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) } }
    }

    private static func pump(_ input: AVAssetWriterInput, label: String, next: @escaping () -> CMSampleBuffer?) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            var done = false
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "maaridi.\(label)")) {
                while !done && input.isReadyForMoreMediaData {
                    if let b = next(), input.append(b) { continue }
                    done = true; input.markAsFinished(); c.resume()
                }
            }
        }
    }

    static func save(_ f: LivePhotoFiles, album: Bool) async throws {
        let name = "معرضي", o = PHFetchOptions(); o.predicate = NSPredicate(format: "title = %@", name)
        let found = album && PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized ? PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: o).firstObject : nil
        let create = album && found == nil && PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized
        try await PHPhotoLibrary.shared().performChanges {
            let r = PHAssetCreationRequest.forAsset()
            r.addResource(with: .photo, fileURL: f.photo, options: nil); r.addResource(with: .pairedVideo, fileURL: f.video, options: nil)
            guard let p = r.placeholderForCreatedAsset else { return }
            let a = create ? PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name) : found.flatMap { PHAssetCollectionChangeRequest(for: $0) }
            a?.addAssets([p] as NSArray)
        }
        try? FileManager.default.removeItem(at: f.photo.deletingLastPathComponent())
    }
}
