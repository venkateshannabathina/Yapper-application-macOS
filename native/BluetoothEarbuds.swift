import AppKit
import ApplicationServices
import AVFoundation
import CoreAudio
import MediaPlayer
import os

/// A Bluetooth headset can deliver its buttons as auxiliary media keys or as AVRCP commands to
/// the active Now Playing application. Earphones differ in what their gesture sends: most send
/// Play/Pause, some send Next or Previous track. `gesture` is the one that starts and stops
/// dictation, and `learn` finds out which one the user's earphones send.
final class BluetoothEarbuds {
    enum Gesture: String, CaseIterable {
        case playPause, nextTrack, previousTrack
        var label: String {
            switch self {
            case .playPause: "Play/Pause"
            case .nextTrack: "Next track"
            case .previousTrack: "Previous track"
            }
        }
        /// The NX_KEYTYPE media keys a headset may send as a keyboard event for this gesture.
        var keyTypes: Set<Int> {
            switch self {
            case .playPause: [16]           // PLAY
            case .nextTrack: [17, 19]       // NEXT, FAST
            case .previousTrack: [18, 20]   // PREVIOUS, REWIND
            }
        }
        init?(keyType: Int) {
            guard let gesture = Self.allCases.first(where: { $0.keyTypes.contains(keyType) }) else { return nil }
            self = gesture
        }
    }

    private let log=Logger(subsystem:"studio.yapper.local",category:"BluetoothEarbuds")
    private var timer:Timer?
    private var tap:MediaKeyTap?
    private var commandTargets:[(MPRemoteCommand,Any)]=[]
    private var audio:AVAudioPlayer?
    private var connectedDevice:AudioDeviceID?
    private var pressed=false
    private var lastToggle:TimeInterval = -.infinity
    private var learning:((Gesture?)->Void)?
    private var learnTimeout:DispatchWorkItem?
    var onToggle:()->Void={}
    var onDisconnect:()->Void={}
    /// The earbud command that starts and stops dictation; other commands are left to macOS.
    var gesture:Gesture = .playPause {
        didSet { if gesture != oldValue, learning == nil { listen(for:[gesture]) } }
    }
    var isConnected:Bool { connectedDevice != nil }

    func setEnabled(_ enabled:Bool) {
        if enabled {
            guard timer==nil else{return}
            updateRoute()
            let timer=Timer(timeInterval:1,repeats:true){[weak self] _ in self?.updateRoute()}
            RunLoop.main.add(timer,forMode:.common)
            self.timer=timer
        } else {
            stop()
        }
    }

    /// The connected Bluetooth earphones' name, for Settings.
    static func connectedName()->String? {
        guard let id=bluetoothOutput() else{return nil}
        var property=AudioObjectPropertyAddress(mSelector:kAudioObjectPropertyName,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var name:Unmanaged<CFString>?=nil,size=UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id,&property,0,nil,&size,&name)==noErr else{return nil}
        return name?.takeRetainedValue() as String?
    }

