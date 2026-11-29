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

/// Ten tapered marks with a smoothed amplitude and staggered one-second motion.
/// This envelope is independent of capture and never retains audio samples.
struct FlowBarEnvelope {
    private(set) var smoothed = 0.0
    static let floorHeights = (0..<10).map { index in
        max(1.0, 2 * (1 - pow(Double(index)-4.5,2)/48))
    }

    mutating func advance(_ level: Double, time: TimeInterval) -> [Double] {
        let input = level.isFinite ? max(0,min(1,level)) : 0
        smoothed = floor(100 * (0.85*smoothed + 0.15*input))/100
        let scale = max(1, 5*smoothed)
        let anchors = [(0.0,1.0),(0.2,1.2),(0.4,1.5),(0.8,1.1),(0.9,1.3),(1.0,1.0)]
        return (0..<10).map { index in
            let offset = index < 5 ? index : index-10
            let phase = time-Double(offset)*0.1
            let position = phase-floor(phase)
            var wave = 1.0
            for i in 1..<anchors.count where position <= anchors[i].0 {
                let (start,a)=anchors[i-1], (end,b)=anchors[i]
                let t=(position-start)/(end-start)
                wave=a+(b-a)*t*t*(3-2*t)
                break
            }
            let taper=1-pow(Double(index)-4.5,2)/48
            return max(1,2*taper*scale*wave)
        }
    }

    mutating func clear() { smoothed=0 }
}
