//
//  NVProbeMain.swift
//  NV 编解码探针子进程（2026-12-11，按《N卡编解码测试流程》文档复刻）
//
//  启动方式：主程序二进制带 --nvprobe 参数（HealthCheckEngine 通过
//  Bundle.main.executableURL + runTool 拉起，stdout 输出 KEY=VALUE 行，跑完即退）。
//
//  为什么放子进程：dlopen libnvencvt + NVEncVT_Register(1100) 会把 NVENC 编码器
//  注册进进程级 VT 编码器表（无反注册 API）——放主进程会永久改变 app 全局的
//  编码选路；体检跑完就退的子进程天然隔离。
//
//  探针口径（全部真机实测过，勿回退）：
//  · 引导顺序照 vp9probe4.m：MTLCopyAllDevices().last 拿 NVIDIA 设备（default
//    device 是 Intel，整个引导会哑掉）→ RTLD_LAZY dlopen NVMTLDriver plugin
//    → 跑 3 秒 runloop 等注册。
//  · NVENC 五步法（encprobe.m）：dlopen libnvencvt → NVEncVT_Register(1100)
//    强制注册（TU10x 默认 decoders-only）→ 查注册表 org.nvenc.videoencoder.*
//    → legacy 签名建会话（RequireHW + EncoderID）→ 高熵噪声帧编码。
//  · 噪声帧：低熵（渐变/纯色）帧会被 NVENC 压到几十字节导致误判失败；
//    C 的 (uint8_t) 隐式截断在 Swift 必须 UInt8(truncatingIfNeeded:)，
//    直接 UInt8(...) 溢出即 SIGILL（实测踩过）。
//  · 裸 CMBlockBuffer 包内存喂编码必崩，输入只用 CVPixelBuffer。
//  · 解码探针（VP9/VP8/MPEG2/VC1）：裸格式描述 + RequireHW 建 session，
//    CREATED = 该格式硬解链路通；H.264/HEVC 不走此探针（其解码器注册在
//    VTDecoderXPCService 侧，进程内探针测不到）——用真实码流往返验证。
//  · VC1 例外：NVDEC 的 VC-1 会话启动要求 SampleDescriptionExtensionAtoms
//    里带合法 dvc1（VC-1 Advanced sequence header），裸描述会报 no dvc1 atom
//    并返回 -12910，导致体检误判成 CPU 解码。
//

import Foundation
import Metal
import VideoToolbox
import CoreMedia
import CoreVideo

enum NVProbeMain {

