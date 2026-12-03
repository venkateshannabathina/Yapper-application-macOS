import AppKit
import ApplicationServices
import AVFoundation
import CoreAudio
import MediaPlayer
import os

/// A Bluetooth headset can deliver Play/Pause as an auxiliary media key or
/// as an AVRCP command to the active Now Playing application.
final class BluetoothEarbuds {
    private let log=Logger(subsystem:"studio.yapper.local",category:"BluetoothEarbuds")
    private var timer:Timer?
    private var eventTap:CFMachPort?
    private var eventSource:CFRunLoopSource?
    private var commandTargets:[(MPRemoteCommand,Any)]=[]
    private var audio:AVAudioPlayer?
    private var connectedDevice:AudioDeviceID?
    private var pressed=false
    private var lastToggle:TimeInterval = -.infinity
    var onToggle:()->Void={}
    var onDisconnect:()->Void={}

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
        installMediaCommands()
    }

    // Only Play/Pause auxiliary events are consumed. Other media keys,
    // volume buttons, ordinary keyboard shortcuts and system controls pass.
    private func installEventTap() {
        let mask=CGEventMask(1)<<NSEvent.EventType.systemDefined.rawValue
        guard let tap=CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,eventsOfInterest:mask,callback:{_,type,event,context in
            guard let context else{return Unmanaged.passUnretained(event)}
            let owner=Unmanaged<BluetoothEarbuds>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap=owner.eventTap {CGEvent.tapEnable(tap:tap,enable:true)}
                owner.pressed=false
                return Unmanaged.passUnretained(event)
            }
            guard let media=NSEvent(cgEvent:event),media.type == .systemDefined,media.subtype.rawValue==8,
                  (media.data1>>16)&0xffff==16 else{return Unmanaged.passUnretained(event)}
            let state=(media.data1>>8)&0xff
            if state==0x0a || state==0x0b {
                owner.handleMediaKey(down:state==0x0a)
                return nil
            }
            return Unmanaged.passUnretained(event)
        },userInfo:Unmanaged.passUnretained(self).toOpaque()),
        let source=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,tap,0) else {
            log.error("Bluetooth media event tap unavailable")
            return
        }
        eventTap=tap;eventSource=source
        CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes)
        CGEvent.tapEnable(tap:tap,enable:true)
        log.info("Bluetooth Play/Pause media event tap installed")
    }

    func handleMediaKey(down:Bool,at time:TimeInterval=ProcessInfo.processInfo.systemUptime) {
        guard pressed != down else{return}
        pressed=down
        if down {acceptCommand(at:time)}
    }

    /// Some AVRCP devices deliver a player command instead of a keyboard
    /// event. Register the three equivalent commands in one media session.
    private func installMediaCommands() {
        let center=MPRemoteCommandCenter.shared()
        for command in [center.togglePlayPauseCommand,center.playCommand,center.pauseCommand] {
            command.isEnabled=true
            let target=command.addTarget{[weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.connectedDevice != nil else{return}
                    self.acceptCommand()
                }
                return .success
            }
            commandTargets.append((command,target))
        }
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

    func acceptCommand(at time:TimeInterval=ProcessInfo.processInfo.systemUptime) {
        // Some devices report both a system event and an AVRCP command.
        guard time-lastToggle>=0.35 else{return}
        lastToggle=time
        log.notice("Bluetooth earbud Play/Pause received")
        // A CGEvent callback must return promptly; audio setup and AX target
        // capture can block briefly and belong on the main run loop.
        DispatchQueue.main.async { [weak self] in self?.onToggle() }
    }

    private func releaseRoute() {
        if let eventTap{CGEvent.tapEnable(tap:eventTap,enable:false);CFMachPortInvalidate(eventTap)}
        if let eventSource{CFRunLoopRemoveSource(CFRunLoopGetMain(),eventSource,.commonModes)}
        eventTap=nil;eventSource=nil;pressed=false;lastToggle = -.infinity
        for (command,target) in commandTargets {command.removeTarget(target)}
        if !commandTargets.isEmpty {
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            MPNowPlayingInfoCenter.default().nowPlayingInfo=nil
        }
        commandTargets.removeAll()
        audio?.stop();audio=nil
        connectedDevice=nil
    }

    private func stop(){
        timer?.invalidate();timer=nil
        if connectedDevice != nil {releaseRoute();onDisconnect()}
    }

    deinit{stop()}
}
