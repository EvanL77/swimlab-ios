import Accelerate
import AVFoundation
import CoreVideo

/// Turns decoded video frames into the RGB pixels a Chromium `<video>` gives
/// the web app's tracker.
///
/// MediaPipe answers the same on iOS and on the web when the pixels are the
/// same (landmarks within 0.0001 on an identical still), but on hard frames a
/// difference of one grey level can move a landmark by 2% of the frame. So
/// matching the web app's numbers means matching its pixels, and VideoToolbox's
/// own Y'CbCr to RGB conversion differs from the browser's by about a level.
///
/// For 8-bit standard-range video this does the conversion the way the browser
/// does: chroma upsampled bilinearly from centre-sited samples, the Y'CbCr
/// matrix the file is tagged with applied in floating point, rounded to
/// nearest. Measured against canvas pixels from the browser, that is exact
/// (never more than one level out) for H.264 and within about half a level on
/// average for HEVC.
///
/// HDR video (10-bit HLG or PQ, which is what an iPhone records by default) is
/// not handled here: the browser tone-maps it to standard range with its own
/// curve, which this does not reproduce. Those clips use AVFoundation's
/// conversion to BT.709 and differ from the browser by 9 to 15 levels on
/// average. That is the largest remaining gap between the two apps.
struct BrowserFrameConverter {
    enum Source {
        /// 8-bit 4:2:0 in the file's own range, converted here.
        case standardRange(fullRange: Bool, kr: Float, kb: Float)
        /// Anything else: AVFoundation converts to 8-bit BT.709 BGRA.
        case converted
    }

    /// Quarter turns clockwise needed to show the frame upright.
    let quarterTurns: Int
    let source: Source

    init(track: AVAssetTrack) async throws {
        let transform = try await track.load(.preferredTransform)
        switch (transform.a, transform.b, transform.c, transform.d) {
        case (0, 1, -1, 0): quarterTurns = 1
        case (-1, 0, 0, -1): quarterTurns = 2
        case (0, -1, 1, 0): quarterTurns = 3
        default: quarterTurns = 0
        }

        let description = try await track.load(.formatDescriptions).first
        let extensions = description.flatMap { CMFormatDescriptionGetExtensions($0) as? [String: Any] } ?? [:]
        let transfer = extensions[kCVImageBufferTransferFunctionKey as String] as? String
        let matrix = extensions[kCVImageBufferYCbCrMatrixKey as String] as? String
        let depth = (extensions[kCMFormatDescriptionExtension_BitsPerComponent as String] as? NSNumber)?.intValue ?? 8
        let fullRange = (extensions[kCMFormatDescriptionExtension_FullRangeVideo as String] as? NSNumber)?.boolValue ?? false
        let isHDR = transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
            || transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)

