import CoreImage
import Foundation
import Metal
import simd

/// 16-byte aligned uniform block shared identically between Swift and Metal (144 bytes).
struct ColorGradingUniforms {
    /// (exposure, contrast, highlights, shadows)
    var lightParams: SIMD4<Float>
    /// (whites, blacks, dehaze, grain)
    var toneExtraParams: SIMD4<Float>
    /// (temperature, tint, vibrance, saturation)
    var colorParams: SIMD4<Float>
    /// (vignette, 0, 0, 0)
    var effectParams: SIMD4<Float>
    /// (rOffset, gOffset, bOffset, luminanceNormalized)
    var shadowWheel: SIMD4<Float>
    /// (rOffset, gOffset, bOffset, luminanceNormalized)
    var midtoneWheel: SIMD4<Float>
    /// (rOffset, gOffset, bOffset, luminanceNormalized)
    var highlightWheel: SIMD4<Float>
    /// (applyExposureAndWB, applyToneCurve, applyColorGrading, balance)
    var flags: SIMD4<Float>
    /// (applyHSL, 0, 0, 0)
    var extraFlags: SIMD4<Float>
}

/// Single-pass 16-bit HDR Metal color grading kernel integrated into CoreImage.
/// Supports full Lightroom-grade controls:
/// Exposure, WB, Contrast, Highlights, Shadows, Whites, Blacks, Dehaze,
/// 4-Channel Tone Curve LUT, 8-Channel HSL Mixer, 3-Way Color Grading Wheels,
/// Skin-Tone-Safe Vibrance, Saturation, Optical Vignette, and Organic Film Grain.
final class MetalColorGradingKernel: CIImageProcessorKernel {
    static let lutSampleCount = 128

    private static let metalSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct ColorGradingUniforms {
        float4 lightParams;     // x: exposure, y: contrast, z: highlights, w: shadows
        float4 toneExtraParams; // x: whites, y: blacks, z: dehaze, w: grain (0..100)
        float4 colorParams;     // x: temperature, y: tint, z: vibrance, w: saturation
        float4 effectParams;    // x: vignette (-100..100)
        float4 shadowWheel;     // rgb: tint offset, w: luminance (-1..1)
        float4 midtoneWheel;    // rgb: tint offset, w: luminance (-1..1)
        float4 highlightWheel;  // rgb: tint offset, w: luminance (-1..1)
        float4 flags;           // x: applyExpWB, y: applyCurve, z: applyGrading, w: balance (-1..1)
        float4 extraFlags;      // x: applyHSL
    };

    inline float luminanceP3(float3 rgb) {
        return dot(max(rgb, float3(0.0)), float3(0.2126, 0.7152, 0.0722));
    }

    inline float sampleLUTChannel(constant float4 *lut, float v, int channel) {
        float clamped = clamp(v, 0.0, 1.0);
        float scaled = clamped * 127.0;
        int idx0 = int(floor(scaled));
        int idx1 = min(idx0 + 1, 127);
        float frac = scaled - float(idx0);
        return mix(lut[idx0][channel], lut[idx1][channel], frac);
    }

    inline float3 rgbToHSV(float3 c) {
        float maxC = max(c.r, max(c.g, c.b));
        float minC = min(c.r, min(c.g, c.b));
        float delta = maxC - minC;

        float h = 0.0;
        if (delta > 1e-5) {
            if (maxC == c.r) {
                h = 60.0 * fmod(((c.g - c.b) / delta) + 6.0, 6.0);
            } else if (maxC == c.g) {
                h = 60.0 * (((c.b - c.r) / delta) + 2.0);
            } else {
                h = 60.0 * (((c.r - c.g) / delta) + 4.0);
            }
        }
        float s = (maxC > 1e-5) ? (delta / maxC) : 0.0;
        return float3(h, s, maxC);
    }