    private static func bluetoothOutput()->AudioDeviceID? {
        var property=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultOutputDevice,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var device:AudioDeviceID=0,system=AudioObjectID(kAudioObjectSystemObject)
        var size=UInt32(MemoryLayout<AudioDeviceID>.size)
        func isBluetoothOutput(_ id:AudioDeviceID)->Bool {
            guard id != 0 else{return false}
            var transportProperty=AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyTransportType,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
            var transport:UInt32=0,bytes=UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id,&transportProperty,0,nil,&bytes,&transport)==noErr,
                  transport==kAudioDeviceTransportTypeBluetooth || transport==kAudioDeviceTransportTypeBluetoothLE else{return false}
            var streams=AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyStreams,mScope:kAudioDevicePropertyScopeOutput,mElement:kAudioObjectPropertyElementMain)
            return AudioObjectGetPropertyDataSize(id,&streams,0,nil,&bytes)==noErr && bytes>0
        }
        if AudioObjectGetPropertyData(system,&property,0,nil,&size,&device)==noErr,isBluetoothOutput(device){return device}
        // Keep control available if macOS transiently changes the output route
        // or the user listens through speakers while an earbud remains paired.
        property.mSelector=kAudioHardwarePropertyDevices
        guard AudioObjectGetPropertyDataSize(system,&property,0,nil,&size)==noErr else{return nil}
        var devices=[AudioDeviceID](repeating:0,count:Int(size)/MemoryLayout<AudioDeviceID>.size)
        guard !devices.isEmpty,AudioObjectGetPropertyData(system,&property,0,nil,&size,&devices)==noErr else{return nil}
        return devices.first(where:isBluetoothOutput)
    }

    private func updateRoute() {
        let device=CGPreflightPostEventAccess() ? Self.bluetoothOutput():nil
        guard device != connectedDevice else{return}
        if connectedDevice != nil {releaseRoute();onDisconnect()}
        connectedDevice=device
        guard device != nil else{return}
        log.info("Bluetooth audio route active")
        installEventTap()
        listen(for:learning == nil ? [gesture]:Gesture.allCases)
        startNowPlaying()
    }

    // MARK: Media keys

    /// Only the chosen gesture's media keys are consumed. Other media keys, volume buttons,
    /// ordinary keyboard shortcuts and system controls pass. The tap runs on its own thread:
    /// mouse clicks are system-defined events too, so on the main thread every click on the Mac
    /// waited whenever Yapper's interface was busy.
    private func installEventTap() {
        let state=MediaKeyTap { [weak self] keyType,down in
            DispatchQueue.main.async { self?.mediaKey(keyType,down:down) }
        } reset: { [weak self] in
            DispatchQueue.main.async { self?.pressed=false }
        }
        guard state.start() else {
            log.error("Bluetooth media event tap unavailable")
            return
        }
        tap=state
        log.info("Bluetooth media event tap installed")
    }

    private func mediaKey(_ keyType:Int,down:Bool) {
        guard let gesture=Gesture(keyType:keyType) else{return}
        handleMediaKey(gesture,down:down)
    }

    func handleMediaKey(down:Bool,at time:TimeInterval=ProcessInfo.processInfo.systemUptime) {
        handleMediaKey(gesture,down:down,at:time)
    }

    func handleMediaKey(_ key:Gesture,down:Bool,at time:TimeInterval=ProcessInfo.processInfo.systemUptime) {
        guard pressed != down else{return}
        pressed=down
        if down {received(key,at:time)}
    }

    // MARK: AVRCP commands

    /// Some AVRCP devices deliver a player command instead of a keyboard event. Register the
    /// commands for `gestures` in one media session; Play/Pause arrives as any of three.
    private func listen(for gestures:[Gesture]) {
        tap?.consume(Set(gestures.flatMap(\.keyTypes)))
        removeCommandTargets()
        guard connectedDevice != nil else{return}
        let center=MPRemoteCommandCenter.shared()
        for gesture in gestures {
            let commands:[MPRemoteCommand]
            switch gesture {
            case .playPause: commands=[center.togglePlayPauseCommand,center.playCommand,center.pauseCommand]
            case .nextTrack: commands=[center.nextTrackCommand]
            case .previousTrack: commands=[center.previousTrackCommand]
            }
            for command in commands {
                command.isEnabled=true
                let target=command.addTarget{[weak self] _ in
                    DispatchQueue.main.async { [weak self] in
                        guard let self,self.connectedDevice != nil else{return}
                        self.received(gesture)
                    }
                    return .success
                }
                commandTargets.append((command,target))
            }
        }
    }

    private func removeCommandTargets() {
        for (command,target) in commandTargets {command.removeTarget(target)}
        commandTargets.removeAll()
        let center=MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled=false;center.previousTrackCommand.isEnabled=false
    }

    private func startNowPlaying() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo=[MPMediaItemPropertyTitle:"Yapper · Earbud dictation"]
        MPNowPlayingInfoCenter.default().playbackState = .playing
        // macOS routes AVRCP commands to a Now Playing app with an active
        // audio session. This short silent loop is active only in earbud mode.
        do {
            let player=try AVAudioPlayer(data:Self.silentWAV())
            player.numberOfLoops = -1;player.volume=0
            if player.play(){audio=player;log.info("AVRCP command session started")}
            else{log.error("AVRCP audio session did not start")}
        } catch {log.error("AVRCP audio session unavailable: \(error.localizedDescription,privacy:.public)")}
    }

    private static func silentWAV()->Data {
        let sampleRate:UInt32=8_000
        let bytes=sampleRate*2
        var data=Data()
        func ascii(_ value:String){data.append(contentsOf:value.utf8)}
        func word(_ value:UInt16){var v=value.littleEndian;withUnsafeBytes(of:&v){data.append(contentsOf:$0)}}
        func dword(_ value:UInt32){var v=value.littleEndian;withUnsafeBytes(of:&v){data.append(contentsOf:$0)}}
        ascii("RIFF");dword(36+bytes);ascii("WAVEfmt ");dword(16);word(1);word(1)
        dword(sampleRate);dword(sampleRate*2);word(2);word(16);ascii("data");dword(bytes)
        data.append(Data(repeating:0,count:Int(bytes)))
        return data
    }

    // MARK: Gestures

    private func received(_ key:Gesture,at time:TimeInterval=ProcessInfo.processInfo.systemUptime) {
        if learning != nil {
            log.notice("Earbud gesture learned: \(key.rawValue,privacy:.public)")
            finishLearning(key);return
        }
        guard key == gesture else{return}
        acceptCommand(at:time)
    }

    func acceptCommand(at time:TimeInterval=ProcessInfo.processInfo.systemUptime) {
        // Some devices report both a system event and an AVRCP command.
        guard time-lastToggle>=0.35 else{return}
        lastToggle=time
        log.notice("Bluetooth earbud \(self.gesture.rawValue,privacy:.public) received")
        // A CGEvent callback must return promptly; audio setup and AX target
        // capture can block briefly and belong on the main run loop.
        DispatchQueue.main.async { [weak self] in self?.onToggle() }
    }

    /// Listens for any earbud command for up to `timeout` seconds and reports the first one, or
    /// nil if none came (or no earphones are connected). Nothing is dictated meanwhile.
    func learn(timeout:TimeInterval=12,done:@escaping (Gesture?)->Void) {
        finishLearning(nil)
        guard connectedDevice != nil else{done(nil);return}
        learning=done
        // A repeat of the last command right after learning starts isn't a new press.
        lastToggle=ProcessInfo.processInfo.systemUptime
        listen(for:Gesture.allCases)
        let expiry=DispatchWorkItem{[weak self] in self?.finishLearning(nil)}
        learnTimeout=expiry
        DispatchQueue.main.asyncAfter(deadline:.now()+timeout,execute:expiry)
    }

    func cancelLearning(){finishLearning(nil)}

    private func finishLearning(_ result:Gesture?) {
        guard let done=learning else{return}
        learning=nil;learnTimeout?.cancel();learnTimeout=nil
        // The learned command must not also toggle dictation when it is repeated at once.
        lastToggle=ProcessInfo.processInfo.systemUptime
        listen(for:[result ?? gesture])
        done(result)
    }

    private func releaseRoute() {
        tap?.stop();tap=nil
        pressed=false;lastToggle = -.infinity
        let hadTargets = !commandTargets.isEmpty
        removeCommandTargets()
        if hadTargets {
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            MPNowPlayingInfoCenter.default().nowPlayingInfo=nil
        }
        audio?.stop();audio=nil
        connectedDevice=nil
    }

    private func stop(){
        timer?.invalidate();timer=nil
        if connectedDevice != nil {releaseRoute();onDisconnect()}
        finishLearning(nil)
    }

    deinit{stop()}
}

