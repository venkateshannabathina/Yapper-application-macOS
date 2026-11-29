import AppKit

/// Timing and geometry measured from the Retina reference recordings.
enum BarMotion {
    static let frameInterval = 1.0 / 60
    static let resize = 0.100
    static let tooltip = 0.120
    static let processingDelay = 0.150
    static let nudge = 3.2
    static let veilIn = 0.120
    static let veilOut = 0.200
    static let target = 0.150
    static let snap = 0.300

    static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
    static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b-a)*t }

    /// Evaluate y at the given x, including curves that overshoot.
    static func bezier(_ x: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        let x = clamp(x)
        if x == 0 || x == 1 { return x }
        func coordinate(_ t: Double, _ p: Double, _ q: Double) -> Double {
            let s = 1-t
            return 3*s*s*t*p + 3*s*t*t*q + t*t*t
        }
        var low = 0.0, high = 1.0
        for _ in 0..<18 {
            let middle = (low+high)/2
            if coordinate(middle,a,c) < x { low=middle } else { high=middle }
        }
        return coordinate((low+high)/2,b,d)
    }
    static func growth(_ x: Double) -> Double { bezier(x,0.05,0.6,0.4,0.95) }
    static func ease(_ x: Double) -> Double { bezier(x,0.25,0.1,0.25,1) }
    static func easeIn(_ x: Double) -> Double { bezier(x,0.42,0,1,1) }
    static func easeOut(_ x: Double) -> Double { bezier(x,0,0,0.58,1) }
    static func returning(_ x: Double) -> Double { bezier(x,0.2,0.9,0.3,1) }

    static func keyframes(_ progress: Double, _ keys: [(Double,Double)], curve: (Double)->Double) -> Double {
        for i in 1..<keys.count where progress <= keys[i].0 {
            let (start,from)=keys[i-1], (end,to)=keys[i]
            return mix(from,to,curve(clamp((progress-start)/(end-start))))
        }
        return keys.last?.1 ?? 0
    }

    struct Nudge: Equatable {
        var lift: Double = 0
        var width: Double = 1
        var height: Double = 1
        var shadow: Double = 0.22
        var shadowWidth: Double = 1
        var dot: Double = 0
    }

    static func ringNudge(_ elapsed: Double) -> Nudge {
        let p=clamp(elapsed/nudge)
        let hop: (Double)->Double = { bezier($0,0.34,1.4,0.64,1) }
        let shadow: (Double)->Double = { bezier($0,0.4,0,0.2,1) }
        let dot: (Double)->Double = { bezier($0,0.34,1.56,0.64,1) }
        return Nudge(
            lift:keyframes(p,[(0,0),(0.12,0),(0.22,6),(0.34,0),(0.40,2),(0.48,0),(1,0)],curve:hop),
            width:keyframes(p,[(0,1),(0.12,1),(0.18,1.08),(0.26,0.97),(0.36,1.03),(1,1)],curve:hop),
            height:keyframes(p,[(0,1),(0.12,1),(0.18,0.90),(0.26,1.05),(0.36,0.95),(1,1)],curve:hop),
            shadow:keyframes(p,[(0,0.22),(0.12,0.22),(0.22,0.1),(0.34,0.22),(1,0.22)],curve:shadow),
            shadowWidth:keyframes(p,[(0,1),(0.12,1),(0.22,0.7),(0.34,1),(1,1)],curve:shadow),
            dot:keyframes(p,[(0,0),(0.14,0),(0.24,1.35),(0.32,1),(1,1)],curve:dot))
    }
}

struct BarAppearance: Equatable {
    // 40 × 8 points including the one-point translucent rim; the visible
    // inner body measures 76 × 12 pixels in the Retina recordings.
    var length: Double = 40
    var thickness: Double = 8
    var darkness: Double = 0
    var microphone: Double = 0
    var ring: Double = 0
    var waveform: Double = 0
    var meterSpan: Double = 0
    var actions: Double = 0
    var spinner: Double = 0
    static let idle = BarAppearance()
    static let hover = BarAppearance(length:50,thickness:30,darkness:0.83,microphone:1,ring:1)
    static let recording = BarAppearance(length:102.5,thickness:30,darkness:1,waveform:1,meterSpan:1,actions:1)
    static let hold = BarAppearance(length:60,thickness:30,darkness:1,waveform:1,meterSpan:1)
    static let processing = BarAppearance(length:84,thickness:30,darkness:1,waveform:0.4,meterSpan:1,spinner:1)

    func interpolated(to b: BarAppearance, fraction t: Double) -> BarAppearance {
        BarAppearance(length:BarMotion.mix(length,b.length,t),thickness:BarMotion.mix(thickness,b.thickness,t),
                      darkness:BarMotion.mix(darkness,b.darkness,t),microphone:BarMotion.mix(microphone,b.microphone,t),
                      ring:BarMotion.mix(ring,b.ring,t),waveform:BarMotion.mix(waveform,b.waveform,t),
                      meterSpan:BarMotion.mix(meterSpan,b.meterSpan,t),
                      actions:BarMotion.mix(actions,b.actions,t),spinner:BarMotion.mix(spinner,b.spinner,t))
    }
}

struct BarTransition {
    private(set) var goal = BarAppearance.idle
    private var from = BarAppearance.idle
    private var start = 0.0
    private var duration = BarMotion.resize
    func at(_ time: TimeInterval) -> BarAppearance {
        from.interpolated(to:goal,fraction:BarMotion.growth((time-start)/duration))
    }
    func settled(at time: TimeInterval) -> Bool { from == goal || time-start >= duration }
    mutating func move(to next: BarAppearance, at time: TimeInterval, duration: Double = BarMotion.resize) {
        guard next != goal else { return }
        from=at(time);goal=next;start=time;self.duration=max(0.001,duration)
    }
    mutating func reset(to style: BarAppearance, at time: TimeInterval) {
        from=style;goal=style;start=time
    }
}
