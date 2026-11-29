import Foundation
import AVFoundation

@main struct AudioLevelCheck {
    static func main(){
        assert(AudioLevelMeter.normalizedRMS(0)==0)
        assert(AudioLevelMeter.normalizedRMS(0.0001)==0)
        assert(AudioLevelMeter.normalizedRMS(1)==1)
        assert(AudioLevelMeter.normalizedRMS(0.03)<AudioLevelMeter.normalizedRMS(0.15))
        var envelope=FlowBarEnvelope()
        let first=envelope.advance(1,time:0)
        assert(first.count==10 && envelope.smoothed==0.15)
        for i in 1..<60 { _=envelope.advance(1,time:Double(i)/60) }
        assert(envelope.smoothed>0.9)
        let peaks=envelope.advance(1,time:1)
        assert(peaks[5]>peaks[0])
        for i in 0..<60 { _=envelope.advance(0,time:Double(i)/60) }
        assert(envelope.smoothed==0)
        let floor=envelope.advance(0,time:2)
        assert(floor.count==10 && floor.allSatisfy{$0>=1 && $0<=3})
        envelope.clear();assert(envelope.smoothed==0)
        print("PASS audio level: ten marks, EMA, taper, release, floor motion, reset")
    }
}