/// The media-key event tap and the thread it runs on. Only what the tap thread needs lives here,
/// behind a lock; everything else stays on the main thread.
private final class MediaKeyTap {
    private let lock=NSLock()
    private var port:CFMachPort?
    private var loop:CFRunLoop?
    private var stopped=false
    private var keys=Set<Int>()
    private let deliver:(Int,Bool)->Void
    private let reset:()->Void

    init(deliver:@escaping (Int,Bool)->Void,reset:@escaping ()->Void) {
        self.deliver=deliver;self.reset=reset
    }

    /// NX_KEYTYPE values to consume and report; every other event passes through untouched.
    func consume(_ keyTypes:Set<Int>) {lock.lock();keys=keyTypes;lock.unlock()}

    func start()->Bool {
        let mask=CGEventMask(1)<<NSEvent.EventType.systemDefined.rawValue
        guard let port=CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,
                                         eventsOfInterest:mask,callback:MediaKeyTap.callback,
                                         userInfo:Unmanaged.passUnretained(self).toOpaque()),
              let source=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,port,0) else{return false}
        lock.lock();self.port=port;lock.unlock()
        // The thread keeps this object alive until the tap is stopped.
        let thread=Thread { [self] in
            guard let current=CFRunLoopGetCurrent() else{return}
            lock.lock()
            if stopped {lock.unlock();return}
            loop=current
            lock.unlock()
            CFRunLoopAddSource(current,source,.commonModes)
            CGEvent.tapEnable(tap:port,enable:true)
            CFRunLoopRun()
        }
        thread.name="Yapper media keys"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    func stop() {
        lock.lock()
        stopped=true
        let port=self.port,loop=self.loop
        self.port=nil;self.loop=nil
        lock.unlock()
        if let port {CGEvent.tapEnable(tap:port,enable:false);CFMachPortInvalidate(port)}
        if let loop {CFRunLoopStop(loop)}
    }

    private static let callback:CGEventTapCallBack={_,type,event,context in
        guard let context else{return Unmanaged.passUnretained(event)}
        let tap=Unmanaged<MediaKeyTap>.fromOpaque(context).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            tap.lock.lock();let port=tap.port;tap.lock.unlock()
            if let port {CGEvent.tapEnable(tap:port,enable:true)}
            tap.reset()
            return Unmanaged.passUnretained(event)
        }
        guard let media=NSEvent(cgEvent:event),media.type == .systemDefined,media.subtype.rawValue==8
        else{return Unmanaged.passUnretained(event)}
        let keyType=(media.data1>>16)&0xffff
        tap.lock.lock();let wanted=tap.keys.contains(keyType);tap.lock.unlock()
        guard wanted else{return Unmanaged.passUnretained(event)}
        let state=(media.data1>>8)&0xff
        guard state==0x0a || state==0x0b else{return Unmanaged.passUnretained(event)}
        tap.deliver(keyType,state==0x0a)
        return nil
    }
}