    inline float3 hsvToRGB(float3 hsv) {
        float h = fmod(hsv.x + 360.0, 360.0) / 60.0;
        float s = clamp(hsv.y, 0.0, 1.0);
        float v = max(hsv.z, 0.0);

        float c = v * s;
        float x = c * (1.0 - fabs(fmod(h, 2.0) - 1.0));
        float m = v - c;

        float3 rgb;
        int sector = int(floor(h)) % 6;
        if (sector == 0)      rgb = float3(c, x, 0.0);
        else if (sector == 1) rgb = float3(x, c, 0.0);
        else if (sector == 2) rgb = float3(0.0, c, x);
        else if (sector == 3) rgb = float3(0.0, x, c);
        else if (sector == 4) rgb = float3(x, 0.0, c);
        else                  rgb = float3(c, 0.0, x);
        return rgb + float3(m);
    }

    inline float hashGrain(uint2 p) {
        uint n = p.x * 374761393u + p.y * 668265263u;
        n = (n ^ (n >> 13)) * 1274126177u;
        n = n ^ (n >> 16);
        return float(n & 0xFFFFu) / 65535.0;
    }

    kernel void colorGradeKernel(
        texture2d<half, access::read> inTex [[texture(0)]],
        texture2d<half, access::write> outTex [[texture(1)]],
        constant ColorGradingUniforms &u [[buffer(0)]],
        constant float4 *curveLUT [[buffer(1)]],
        constant float4 *hslParams [[buffer(2)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        uint width = outTex.get_width();
        uint height = outTex.get_height();
        if (gid.x >= width || gid.y >= height) {
            return;
        }

        half4 sample = inTex.read(gid);
        float3 rgb = float3(sample.rgb);

        float exposure   = u.lightParams.x;
        float contrast   = u.lightParams.y;
        float highlights = u.lightParams.z;
        float shadows    = u.lightParams.w;

        float whites     = u.toneExtraParams.x;
        float blacks     = u.toneExtraParams.y;
        float dehaze     = u.toneExtraParams.z;
        float grain      = u.toneExtraParams.w;

        float temperature = u.colorParams.x;
        float tint        = u.colorParams.y;
        float vibrance    = u.colorParams.z;
        float saturation  = u.colorParams.w;

        float vignette    = u.effectParams.x;

        // 1. Scene-referred linear Exposure & White Balance (for non-RAW fallback images)
        if (u.flags.x > 0.5) {
            if (fabs(exposure) > 0.001) {
                rgb *= exp2(exposure);
            }
            if (fabs(temperature) > 0.1 || fabs(tint) > 0.1) {
                float t = temperature / 100.0;
                float ti = tint / 100.0;
                float3 wbGain = float3(
                    1.0 + t * 0.24 + ti * 0.08,
                    1.0 - ti * 0.12,
                    1.0 - t * 0.24 + ti * 0.08
                );
                wbGain = max(wbGain, float3(0.2));
                float wbLuma = max(luminanceP3(wbGain), 0.001);
                rgb *= (wbGain / wbLuma);
            }
        }

        // 2. Smooth Luminance-Masked Highlights, Shadows, Whites & Blacks
        float Y = luminanceP3(rgb);
        if (Y > 1e-5 && (fabs(highlights) > 0.1 || fabs(shadows) > 0.1 || fabs(whites) > 0.1 || fabs(blacks) > 0.1)) {
            float L = pow(clamp(Y, 0.0, 2.0), 1.0 / 2.2);
            float shadowMask = pow(clamp(1.0 - L, 0.0, 1.0), 2.2);
            float highlightMask = pow(clamp(L, 0.0, 1.5), 2.0);
            float whiteMask = pow(clamp(L, 0.0, 1.5), 3.6);

            float shadowStops = (shadows / 100.0) * (shadows >= 0.0 ? 1.45 : 1.15);
            float highlightStops = (highlights / 100.0) * (highlights < 0.0 ? 1.35 : 0.75);
            float whiteStops = (whites / 100.0) * 0.90;

            rgb *= exp2(shadowStops * shadowMask + highlightStops * highlightMask + whiteStops * whiteMask);

            // Blacks point in perceptual domain (negative crushes deep blacks, positive lifts matte floor)
            if (fabs(blacks) > 0.1) {
                float3 safeRGB = max(rgb, float3(0.0));
                float3 p = pow(safeRGB, float3(1.0 / 2.2));
                float bL = clamp(dot(p, float3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
                float blackMask = pow(1.0 - bL, 3.2);
                float blackShift = (blacks / 100.0) * 0.16 * blackMask;
                p = max(p + float3(blackShift), float3(0.0));
                rgb = pow(p, float3(2.2));
            }
            Y = luminanceP3(rgb);
        }

        // 3. Dehaze (atmospheric veil removal / dreamy mist)
        if (fabs(dehaze) > 0.1) {
            float d = dehaze / 100.0;
            float3 safeRGB = max(rgb, float3(0.0));
            float3 p = pow(safeRGB, float3(1.0 / 2.2));
            if (d > 0.0) {
                // Darken atmospheric veil + add midtone contrast + restore hazy chroma
                float veil = d * 0.11;
                p = max((p - veil) / (1.0 - veil * 0.65), float3(0.0));
                float pL = dot(p, float3(0.2126, 0.7152, 0.0722));
                p = mix(float3(pL), p, 1.0 + d * 0.25);
            } else {
                // Negative dehaze: add soft atmospheric mist
                float mist = (-d) * 0.18;
                p = mix(p, float3(0.82), mist * (1.0 - p * 0.5));
            }
            rgb = pow(max(p, float3(0.0)), float3(2.2));
            Y = luminanceP3(rgb);
        }

        // 4. Hue-Preserving 18% Mid-Gray Pivot Filmic Contrast
        if (Y > 1e-5 && fabs(contrast) > 0.1) {
            float pivot = 0.18;
            float power = 1.0 + (contrast / 100.0) * 0.55;
            float contrastedY = pivot * pow(max(Y / pivot, 1e-5), power);
            if (contrast > 0.0 && contrastedY > 0.85) {
                float excess = contrastedY - 0.85;
                contrastedY = 0.85 + excess / (1.0 + excess * 0.65);
            }
            rgb *= (contrastedY / Y);
        }

        // 5. LR-style 4-Channel Tone Curve (perceptual gamma space)
        if (u.flags.y > 0.5) {
            float3 safeRGB = max(rgb, float3(0.0));
            float3 hdrExcess = max(safeRGB - float3(1.0), float3(0.0));
            float3 p = pow(min(safeRGB, float3(1.0)), float3(1.0 / 2.2));

            p.r = sampleLUTChannel(curveLUT, p.r, 3);
            p.g = sampleLUTChannel(curveLUT, p.g, 3);
            p.b = sampleLUTChannel(curveLUT, p.b, 3);

            p.r = sampleLUTChannel(curveLUT, p.r, 0);
            p.g = sampleLUTChannel(curveLUT, p.g, 1);
            p.b = sampleLUTChannel(curveLUT, p.b, 2);

            rgb = pow(max(p, float3(0.0)), float3(2.2)) + hdrExcess;
        }

        // 6. LR-style 8-Channel HSL Color Mixer (smooth angular interpolation, neutral-safe)
        if (u.extraFlags.x > 0.5) {
            float3 safeRGB = max(rgb, float3(0.0));
            float3 hdrExcess = max(safeRGB - float3(1.0), float3(0.0));
            float3 p = pow(min(safeRGB, float3(1.0)), float3(1.0 / 2.2));
            float3 hsv = rgbToHSV(p);

            float satGate = smoothstep(0.03, 0.18, hsv.y);
            if (satGate > 0.001) {
                // Anchors: Red(0), Orange(30), Yellow(60), Green(120), Aqua(180), Blue(230), Purple(275), Magenta(325)
                const float anchors[8] = { 0.0, 30.0, 60.0, 120.0, 180.0, 230.0, 275.0, 325.0 };
                float h = hsv.x;
                int idxA = 7;
                int idxB = 0;
                float t = 0.0;

                if (h >= anchors[7]) {
                    idxA = 7;
                    idxB = 0;
                    t = (h - anchors[7]) / (360.0 - anchors[7]);
                } else {
                    for (int i = 0; i < 7; i++) {
                        if (h >= anchors[i] && h < anchors[i + 1]) {
                            idxA = i;
                            idxB = i + 1;
                            t = (h - anchors[i]) / (anchors[i + 1] - anchors[i]);
                            break;
                        }
                    }
                }

                float w = smoothstep(0.0, 1.0, t);
                float4 adj = mix(hslParams[idxA], hslParams[idxB], w);

                hsv.x = fmod(hsv.x + adj.x * 30.0 * satGate + 360.0, 360.0);
                hsv.y = clamp(hsv.y * max(0.0, 1.0 + adj.y), 0.0, 1.0);
                hsv.z = clamp(hsv.z * exp2(adj.z * 0.75 * satGate), 0.0, 1.0);

                p = hsvToRGB(hsv);
                rgb = pow(max(p, float3(0.0)), float3(2.2)) + hdrExcess;
            }
        }

        // 7. LR-style 3-Way Color Grading Wheels (Shadows / Midtones / Highlights + Balance)
        if (u.flags.z > 0.5) {
            float3 safeRGB = max(rgb, float3(0.0));
            float3 p = pow(safeRGB, float3(1.0 / 2.2));
            float L = clamp(dot(p, float3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
            float b = clamp(u.flags.w, -1.0, 1.0) * 0.25;
            float Lb = clamp(L + b * L * (1.0 - L) * 2.0, 0.0, 1.0);

            float wShadow = pow(1.0 - Lb, 2.0);
            float wHighlight = pow(Lb, 2.0);
            float wMidtone = 4.0 * Lb * (1.0 - Lb);

            float3 tintDelta =
                u.shadowWheel.rgb * wShadow * 0.32 +
                u.midtoneWheel.rgb * wMidtone * 0.28 +
                u.highlightWheel.rgb * wHighlight * 0.32;

            float lumaDelta =
                (u.shadowWheel.w * wShadow +
                 u.midtoneWheel.w * wMidtone +
                 u.highlightWheel.w * wHighlight) * 0.20;

            p = max(p + tintDelta + float3(lumaDelta), float3(0.0));
            rgb = pow(p, float3(2.2));
        }

        // 8. Perceptual Saturation & Skin-Tone-Safe Vibrance
        if (fabs(saturation) > 0.1 || fabs(vibrance) > 0.1) {
            float luma = luminanceP3(rgb);
            float3 gray = float3(luma);

            if (fabs(vibrance) > 0.1) {
                float maxC = max(rgb.r, max(rgb.g, rgb.b));
                float minC = min(rgb.r, min(rgb.g, rgb.b));
                float curSat = (maxC > 1e-4) ? clamp((maxC - minC) / maxC, 0.0, 1.0) : 0.0;

                float skinProtection = 1.0;
                if (vibrance > 0.0 && rgb.r > rgb.g && rgb.g > rgb.b) {
                    float warmRatio = clamp((rgb.r - rgb.b) / max(rgb.r, 1e-4), 0.0, 1.0);
                    skinProtection = mix(1.0, 0.4, warmRatio);
                }

                float vibScale = 1.0 + (vibrance / 100.0) * (1.0 - curSat) * skinProtection * 0.85;
                rgb = mix(gray, rgb, max(0.0, vibScale));
            }

            if (fabs(saturation) > 0.1) {
                float satScale = max(0.0, 1.0 + (saturation / 100.0));
                rgb = mix(gray, rgb, satScale);
            }
        }

        // 9. Optical Radial Vignette
        if (fabs(vignette) > 0.1) {
            float2 uv = float2(float(gid.x) / max(1.0, float(width - 1)),
                               float(gid.y) / max(1.0, float(height - 1)));
            float dist = length(uv - float2(0.5, 0.5));
            float vigMask = smoothstep(0.28, 0.78, dist);
            rgb *= exp2((vignette / 100.0) * 1.9 * vigMask);
        }

        // 10. Organic Midtone-Weighted Film Grain
        if (grain > 0.1) {
            float3 safeRGB = max(rgb, float3(0.0));
            float3 p = pow(safeRGB, float3(1.0 / 2.2));
            float L = clamp(dot(p, float3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
            float midWeight = 0.25 + 0.75 * (4.0 * L * (1.0 - L));
            float n = (hashGrain(gid) - 0.5) * 2.0;
            float grainAmount = (grain / 100.0) * 0.095 * midWeight;
            p = clamp(p + float3(n * grainAmount), 0.0, 1.0);
            rgb = pow(p, float3(2.2));
        }

        outTex.write(half4(half3(rgb), sample.a), gid);
    }
    """

    private static let identityLUT: [SIMD4<Float>] = (0..<lutSampleCount).map { i in
        let v = Float(i) / Float(lutSampleCount - 1)
        return SIMD4<Float>(v, v, v, v)
    }

    private static let neutralHSL: [SIMD4<Float>] = Array(repeating: .zero, count: 8)

    private static let pipelineState: MTLComputePipelineState? = {
        guard let device = RAWProcessingEngine.shared.mtlDevice else { return nil }
        do {
            let library = try device.makeLibrary(source: metalSource, options: nil)
            guard let function = library.makeFunction(name: "colorGradeKernel") else { return nil }
            return try device.makeComputePipelineState(function: function)
        } catch {
            return nil
        }
    }()

    override class func formatForInput(at input: Int32) -> CIFormat {
        .RGBAh
    }

    override class var outputFormat: CIFormat {
        .RGBAh
    }

    override class var synchronizeInputs: Bool {
        false
    }

    override class func roi(
        forInput input: Int32,
        arguments: [String: Any]?,
        outputRect: CGRect
    ) -> CGRect {
        outputRect
    }

    override class func process(
        with inputs: [CIImageProcessorInput]?,
        arguments: [String: Any]?,
        output: CIImageProcessorOutput
    ) throws {
        guard
            let pipeline = pipelineState,
            let input = inputs?.first,
            let inputTexture = input.metalTexture,
            let outputTexture = output.metalTexture,
            let commandBuffer = output.metalCommandBuffer,
            let encoder = commandBuffer.makeComputeCommandEncoder()
        else {
            return
        }

        var uniforms = (arguments?["uniforms"] as? ColorGradingUniforms) ?? ColorGradingUniforms(
            lightParams: .zero,
            toneExtraParams: .zero,
            colorParams: .zero,
            effectParams: .zero,
            shadowWheel: .zero,
            midtoneWheel: .zero,
            highlightWheel: .zero,
            flags: .zero,
            extraFlags: .zero
        )
        let lut = (arguments?["curveLUT"] as? [SIMD4<Float>]) ?? identityLUT
        let hsl = (arguments?["hslParams"] as? [SIMD4<Float>]) ?? neutralHSL

        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(inputTexture, index: 0)
        encoder.setTexture(outputTexture, index: 1)
        encoder.setBytes(&uniforms, length: MemoryLayout<ColorGradingUniforms>.stride, index: 0)
        lut.withUnsafeBytes { rawBuf in
            if let base = rawBuf.baseAddress {
                encoder.setBytes(base, length: rawBuf.count, index: 1)
            }
        }
        hsl.withUnsafeBytes { rawBuf in
            if let base = rawBuf.baseAddress {
                encoder.setBytes(base, length: rawBuf.count, index: 2)
            }
        }

        let w = pipeline.threadExecutionWidth
        let h = max(1, pipeline.maxTotalThreadsPerThreadgroup / w)
        let threadsPerGroup = MTLSize(width: w, height: h, depth: 1)
        let threadsPerGrid = MTLSize(
            width: outputTexture.width,
            height: outputTexture.height,
            depth: 1
        )
        encoder.dispatchThreads(threadsPerGrid, threadsPerThreadgroup: threadsPerGroup)
        encoder.endEncoding()
    }

    static func apply(
        to image: CIImage,
        parameters: EditParameters,
        applyExposureAndWB: Bool
    ) -> CIImage {
        guard pipelineState != nil else { return image }

        let extent = image.extent
        guard !extent.isEmpty, !extent.isInfinite else { return image }

        let shadowRGB = parameters.colorGrading.shadows.rgbOffset()
        let midtoneRGB = parameters.colorGrading.midtones.rgbOffset()
        let highlightRGB = parameters.colorGrading.highlights.rgbOffset()

        let hasCurve = parameters.toneCurve.isModified
        let hasGrading = parameters.colorGrading.isModified
        let hasHSL = parameters.hsl.isModified

        let uniforms = ColorGradingUniforms(
            lightParams: SIMD4<Float>(
                Float(parameters.exposure),
                Float(parameters.contrast),
                Float(parameters.highlights),
                Float(parameters.shadows)
            ),
            toneExtraParams: SIMD4<Float>(
                Float(parameters.whites),
                Float(parameters.blacks),
                Float(parameters.dehaze),
                Float(parameters.grain)
            ),
            colorParams: SIMD4<Float>(
                Float(parameters.temperature),
                Float(parameters.tint),
                Float(parameters.vibrance),
                Float(parameters.saturation)
            ),
            effectParams: SIMD4<Float>(
                Float(parameters.vignette),
                0, 0, 0
            ),
            shadowWheel: SIMD4<Float>(
                shadowRGB.x, shadowRGB.y, shadowRGB.z,
                Float(parameters.colorGrading.shadows.luminance / 100.0)
            ),
            midtoneWheel: SIMD4<Float>(
                midtoneRGB.x, midtoneRGB.y, midtoneRGB.z,
                Float(parameters.colorGrading.midtones.luminance / 100.0)
            ),
            highlightWheel: SIMD4<Float>(
                highlightRGB.x, highlightRGB.y, highlightRGB.z,
                Float(parameters.colorGrading.highlights.luminance / 100.0)
            ),
            flags: SIMD4<Float>(
                applyExposureAndWB ? 1.0 : 0.0,
                hasCurve ? 1.0 : 0.0,
                hasGrading ? 1.0 : 0.0,
                Float(parameters.colorGrading.balance / 100.0)
            ),
            extraFlags: SIMD4<Float>(
                hasHSL ? 1.0 : 0.0,
                0, 0, 0
            )
        )

        let lut: [SIMD4<Float>]
        if hasCurve {
            let mLUT = parameters.toneCurve.master.buildLUT(count: lutSampleCount)
            let rLUT = parameters.toneCurve.red.buildLUT(count: lutSampleCount)
            let gLUT = parameters.toneCurve.green.buildLUT(count: lutSampleCount)
            let bLUT = parameters.toneCurve.blue.buildLUT(count: lutSampleCount)
            lut = (0..<lutSampleCount).map { i in
                SIMD4<Float>(rLUT[i], gLUT[i], bLUT[i], mLUT[i])
            }
        } else {
            lut = identityLUT
        }

        let hsl = hasHSL ? parameters.hsl.metalBufferArray() : neutralHSL

        do {
            return try apply(
                withExtent: extent,
                inputs: [image],
                arguments: [
                    "uniforms": uniforms,
                    "curveLUT": lut,
                    "hslParams": hsl
                ]
            )
        } catch {
            return image
        }
    }
}