    static func run() {
        // 与 vp9probe4.m 完全一致的引导顺序
        let nvidia = MTLCopyAllDevices().last
        print("GPU=\(nvidia.map { $0.name } ?? "none")")
        let bundleDir = "/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS"
        let h = dlopen(bundleDir + "/NVMTLDriver", RTLD_LAZY)
        print("PLUGIN=\(h != nil ? "ok" : "fail")")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 3.0))

        // ── 解码会话探针（逐格式，文档 §三口径）──
        decProbe(kCMVideoCodecType_VP9, key: "VP9_DEC")
        decProbe(FourCC("vp08"), key: "VP8_DEC")
        decProbe(kCMVideoCodecType_MPEG2Video, key: "MPEG2_DEC")
        decProbe(FourCC("vc-1"), key: "VC1_DEC", extensions: vc1Extensions)

        // ── NVENC 注册 + 编→解真实往返（H.264 / HEVC，文档 §四口径）──
        let hv = dlopen(bundleDir + "/libnvencvt.dylib", RTLD_NOW)
        guard let hv, let sym = dlsym(hv, "NVEncVT_Register") else {
            print("NVENC_REG=fail reason=libnvencvt dlopen/dlsym 失败")
            return
        }
        typealias RegFn = @convention(c) (Int32) -> Int32
        let reg = unsafeBitCast(sym, to: RegFn.self)
        let regRet = reg(1100)
        var ids: [String] = []
        if regRet == 0 {
            var list: CFArray?
            if VTCopyVideoEncoderList(nil, &list) == noErr,
               let arr = list as? [[CFString: Any]] {
                ids = arr.compactMap { $0[kVTVideoEncoderList_EncoderID] as? String }
                    .filter { $0.contains("nvenc") && !$0.contains(":") }
            }
        }
        print("NVENC_REG=\(ids.isEmpty ? "none" : "ok") ret=\(regRet) ids=\(ids.isEmpty ? "-" : ids.joined(separator: ","))")

        if !ids.isEmpty {
            roundtrip(kCMVideoCodecType_H264, label: "H264", encID: "org.nvenc.videoencoder.avc")
            roundtrip(kCMVideoCodecType_HEVC, label: "HEVC", encID: "org.nvenc.videoencoder.hevc")
        }
        fflush(stdout)
    }

    // MARK: 解码会话探针（CREATED = 硬解链路通）

    /// 1920×1080 VC-1 Advanced 的 dvc1 样本描述扩展（sequence header + entry point）。
    private static let vc1Extensions: CFDictionary = {
        let atom: [String: Any] = ["dvc1": Data([
            0xC6, 0x60, 0x04, 0x00, 0x00, 0x00, 0x1D, 0x00, 0x00, 0x01, 0x0F, 0xDB, 0xFE, 0x3B,
            0xF2, 0x1B, 0xCA, 0x3B, 0xF8, 0x86, 0xF1, 0x80, 0xC9, 0x0A, 0x2C, 0xB5, 0x6F, 0x27,
            0x04, 0x00, 0x00, 0x01, 0x0E, 0x5A, 0xDF, 0xF8, 0x40,
        ])]
        return [kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: atom as CFDictionary] as CFDictionary
    }()

    private static func decProbe(_ codec: CMVideoCodecType, key: String,
                                 extensions: CFDictionary? = nil) {
        var fmt: CMVideoFormatDescription?
        let fs = CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault, codecType: codec,
            width: 1920, height: 1080, extensions: extensions, formatDescriptionOut: &fmt)
        guard fs == noErr, let f = fmt else {
            print("\(key)=FAILED reason=fmt \(fs)"); return
        }
        let spec: [CFString: Any] = [
            kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: true,
            kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: true,
        ]
        var cb = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: nil, decompressionOutputRefCon: nil)
        var sess: VTDecompressionSession?
        let s = VTDecompressionSessionCreate(allocator: kCFAllocatorDefault,
            formatDescription: f, decoderSpecification: spec as CFDictionary,
            imageBufferAttributes: nil, outputCallback: &cb, decompressionSessionOut: &sess)
        print("\(key)=\(s == noErr ? "CREATED" : "FAILED(\(s))")")
        if s == noErr, let sess {
            VTDecompressionSessionInvalidate(sess)
        }
    }

    // MARK: NVENC 编→解真实往返（噪声帧，判据 frames/bytes/hw 三指标）
    private static func roundtrip(_ codec: CMVideoCodecType, label: String, encID: String) {
        final class EncBox { var bufs: [CMSampleBuffer] = [] }
        final class DecBox { var frames = 0 }
        let box = EncBox()
        var encSession: VTCompressionSession?
        let spec: [CFString: Any] = [
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true,
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true,
            kVTVideoEncoderSpecification_EncoderID: encID,
            kCVPixelBufferPixelFormatTypeKey: Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
        ]
        let rc = Unmanaged.passUnretained(box).toOpaque()
        let encStatus = VTCompressionSessionCreate(allocator: nil, width: 1920, height: 1080,
            codecType: codec, encoderSpecification: spec as CFDictionary,
            imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: { refcon, _, status, _, sb in
                guard let refcon, status == noErr, let sb, CMSampleBufferDataIsReady(sb) else { return }
                Unmanaged<EncBox>.fromOpaque(refcon).takeUnretainedValue().bufs.append(sb)
            }, refcon: rc, compressionSessionOut: &encSession)
        guard encStatus == noErr, let enc = encSession else {
            print("\(label)_ENC=fail reason=session osstatus=\(encStatus)")
            return
        }
        for i in 0..<10 {
            var pbOut: CVPixelBuffer?
            CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &pbOut)
            guard let pb = pbOut else { continue }
            CVPixelBufferLockBaseAddress(pb, [])
            let h = CVPixelBufferGetHeight(pb)
            let ys = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self)
            // 高熵噪声帧（文档 §四 坑 8；UInt8 必须 truncating，溢出即崩）
            for k in 0..<(h * ys) {
                y[k] = UInt8(truncatingIfNeeded: (UInt32(k) &* 2654435761 &+ UInt32(i) &* 40503) >> 13)
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            _ = VTCompressionSessionEncodeFrame(enc, imageBuffer: pb,
                presentationTimeStamp: CMTime(value: CMTimeValue(i), timescale: 30),
                duration: CMTime(value: 1, timescale: 30), frameProperties: nil,
                sourceFrameRefcon: nil, infoFlagsOut: nil)
        }
        VTCompressionSessionCompleteFrames(enc, untilPresentationTimeStamp: CMTime(value: 1000, timescale: 30))
        Thread.sleep(forTimeInterval: 0.5)
        var hw: Unmanaged<CFBoolean>?
        VTSessionCopyProperty(enc, key: kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder,
                              allocator: nil, valueOut: &hw)
        let bytes = box.bufs.reduce(0) { $0 + CMSampleBufferGetTotalSampleSize($1) }
        let hwFlag = hw.map { CFBooleanGetValue($0.takeRetainedValue()) } ?? false
        print("\(label)_ENC=\(box.bufs.count > 0 && hwFlag && bytes > 10_000 ? "pass" : "fail") frames=\(box.bufs.count) bytes=\(bytes) hw=\(hwFlag)")
        fflush(stdout)

        // 解码：NVENC 产出的真实码流逐帧解（系统默认选路，libnvdec 评分更高）
        guard let first = box.bufs.first, let fmt = CMSampleBufferGetFormatDescription(first) else {
            print("\(label)_DEC=fail reason=无码流"); return
        }
        let decBox = DecBox()
        var decSession: VTDecompressionSession?
        let drc = Unmanaged.passUnretained(decBox).toOpaque()
        var cb = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: { refcon, _, status, _, _, _, _ in
                guard let refcon, status == noErr else { return }
                Unmanaged<DecBox>.fromOpaque(refcon).takeUnretainedValue().frames += 1
            }, decompressionOutputRefCon: drc)
        let decStatus = VTDecompressionSessionCreate(allocator: nil, formatDescription: fmt,
            decoderSpecification: nil, imageBufferAttributes: nil,
            outputCallback: &cb, decompressionSessionOut: &decSession)
        guard decStatus == noErr, let dec = decSession else {
            print("\(label)_DEC=fail reason=session osstatus=\(decStatus)"); return
        }
        var dhw: Unmanaged<CFBoolean>?
        VTSessionCopyProperty(dec, key: kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,
                              allocator: nil, valueOut: &dhw)
        var info = VTDecodeInfoFlags()
        for sb in box.bufs {
            _ = VTDecompressionSessionDecodeFrame(dec, sampleBuffer: sb,
                flags: VTDecodeFrameFlags(), frameRefcon: nil, infoFlagsOut: &info)
        }
        VTDecompressionSessionWaitForAsynchronousFrames(dec)
        let dhwFlag = dhw.map { CFBooleanGetValue($0.takeRetainedValue()) } ?? false
        print("\(label)_DEC=\(decBox.frames == box.bufs.count && dhwFlag ? "pass" : "fail") encoded=\(box.bufs.count) decoded=\(decBox.frames) usingHW=\(dhwFlag)")
        fflush(stdout)
    }

    private static func FourCC(_ s: String) -> CMVideoCodecType {
        var r: UInt32 = 0
        for b in s.utf8 { r = (r << 8) | UInt32(b) }
        return CMVideoCodecType(r)
    }
}
