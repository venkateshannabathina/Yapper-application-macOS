import Foundation
import AVFoundation

@main struct AudioLevelCheck {
    static func main(){
        assert(AudioLevelMeter.normalizedRMS(0)==0)
        assert(AudioLevelMeter.normalizedRMS(0.0001)==0)
        assert(AudioLevelMeter.normalizedRMS(1)==1)
        assert(AudioLevelMeter.normalizedRMS(0.03)<AudioLevelMeter.normalizedRMS(0.15))
        var envelope=WaveformEnvelope()
        for _ in 0..<30{_ = envelope.advance(0.85)}
        assert(envelope.heights[5]>0.7 && envelope.heights[0]<envelope.heights[5])
        for _ in 0..<60{_ = envelope.advance(0)}
        assert(envelope.heights.allSatisfy{$0<0.001})
        envelope.clear();assert(envelope.heights.allSatisfy{$0==0})
        print("PASS audio level: silence, scaling, waveform attack and release, reset")
    }
}
