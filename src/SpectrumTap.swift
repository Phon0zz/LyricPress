import Foundation
import CoreAudio
import Accelerate

/// 系统音频响度取样器（桌面那列频谱棍用）
///
/// 走 macOS 14.2 起的 Core Audio process tap：把「除自己以外所有进程」的立体声输出
/// 混成一路，挂到一个私有聚合设备上，从 IOProc 里读 Float32 采样，算 RMS 再压成 0..1。
///
/// ## 关于权限
/// 建 tap 那一步会触发系统的「系统音频录制」授权。**这一权限在本程序里唯一的用途
/// 就是算这个响度、画桌面上那列棍**：不录音、不落盘、不转发、不识别内容，
/// 程序退出时 tap 和聚合设备一起销毁。
/// 授权被拒时 `AudioHardwareCreateProcessTap` 直接返回错误，而且 TCC 一旦拒绝
/// 就不会再弹窗，只能去「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」里手动打开。
/// 所以调用方拿到 false 之后一律退回生成的那套拍子，界面上不会空着、也不弹报错。
final class SpectrumTap {
    private var tapID: AudioObjectID = 0
    private var aggID: AudioObjectID = 0
    private var procID: AudioDeviceIOProcID?
    private(set) var running = false

    /// 0..1 的响度，回调在主线程
    var onLevel: ((Double) -> Void)?

    deinit { stop() }

    // MARK: 起停

    func start() -> Bool {
        if running { return true }

        // 排除自己：万一以后词卷自己出声，也不会把自己录进去
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        desc.name = "词卷频谱"
        desc.isPrivate = true
        desc.muteBehavior = .unmuted

        var tap: AudioObjectID = 0
        let created = AudioHardwareCreateProcessTap(desc, &tap)
        guard created == noErr, tap != 0 else {
            NSLog("词卷：创建音频 tap 失败 \(created)（多半是没有系统音频录制授权）")
            dbgLog("tap create failed st=\(created)")
            return false
        }

        guard let uid = Self.tapUID(tap) else {
            NSLog("词卷：读 tap UID 失败")
            dbgLog("tap uid failed")
            AudioHardwareDestroyProcessTap(tap)
            return false
        }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceUIDKey: "com.xu.cijuan.spectrum." + UUID().uuidString,
            kAudioAggregateDeviceNameKey: "词卷频谱",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: uid,
                 kAudioSubTapDriftCompensationKey: true]
            ]
        ]

        var agg: AudioObjectID = 0
        let made = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &agg)
        guard made == noErr, agg != 0 else {
            NSLog("词卷：创建聚合设备失败 \(made)")
            dbgLog("agg create failed st=\(made)")
            AudioHardwareDestroyProcessTap(tap)
            return false
        }

        // 20Hz 往主线程丢一个数就够了：页面上那列棍 0.46 秒才进一格，
        // 真正的取峰值在页面里做（按窗口取 max），这里只负责报「此刻多响」。
        var last = 0.0
        var proc: AudioDeviceIOProcID?
        let hooked = AudioDeviceCreateIOProcIDWithBlock(&proc, agg, nil) { [weak self] _, inData, _, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
            var sum = 0.0
            var count = 0
            for buf in list {
                guard let raw = buf.mData else { continue }
                let n = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
                guard n > 0 else { continue }
                var rms: Float = 0
                vDSP_rmsqv(raw.assumingMemoryBound(to: Float.self), 1, &rms, vDSP_Length(n))
                sum += Double(rms) * Double(rms) * Double(n)
                count += n
            }
            guard count > 0 else { return }
            let now = CFAbsoluteTimeGetCurrent()
            guard now - last > 0.045 else { return }
            last = now
            let level = SpectrumTap.level(fromRMS: (sum / Double(count)).squareRoot())
            DispatchQueue.main.async { self?.onLevel?(level) }
        }
        guard hooked == noErr, let proc else {
            NSLog("词卷：装 IOProc 失败 \(hooked)")
            dbgLog("ioproc failed st=\(hooked)")
            AudioHardwareDestroyAggregateDevice(agg)
            AudioHardwareDestroyProcessTap(tap)
            return false
        }

        let started = AudioDeviceStart(agg, proc)
        guard started == noErr else {
            NSLog("词卷：启动聚合设备失败 \(started)")
            dbgLog("device start failed st=\(started)")
            AudioDeviceDestroyIOProcID(agg, proc)
            AudioHardwareDestroyAggregateDevice(agg)
            AudioHardwareDestroyProcessTap(tap)
            return false
        }

        tapID = tap
        aggID = agg
        procID = proc
        running = true
        dbgLog("tap running")
        return true
    }

    func stop() {
        if let proc = procID, aggID != 0 {
            AudioDeviceStop(aggID, proc)
            AudioDeviceDestroyIOProcID(aggID, proc)
        }
        procID = nil
        if aggID != 0 {
            AudioHardwareDestroyAggregateDevice(aggID)
            aggID = 0
        }
        if tapID != 0 {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = 0
        }
        running = false
    }

    // MARK: 辅助

    private static func tapUID(_ tap: AudioObjectID) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyUID,
                                             mScope: kAudioObjectPropertyScopeGlobal,
                                             mElement: kAudioObjectPropertyElementMain)
        var uid: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        let st = withUnsafeMutablePointer(to: &uid) { ptr in
            AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, ptr)
        }
        guard st == noErr else { return nil }
        let s = uid as String
        return s.isEmpty ? nil : s
    }

    /// RMS → 0..1。dBFS 上 -48dB 算零、-6dB 算满，再取 1.5 次方往下压一点，
    /// 这样正常流行歌的副歌大约落在 0.6~0.9，间奏的弱奏在 0.1~0.3，长短才拉开。
    static func level(fromRMS rms: Double) -> Double {
        let db = 20 * log10(max(rms, 1e-7))
        let t = min(1, max(0, (db + 48) / 42))
        return pow(t, 1.5)
    }
}
