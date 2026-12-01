import AVFoundation
import SwiftUI
import UIKit

/// The frames of the recap video. Each scene is an ordinary card whose content depends on the time.
enum VideoScenes {
    static let duration: Double = 12.5

    /// 0 → 1 with a soft landing.
    static func ease(_ x: Double) -> Double {
        let c = min(1, max(0, x))
        return 1 - pow(1 - c, 3)
    }

    /// Opacity for something that fades in over 0.3 s starting at `start` (seconds into its scene).
    static func fade(_ local: Double, from start: Double = 0) -> Double {
        min(1, max(0, (local - start) / 0.3))
    }

    @ViewBuilder static func frame(_ r: Recap, _ p: [[Color]], t: Double) -> some View {
        if t < 2 {
            title(r, p, local: t)
        } else if t < 5 {
            totals(r, p, local: t - 2)
        } else if t < 7.5 {
            favourites(r, p, local: t - 5)
        } else if t < 10.5 {
            year(r, p, local: t - 7.5)
        } else {
            ending(r, p, local: t - 10.5)
        }
    }

    @ViewBuilder static func title(_ r: Recap, _ p: [[Color]], local: Double) -> some View {
        CardFrame(colors: p[0], year: r.year, sample: r.isSample) {
            VStack(alignment: .leading, spacing: 6) {
                Text("My").font(.system(size: 44, weight: .black, design: .rounded))
                Text(String(r.year)).font(.system(size: 110, weight: .black, design: .rounded))
                Text("in sport").font(.system(size: 44, weight: .black, design: .rounded))
            }
            .scaleEffect(0.92 + 0.08 * ease(local / 1.2), anchor: .leading)
        }
    }

    @ViewBuilder static func totals(_ r: Recap, _ p: [[Color]], local: Double) -> some View {
        let k = ease(local / 2.2)
        CardFrame(colors: p[0], year: r.year, sample: r.isSample) {
            VStack(alignment: .leading, spacing: 22) {
                BigStat(value: Fmt.number(Double(r.count) * k), label: r.count == 1 ? "workout" : "workouts", size: 96)
                BigStat(value: Fmt.number(r.hours * k), label: "hours moving")
                if r.km >= 1 { BigStat(value: Fmt.number(r.km * k), label: "kilometres") }
            }
            .opacity(fade(local))
        }
    }

    @ViewBuilder static func favourites(_ r: Recap, _ p: [[Color]], local: Double) -> some View {
        CardFrame(colors: p[1], year: r.year, sample: r.isSample) {
            VStack(alignment: .leading, spacing: 20) {
                Text("My top activities").font(.system(size: 30, weight: .black, design: .rounded)).opacity(fade(local))
                ForEach(Array(r.topTypes.enumerated()), id: \.element.id) { i, type in
                    HStack(spacing: 14) {
                        Text(type.emoji).font(.system(size: i == 0 ? 56 : 40))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(type.name).font(.system(size: i == 0 ? 30 : 24, weight: .heavy, design: .rounded))
                            Text("\(type.count)× · \(Fmt.number(type.hours)) h").font(.system(size: 17, weight: .semibold, design: .rounded)).opacity(0.9)
                        }
                    }
                    .opacity(fade(local, from: 0.3 + 0.5 * Double(i)))
                }
            }
        }
    }

    @ViewBuilder static func year(_ r: Recap, _ p: [[Color]], local: Double) -> some View {
        let k = ease(local / 2.4)
        CardFrame(colors: p[2], year: r.year, sample: r.isSample) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Every day I moved").font(.system(size: 30, weight: .black, design: .rounded))
                Heatmap(recap: r, reveal: min(1, local / 2.4))
                BigStat(value: Fmt.number(Double(r.activeDays) * k), label: "active days", size: 72)
            }
            .opacity(fade(local))
        }
    }

    @ViewBuilder static func ending(_ r: Recap, _ p: [[Color]], local: Double) -> some View {
        CardFrame(colors: p[4], year: r.year, sample: r.isSample) {
            VStack(alignment: .leading, spacing: 24) {
                BigStat(value: "\(r.longestStreak)", label: r.longestStreak == 1 ? "day best streak" : "days in a row, best streak", size: 96)
                if let month = r.bestMonth { BigStat(value: month, label: "best month", size: 48) }
                Text("See you next year.").font(.system(size: 24, weight: .heavy, design: .rounded)).opacity(fade(local, from: 0.8))
            }
            .opacity(fade(local))
        }
    }
}

enum VideoError: LocalizedError {
    case setup
    case frame
    var errorDescription: String? { "The video couldn't be made. Please try again." }
}

/// Renders the scenes frame by frame into a 1080×1920 MP4 (no sound; people add their own when they post).
@MainActor
enum VideoMaker {
    static let fps: Int32 = 24
    static let width = 1080
    static let height = 1920

    static func make(recap: Recap, theme: Theme, progress: @escaping (Double) -> Void) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("YearRecap-\(recap.year).mp4")
        try? FileManager.default.removeItem(at: url)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { throw VideoError.setup }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? VideoError.setup }
        writer.startSession(atSourceTime: .zero)
        // If anything below throws (an error, or the task being cancelled), stop the writer and drop the partial file.
        var finished = false
        defer { if !finished { writer.cancelWriting() } }

        func scene(_ t: Double) -> some View {
            VideoScenes.frame(recap, theme.palettes, t: t).environment(\.colorScheme, .light)
        }
        let renderer = ImageRenderer(content: scene(0))
        renderer.scale = 3

        let total = Int(VideoScenes.duration * Double(fps))
        for i in 0..<total {
            try Task.checkCancellation()
            let buffer: CVPixelBuffer? = autoreleasepool {
                renderer.content = scene(Double(i) / Double(fps))
                guard let image = renderer.cgImage, let pool = adaptor.pixelBufferPool else { return nil }
                return pixelBuffer(image, pool)
            }
            guard let buffer else { throw VideoError.frame }
            while !input.isReadyForMoreMediaData {
                // The writer fails if the app goes to the background mid-encode; don't wait forever.
                guard writer.status == .writing else { throw writer.error ?? VideoError.frame }
                try await Task.sleep(nanoseconds: 3_000_000)
            }
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps)) else {
                throw writer.error ?? VideoError.frame
            }
            progress(Double(i + 1) / Double(total))
            try await Task.sleep(nanoseconds: 1_000_000)   // let the screen redraw between frames
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(total), timescale: fps))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? VideoError.frame }
        try Task.checkCancellation()
        finished = true
        progress(1)
        return url
    }

    private static func pixelBuffer(_ image: CGImage, _ pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let buffer = out else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(UIColor.black.cgColor)
        context.fill(rect)
        context.draw(image, in: rect)
        return buffer
    }
}
