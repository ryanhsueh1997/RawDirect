import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UIKit
import XCTest
@testable import RawDirect

final class RawDirectTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RawDirectTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        ThumbnailLoader.shared.clearCache()
    }

    override func tearDownWithError() throws {
        ThumbnailLoader.shared.clearCache()
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // MARK: - Unit Tests

    func testEditParametersDefaultAndReset() {
        var params = EditParameters.default
        XCTAssertFalse(params.isModified)
        XCTAssertEqual(params.exposure, 0.0)
        XCTAssertEqual(params.temperature, 0.0)
        XCTAssertEqual(params.tint, 0.0)
        XCTAssertEqual(params.contrast, 0.0)
        XCTAssertEqual(params.highlights, 0.0)
        XCTAssertEqual(params.shadows, 0.0)
        XCTAssertEqual(params.saturation, 0.0)
        XCTAssertEqual(params.vibrance, 0.0)

        params.exposure = 1.25
        params.temperature = 40
        params.tint = -20
        params.contrast = 30
        params.highlights = -50
        params.shadows = 45
        params.saturation = 25
        params.vibrance = 60
        XCTAssertTrue(params.isModified)

        params.reset()
        XCTAssertFalse(params.isModified)
        XCTAssertEqual(params, .default)
    }

    func testSupportedRAWExtensions() {
        let supported = ExternalStorageManager.supportedRAWExtensions
        XCTAssertTrue(supported.contains("arw"))
        XCTAssertTrue(supported.contains("dng"))
        XCTAssertTrue(supported.contains("cr3"))
        XCTAssertTrue(supported.contains("nef"))
        XCTAssertTrue(supported.contains("raf"))
        XCTAssertFalse(supported.contains("jpg"))
        XCTAssertFalse(supported.contains("png"))
        XCTAssertFalse(supported.contains("txt"))
    }

    // MARK: - Integration Tests

    func testThumbnailLoaderExtractionAndCaching() async throws {
        let imageURL = tempDir.appendingPathComponent("sample_large.jpg")
        try createTestJPEG(at: imageURL, width: 1200, height: 800)

        XCTAssertNil(ThumbnailLoader.shared.cachedThumbnail(for: imageURL))

        let thumbnail = await ThumbnailLoader.shared.thumbnail(for: imageURL, maxPixelSize: 400)
        let unwrapped = try XCTUnwrap(thumbnail, "Thumbnail should be extracted via ImageIO")

        let maxDimension = max(unwrapped.size.width * unwrapped.scale, unwrapped.size.height * unwrapped.scale)
        XCTAssertLessThanOrEqual(maxDimension, 400.0)
        XCTAssertGreaterThan(maxDimension, 0.0)

        let cached = ThumbnailLoader.shared.cachedThumbnail(for: imageURL)
        XCTAssertNotNil(cached, "Thumbnail should be stored in NSCache")
    }

    func testColorPipelinePreservesExactExtent() throws {
        let engine = RAWProcessingEngine.shared
        let originalRect = CGRect(x: 0, y: 0, width: 640, height: 480)
        let base = CIImage(color: CIColor(red: 0.45, green: 0.5, blue: 0.55)).cropped(to: originalRect)

        // Test heavy adjustments with negative highlights
        var paramsA = EditParameters.default
        paramsA.exposure = 1.5
        paramsA.temperature = 75
        paramsA.tint = -35
        paramsA.contrast = 60
        paramsA.highlights = -80
        paramsA.shadows = 70
        paramsA.saturation = 40
        paramsA.vibrance = 50

        let outA = try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: base, parameters: paramsA))
        XCTAssertEqual(outA.extent, originalRect, "Output extent must stay locked so preview never jumps")

        // Test positive highlights via toneCurve
        var paramsB = EditParameters.default
        paramsB.highlights = 80
        paramsB.shadows = -50
        let outB = try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: base, parameters: paramsB))
        XCTAssertEqual(outB.extent, originalRect, "Positive highlights must preserve exact extent")
    }

    func testExposureTemperatureAndSaturationDirections() throws {
        let engine = RAWProcessingEngine.shared
        let rect = CGRect(x: 0, y: 0, width: 64, height: 64)
        let neutralGray = CIImage(color: CIColor(red: 0.4, green: 0.4, blue: 0.4)).cropped(to: rect)

        // 1. Exposure direction: +1 EV > 0 EV > -1 EV
        var brightParams = EditParameters.default
        brightParams.exposure = 1.0
        var darkParams = EditParameters.default
        darkParams.exposure = -1.0

        let basePixel = sampleRGBA(neutralGray, context: engine.ciContext)
        let brightPixel = sampleRGBA(try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: neutralGray, parameters: brightParams)), context: engine.ciContext)
        let darkPixel = sampleRGBA(try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: neutralGray, parameters: darkParams)), context: engine.ciContext)

        XCTAssertGreaterThan(brightPixel.r, basePixel.r, "+1 EV should brighten image")
        XCTAssertLessThan(darkPixel.r, basePixel.r, "-1 EV should darken image")

        // 2. Temperature direction: +80 = warmer (R > B), -80 = cooler (B > R)
        var warmParams = EditParameters.default
        warmParams.temperature = 80
        var coolParams = EditParameters.default
        coolParams.temperature = -80

        let warmPixel = sampleRGBA(try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: neutralGray, parameters: warmParams)), context: engine.ciContext)
        let coolPixel = sampleRGBA(try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: neutralGray, parameters: coolParams)), context: engine.ciContext)

        XCTAssertGreaterThan(warmPixel.r, warmPixel.b, "Positive temperature should warm image (R > B)")
        XCTAssertGreaterThan(coolPixel.b, coolPixel.r, "Negative temperature should cool image (B > R)")

        // 3. Saturation -100 = monochrome (R == G == B)
        let vividColor = CIImage(color: CIColor(red: 0.8, green: 0.3, blue: 0.2)).cropped(to: rect)
        var monoParams = EditParameters.default
        monoParams.saturation = -100
        let monoPixel = sampleRGBA(try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: vividColor, parameters: monoParams)), context: engine.ciContext)
        XCTAssertLessThanOrEqual(abs(Int(monoPixel.r) - Int(monoPixel.g)), 2, "-100 saturation should be grayscale")
        XCTAssertLessThanOrEqual(abs(Int(monoPixel.g) - Int(monoPixel.b)), 2, "-100 saturation should be grayscale")
    }

    func testMetalEngineAndJPEGPipeline() throws {
        let engine = RAWProcessingEngine.shared
        XCTAssertNotNil(engine.mtlDevice, "Physical iPhone should have a Metal device")

        let jpegData: Data = try autoreleasepool {
            let baseImage = CIImage(color: CIColor(red: 0.4, green: 0.5, blue: 0.6))
                .cropped(to: CGRect(x: 0, y: 0, width: 800, height: 600))

            var params = EditParameters.default
            params.exposure = 0.5
            params.contrast = 20
            params.vibrance = 30

            let output = try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: baseImage, parameters: params))
            let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
            let options: [CIImageRepresentationOption: Any] = [
                CIImageRepresentationOption(
                    rawValue: kCGImageDestinationLossyCompressionQuality as String
                ): 0.92
            ]

            return try XCTUnwrap(
                engine.ciContext.jpegRepresentation(of: output, colorSpace: colorSpace, options: options),
                "CIContext should encode Display P3 JPEG data"
            )
        }

        XCTAssertGreaterThan(jpegData.count, 1000)
        XCTAssertEqual(jpegData[0], 0xFF)
        XCTAssertEqual(jpegData[1], 0xD8)
    }

    func testToneCurveLUTAndMetalRendering() throws {
        // Identity curve LUT check
        let idLUT = ToneCurveChannel.identity.buildLUT(count: 128)
        XCTAssertEqual(idLUT.count, 128)
        XCTAssertEqual(idLUT.first ?? -1, 0.0, accuracy: 0.001)
        XCTAssertEqual(idLUT.last ?? -1, 1.0, accuracy: 0.001)
        XCTAssertEqual(idLUT[64], Float(64.0 / 127.0), accuracy: 0.01)

        // Lifted midtone curve should brighten mid-gray pixel on GPU
        let engine = RAWProcessingEngine.shared
        let rect = CGRect(x: 0, y: 0, width: 64, height: 64)
        let midGray = CIImage(color: CIColor(red: 0.35, green: 0.35, blue: 0.35)).cropped(to: rect)

        var params = EditParameters.default
        params.toneCurve.master.points[2].y = 0.72 // lift midtone point

        let output = try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: midGray, parameters: params))
        XCTAssertEqual(output.extent, rect)

        let before = sampleRGBA(midGray, context: engine.ciContext)
        let after = sampleRGBA(output, context: engine.ciContext)
        XCTAssertGreaterThan(after.r, before.r + 15, "Lifted Tone Curve should brighten midtones")
    }

    func testColorGradingWheels() throws {
        let engine = RAWProcessingEngine.shared
        let rect = CGRect(x: 0, y: 0, width: 64, height: 64)

        // Shadows blue tint (hue = 220°) on dark gray
        let darkGray = CIImage(color: CIColor(red: 0.08, green: 0.08, blue: 0.08)).cropped(to: rect)
        var shadowParams = EditParameters.default
        shadowParams.colorGrading.shadows = ColorWheelValue(hue: 220, saturation: 0.85, luminance: 0)
        let darkOut = try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: darkGray, parameters: shadowParams))
        let darkPixel = sampleRGBA(darkOut, context: engine.ciContext)
        XCTAssertGreaterThan(darkPixel.b, darkPixel.r, "Blue shadow wheel should tint shadows blue (B > R)")

        // Highlights warm amber tint (hue = 35°) on bright gray
        let brightGray = CIImage(color: CIColor(red: 0.75, green: 0.75, blue: 0.75)).cropped(to: rect)
        var highlightParams = EditParameters.default
        highlightParams.colorGrading.highlights = ColorWheelValue(hue: 35, saturation: 0.85, luminance: 0)
        let brightOut = try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: brightGray, parameters: highlightParams))
        let brightPixel = sampleRGBA(brightOut, context: engine.ciContext)
        XCTAssertGreaterThan(brightPixel.r, brightPixel.b, "Warm highlight wheel should tint highlights warm (R > B)")
    }

    func testHSLColorMixerSelectiveTargeting() throws {
        let engine = RAWProcessingEngine.shared
        let rect = CGRect(x: 0, y: 0, width: 64, height: 64)

        // Pure blue sky patch vs neutral gray patch
        let skyBlue = CIImage(color: CIColor(red: 0.15, green: 0.35, blue: 0.85)).cropped(to: rect)
        let neutralGray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: rect)

        var params = EditParameters.default
        params.hsl[.blue].saturation = -100
        params.hsl[.blue].luminance = -80

        let blueBefore = sampleRGBA(skyBlue, context: engine.ciContext)
        let blueAfter = sampleRGBA(try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: skyBlue, parameters: params)), context: engine.ciContext)
        // Blue should become much darker & desaturated
        XCTAssertLessThan(blueAfter.b, blueBefore.b - 25, "Blue HSL luminance/saturation drop should darken blue")
        XCTAssertLessThanOrEqual(abs(Int(blueAfter.b) - Int(blueAfter.r)), 8, "Blue saturation -100 should desaturate blue")

        // Neutral gray should stay unaffected thanks to saturation gate
        let grayBefore = sampleRGBA(neutralGray, context: engine.ciContext)
        let grayAfter = sampleRGBA(try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: neutralGray, parameters: params)), context: engine.ciContext)
        XCTAssertLessThanOrEqual(abs(Int(grayAfter.r) - Int(grayBefore.r)), 2, "HSL must not distort neutral grays")
    }

    func testEffectsClarityDehazeVignettePreservesExtent() throws {
        let engine = RAWProcessingEngine.shared
        let rect = CGRect(x: 0, y: 0, width: 256, height: 256)
        let base = CIImage(color: CIColor(red: 0.4, green: 0.5, blue: 0.6)).cropped(to: rect)

        var params = EditParameters.default
        params.whites = 35
        params.blacks = -25
        params.texture = 45
        params.clarity = 60
        params.dehaze = 40
        params.vignette = -50
        params.grain = 30
        params.sharpening = 50

        let out = try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: base, parameters: params))
        XCTAssertEqual(out.extent, rect, "All spatial & Metal effects must preserve exact image extent")

        // Negative clarity/texture path (dreamy glow / skin smooth)
        params.clarity = -60
        params.texture = -50
        let outSoft = try XCTUnwrap(engine.applyStandardImagePipeline(baseImage: base, parameters: params))
        XCTAssertEqual(outSoft.extent, rect, "Negative clarity/texture must preserve exact image extent")
    }

    func testBakeToHDRTexturePreservesOrientation() throws {
        let engine = RAWProcessingEngine.shared
        // Top half (y = 32..64 in CoreImage bottom-left coords) = RED, bottom half (y = 0..32) = BLUE
        let bottomBlue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 32))
        let topRed = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 32, width: 64, height: 32))
        let combined = topRed.composited(over: bottomBlue).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))

        let baked = try XCTUnwrap(engine.bakeToHDRTexture(combined))
        XCTAssertEqual(baked.image.extent, CGRect(x: 0, y: 0, width: 64, height: 64))

        // Sample bottom (y=8) -> must still be BLUE, top (y=56) -> must still be RED
        var bottomPx = [UInt8](repeating: 0, count: 4)
        var topPx = [UInt8](repeating: 0, count: 4)
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        engine.ciContext.render(baked.image, toBitmap: &bottomPx, rowBytes: 4, bounds: CGRect(x: 32, y: 8, width: 1, height: 1), format: .RGBA8, colorSpace: srgb)
        engine.ciContext.render(baked.image, toBitmap: &topPx, rowBytes: 4, bounds: CGRect(x: 32, y: 56, width: 1, height: 1), format: .RGBA8, colorSpace: srgb)

        XCTAssertGreaterThan(bottomPx[2], 200, "Bottom half must remain blue (not flipped)")
        XCTAssertGreaterThan(topPx[0], 200, "Top half must remain red (not flipped)")
    }

    func testPhotoMetadataFormattingAndHistogram() throws {
        // Write a REAL JPEG with embedded TIFF + EXIF metadata and verify ImageIO extraction!
        let exifURL = tempDir.appendingPathComponent("sony_exif_test.jpg")
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 80))
        let uiImage = renderer.image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        }
        let cgImage = try XCTUnwrap(uiImage.cgImage)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(exifURL as CFURL, "public.jpeg" as CFString, 1, nil))
        let props: [String: Any] = [
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "SONY",
                kCGImagePropertyTIFFModel as String: "ILCE-7M4"
            ],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifLensModel as String: "FE 35mm F1.4 GM",
                kCGImagePropertyExifFocalLength as String: 35.0,
                kCGImagePropertyExifFNumber as String: 1.4,
                kCGImagePropertyExifExposureTime as String: 0.002,
                kCGImagePropertyExifISOSpeedRatings as String: [400],
                kCGImagePropertyExifDateTimeOriginal as String: "2026:12:06 22:15:00"
            ]
        ]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let fileData = try Data(contentsOf: exifURL)
        let meta = PhotoMetadata.extract(from: fileData, utiHint: "public.jpeg")

        XCTAssertEqual(meta.formattedCamera, "SONY ILCE-7M4")
        XCTAssertEqual(meta.lensModel, "FE 35mm F1.4 GM")
        XCTAssertEqual(meta.formattedFocalLength, "35mm")
        XCTAssertEqual(meta.formattedAperture, "f/1.4")
        XCTAssertEqual(meta.formattedShutter, "1/500s")
        XCTAssertEqual(meta.formattedISO, "400")
        XCTAssertEqual(meta.captureDate, "2026/12/06 22:15:00")

        let redImage = CIImage(color: CIColor(red: 0.9, green: 0.1, blue: 0.1))
            .cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        let hist = RAWProcessingEngine.shared.computeHistogram(for: redImage, binCount: 64)
        XCTAssertEqual(hist.red.count, 64)
        let redHighEnergy = hist.red[48..<64].reduce(0, +)
        let blueLowEnergy = hist.blue[0..<16].reduce(0, +)
        XCTAssertGreaterThan(redHighEnergy, 0.5, "Bright red image should peak in high Red bins")
        XCTAssertGreaterThan(blueLowEnergy, 0.5, "Bright red image should peak in low Blue bins")
    }

    func testAutoEnhanceBrightensDarkAndRecoversBright() {
        let engine = RAWProcessingEngine.shared
        let rect = CGRect(x: 0, y: 0, width: 64, height: 64)

        // Underexposed dark photo -> Auto should boost exposure & shadows
        let darkImage = CIImage(color: CIColor(red: 0.04, green: 0.04, blue: 0.04)).cropped(to: rect)
        let darkAuto = engine.computeAutoParameters(for: darkImage)
        XCTAssertGreaterThan(darkAuto.exposure, 0.2, "Auto should brighten underexposed image")
        XCTAssertGreaterThan(darkAuto.shadows, 10.0, "Auto should lift crushed shadows")

        // Overexposed bright photo -> Auto should lower exposure & recover highlights
        let brightImage = CIImage(color: CIColor(red: 0.96, green: 0.96, blue: 0.96)).cropped(to: rect)
        let brightAuto = engine.computeAutoParameters(for: brightImage)
        XCTAssertLessThan(brightAuto.exposure, -0.2, "Auto should darken overexposed image")
        XCTAssertLessThan(brightAuto.highlights, -10.0, "Auto should pull down clipped highlights")
    }

    @MainActor
    func testExternalStorageDeleteRemovesFile() async throws {
        let fileURL = tempDir.appendingPathComponent("DSC00999.ARW")
        try Data("fake-arw".utf8).write(to: fileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        let item = RAWPhotoItem(
            url: fileURL,
            fileName: "DSC00999.ARW",
            fileExtension: "ARW",
            fileSize: 8,
            creationDate: Date()
        )
        let manager = ExternalStorageManager()
        let result = await manager.deletePhotos([item])

        XCTAssertEqual(result.failedCount, 0)
        XCTAssertTrue(result.deletedURLs.contains(fileURL))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path), "Deleted RAW file must be removed from disk")
    }

    func testCropAspectRatioRotateAndStraighten() {
        let engine = RAWProcessingEngine.shared
        let landscape = CIImage(color: CIColor(red: 0.4, green: 0.6, blue: 0.8))
            .cropped(to: CGRect(x: 0, y: 0, width: 600, height: 400))

        // 1:1 Square crop -> 400 x 400
        var squareCrop = CropParameters.identity
        squareCrop.aspectRatio = .ratio1x1
        let squareOut = engine.applyCropAndGeometry(to: landscape, crop: squareCrop)
        XCTAssertEqual(squareOut.extent.width, 400, accuracy: 1.0)
        XCTAssertEqual(squareOut.extent.height, 400, accuracy: 1.0)

        // 90° rotation -> 400 x 600
        var rotCrop = CropParameters.identity
        rotCrop.rotateRight90()
        let rotOut = engine.applyCropAndGeometry(to: landscape, crop: rotCrop)
        XCTAssertEqual(rotOut.extent.width, 400, accuracy: 1.0)
        XCTAssertEqual(rotOut.extent.height, 600, accuracy: 1.0)

        // 15° horizon straighten -> inscribed rect with preserved 3:2 ratio and smaller bounds (no black corners)
        var tiltCrop = CropParameters.identity
        tiltCrop.straightenAngle = 15.0
        let tiltOut = engine.applyCropAndGeometry(to: landscape, crop: tiltCrop)
        XCTAssertLessThan(tiltOut.extent.width, 600)
        XCTAssertGreaterThan(tiltOut.extent.width, 300)
        let ratio = tiltOut.extent.width / tiltOut.extent.height
        XCTAssertEqual(ratio, 1.5, accuracy: 0.03)

        // Vertical & Horizontal Perspective correction -> valid non-empty finite rect
        var perspCrop = CropParameters.identity
        perspCrop.verticalPerspective = 25.0
        perspCrop.horizontalPerspective = -15.0
        let perspOut = engine.applyCropAndGeometry(to: landscape, crop: perspCrop)
        XCTAssertFalse(perspOut.extent.isEmpty)
        XCTAssertFalse(perspOut.extent.isInfinite)
        XCTAssertGreaterThan(perspOut.extent.width, 100)
        XCTAssertGreaterThan(perspOut.extent.height, 100)
    }

    // MARK: - Helpers

    private func sampleRGBA(_ image: CIImage, context: CIContext) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        context.render(
            image,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 16, y: 16, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: colorSpace
        )
        return (pixel[0], pixel[1], pixel[2], pixel[3])
    }

    private func createTestJPEG(at url: URL, width: Int, height: Int) throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
        let image = renderer.image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.systemYellow.setFill()
            ctx.fill(CGRect(x: 100, y: 100, width: width - 200, height: height - 200))
        }
        let data = try XCTUnwrap(image.jpegData(compressionQuality: 0.9))
        try data.write(to: url)
    }
}
