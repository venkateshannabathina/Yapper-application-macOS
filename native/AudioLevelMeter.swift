import Foundation
import AVFoundation
import Accelerate

/// A single nonblocking level handoff from the audio tap to the main-thread bar.
/// No PCM samples are retained in this meter.
final class AudioLevelMeter {
    private let lock=NSLock()
    private var level:Double=0
    private var updated:TimeInterval=0

    static func normalizedRMS(_ rms:Double)->Double {
        guard rms.isFinite,rms>0 else{return 0}
        let db=20*log10(rms)
        return max(0,min(1,(db+55)/43))
    }
    func ingest(_ buffer:AVAudioPCMBuffer) {
        guard let samples=buffer.floatChannelData?[0],buffer.frameLength>0 else{return}
        var meanSquare:Float=0
        vDSP_measqv(samples,1,&meanSquare,vDSP_Length(buffer.frameLength))
        let value=Self.normalizedRMS(sqrt(max(0,Double(meanSquare))))
        // Never wait on the UI from the real-time audio callback.
        guard lock.try() else{return}
        level=value;updated=ProcessInfo.processInfo.systemUptime;lock.unlock()
    }
    func sample()->Double {
        lock.lock();defer{lock.unlock()}
        return ProcessInfo.processInfo.systemUptime-updated<0.2 ? level:0
    }
    func reset(){lock.lock();level=0;updated=0;lock.unlock()}
}

/// A short rolling amplitude envelope produces differentiated bars, with
/// a fast attack and tapered release. All motion comes from audio levels.
struct WaveformEnvelope {
    private(set) var heights=Array(repeating:0.0,count:11)
    private var samples=Array(repeating:0.0,count:11)
    mutating func advance(_ level:Double)->[Double] {
        samples.removeFirst();samples.append(max(0,min(1,level)))
        for i in heights.indices {
            let distance=abs(Double(i)-5)/5
            let weight=(1.0-distance*0.51)*(i.isMultiple(of:2) ? 0.85:1.0)
            let target=samples[i]*weight
            heights[i]+=(target-heights[i])*(target>heights[i] ? 0.56:0.24)
        }
        return heights
    }
    mutating func clear(){heights=Array(repeating:0.0,count:11);samples=heights}
}