        if isHDR || depth > 8 {
            source = .converted
        } else {
            let height = description.map { Int(CMVideoFormatDescriptionGetDimensions($0).height) } ?? 0
            let coefficients: (kr: Float, kb: Float)
            if matrix == (kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String) {
                coefficients = (0.299, 0.114)
            } else if matrix == (kCVImageBufferYCbCrMatrix_ITU_R_2020 as String) {
                coefficients = (0.2627, 0.0593)
            } else if matrix == (kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String) {
                coefficients = (0.2126, 0.0722)
            } else {
                // Untagged video: the browser assumes BT.601 below 720 lines and BT.709 from there up.
                coefficients = height < 720 ? (0.299, 0.114) : (0.2126, 0.0722)
            }
            source = .standardRange(fullRange: fullRange, kr: coefficients.kr, kb: coefficients.kb)
        }
    }

    /// Settings for an `AVAssetReaderTrackOutput`. There are no width or
    /// height keys: frames come out at the track's own size.
    var readerOutputSettings: [String: Any] {
        switch source {
        case .standardRange(let fullRange, _, _):
            return [
                kCVPixelBufferPixelFormatTypeKey as String: fullRange
                    ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                    : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            ]
        case .converted:
            return [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
            ]
        }
    }

    /// An upright 8-bit BGRA frame for MediaPipe.
    func uprightBGRA(from frame: CVPixelBuffer) -> CVPixelBuffer? {
        let bgra: CVPixelBuffer?
        switch source {
        case .standardRange(let fullRange, let kr, let kb):
            bgra = Self.convert(frame, fullRange: fullRange, kr: kr, kb: kb)
        case .converted:
            bgra = frame
        }
        guard let bgra else { return nil }
        return quarterTurns == 0 ? bgra : Self.rotate(bgra, quarterTurnsClockwise: quarterTurns)
    }

    // MARK: - Y'CbCr to RGB

    private static func makeBGRA(width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &buffer)
        return buffer
    }

    private static func convert(_ frame: CVPixelBuffer, fullRange: Bool, kr: Float, kb: Float) -> CVPixelBuffer? {
        guard CVPixelBufferGetPlaneCount(frame) == 2 else { return nil }
        let width = CVPixelBufferGetWidth(frame)
        let height = CVPixelBufferGetHeight(frame)
        guard let output = makeBGRA(width: width, height: height) else { return nil }

        CVPixelBufferLockBaseAddress(frame, .readOnly)
        CVPixelBufferLockBaseAddress(output, [])
        defer {
            CVPixelBufferUnlockBaseAddress(output, [])
            CVPixelBufferUnlockBaseAddress(frame, .readOnly)
        }
        guard let lumaBase = CVPixelBufferGetBaseAddressOfPlane(frame, 0),
              let chromaBase = CVPixelBufferGetBaseAddressOfPlane(frame, 1),
              let outputBase = CVPixelBufferGetBaseAddress(output) else { return nil }
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(frame, 0)
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(frame, 1)
        let chromaWidth = CVPixelBufferGetWidthOfPlane(frame, 1)
        let chromaHeight = CVPixelBufferGetHeightOfPlane(frame, 1)
        let outputStride = CVPixelBufferGetBytesPerRow(output)
        let luma = lumaBase.assumingMemoryBound(to: UInt8.self)
        let chroma = chromaBase.assumingMemoryBound(to: UInt8.self)
        let out = outputBase.assumingMemoryBound(to: UInt8.self)

        // Y' and chroma scales and offsets for the range, then
        //   R = Y + 2(1 - kr) Cr
        //   B = Y + 2(1 - kb) Cb
        //   G = (Y - kr R - kb B) / kg
        let kg = 1 - kr - kb
        var lumaScale: Float = fullRange ? 1 : 255.0 / 219.0
        var lumaOffset: Float = fullRange ? 0 : -16.0 * 255.0 / 219.0
        let chromaScale: Float = fullRange ? 1 : 255.0 / 224.0
        var redFromCr = 2 * (1 - kr) * chromaScale
        var blueFromCb = 2 * (1 - kb) * chromaScale
        var greenFromCr = -2 * kr * (1 - kr) / kg * chromaScale
        var greenFromCb = -2 * kb * (1 - kb) / kg * chromaScale
        var near: Float = 0.75
        var far: Float = 0.25
        var zero: Float = 0
        var top: Float = 255
        var minus128: Float = -128

        // Chroma rows widened to full width: centre-sited samples, so each
        // luma column takes 3/4 of its own chroma sample and 1/4 of the
        // neighbour on its side, clamped at the edges.
        func widen(row: Int, component: Int, into destination: UnsafeMutablePointer<Float>, scratch: UnsafeMutablePointer<Float>) {
            let source = chroma + row * chromaStride + component
            // scratch holds [c0, c0, c1, ... c(n-1), c(n-1)] so both neighbours exist.
            vDSP_vfltu8(source, 2, scratch + 1, 1, vDSP_Length(chromaWidth))
            vDSP_vsadd(scratch + 1, 1, &minus128, scratch + 1, 1, vDSP_Length(chromaWidth))
            scratch[0] = scratch[1]
            scratch[chromaWidth + 1] = scratch[chromaWidth]
            let evenCount = (width + 1) / 2
            let oddCount = width / 2
            vDSP_vsmsma(scratch + 1, 1, &near, scratch, 1, &far, destination, 2, vDSP_Length(evenCount))
            if oddCount > 0 {
                vDSP_vsmsma(scratch + 1, 1, &near, scratch + 2, 1, &far, destination + 1, 2, vDSP_Length(oddCount))
            }
        }

        let count = vDSP_Length(width)
        let scratch = UnsafeMutablePointer<Float>.allocate(capacity: chromaWidth + 2)
        // Two widened chroma rows per component (the one above and the one
        // below the current luma row) and working rows.
        let rows = UnsafeMutablePointer<Float>.allocate(capacity: width * 9)
        defer {
            scratch.deallocate()
            rows.deallocate()
        }
        let cbRows = [rows, rows + width]
        let crRows = [rows + 2 * width, rows + 3 * width]
        let cb = rows + 4 * width
        let cr = rows + 5 * width
        let y = rows + 6 * width
        let channel = rows + 7 * width
        let other = rows + 8 * width
        var loaded = [-1, -1]

        func load(_ chromaRow: Int, slot: Int) {
            guard loaded[slot] != chromaRow else { return }
            widen(row: chromaRow, component: 0, into: cbRows[slot], scratch: scratch)
            widen(row: chromaRow, component: 1, into: crRows[slot], scratch: scratch)
            loaded[slot] = chromaRow
        }

        for row in 0..<height {
            // Vertically the same rule: 3/4 of this row's chroma row, 1/4 of
            // the one above (even rows) or below (odd rows).
            let own = row / 2
            let neighbour = min(max(row % 2 == 0 ? own - 1 : own + 1, 0), chromaHeight - 1)
            let ownSlot = own % 2
            load(own, slot: ownSlot)
            if neighbour == own {
                cb.update(from: cbRows[ownSlot], count: width)
                cr.update(from: crRows[ownSlot], count: width)
            } else {
                load(neighbour, slot: 1 - ownSlot)
                vDSP_vsmsma(cbRows[ownSlot], 1, &near, cbRows[1 - ownSlot], 1, &far, cb, 1, count)
                vDSP_vsmsma(crRows[ownSlot], 1, &near, crRows[1 - ownSlot], 1, &far, cr, 1, count)
            }

            vDSP_vfltu8(luma + row * lumaStride, 1, y, 1, count)
            vDSP_vsmsa(y, 1, &lumaScale, &lumaOffset, y, 1, count)

            let pixel = out + row * outputStride
            func store(_ values: UnsafeMutablePointer<Float>, at offset: Int) {
                vDSP_vclip(values, 1, &zero, &top, values, 1, count)
                vDSP_vfixru8(values, 1, pixel + offset, 4, count)
            }
            // Blue, green, red, alpha.
            vDSP_vsma(cb, 1, &blueFromCb, y, 1, channel, 1, count)
            store(channel, at: 0)
            vDSP_vsma(cb, 1, &greenFromCb, y, 1, channel, 1, count)
            vDSP_vsma(cr, 1, &greenFromCr, channel, 1, other, 1, count)
            store(other, at: 1)
            vDSP_vsma(cr, 1, &redFromCr, y, 1, channel, 1, count)
            store(channel, at: 2)
        }
        // Opaque alpha.
        vDSP_vfill(&top, y, 1, count)
        for row in 0..<height {
            vDSP_vfixu8(y, 1, out + row * outputStride + 3, 4, count)
        }
        return output
    }

    // MARK: - Rotation

    /// Rotates by whole quarter turns: pixels move, none are resampled.
    private static func rotate(_ frame: CVPixelBuffer, quarterTurnsClockwise turns: Int) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(frame)
        let height = CVPixelBufferGetHeight(frame)
        let swaps = turns % 2 == 1
        guard let output = makeBGRA(width: swaps ? height : width, height: swaps ? width : height) else { return nil }
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        CVPixelBufferLockBaseAddress(output, [])
        defer {
            CVPixelBufferUnlockBaseAddress(output, [])
            CVPixelBufferUnlockBaseAddress(frame, .readOnly)
        }
        var source = vImage_Buffer(
            data: CVPixelBufferGetBaseAddress(frame),
            height: vImagePixelCount(height),
            width: vImagePixelCount(width),
            rowBytes: CVPixelBufferGetBytesPerRow(frame)
        )
        var destination = vImage_Buffer(
            data: CVPixelBufferGetBaseAddress(output),
            height: vImagePixelCount(CVPixelBufferGetHeight(output)),
            width: vImagePixelCount(CVPixelBufferGetWidth(output)),
            rowBytes: CVPixelBufferGetBytesPerRow(output)
        )
        // vImage counts quarter turns counter-clockwise.
        let constant = UInt8((4 - turns) % 4)
        var background: [UInt8] = [0, 0, 0, 255]
        let status = vImageRotate90_ARGB8888(&source, &destination, constant, &background, vImage_Flags(kvImageNoFlags))
        return status == kvImageNoError ? output : nil
    }
}
