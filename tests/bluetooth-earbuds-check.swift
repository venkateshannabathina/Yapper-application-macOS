import Foundation
import CoreAudio

@main struct BluetoothEarbudsCheck {
    static func main() {
        let monitor=BluetoothEarbuds()
        var toggles=0
        monitor.onToggle={toggles+=1}
        monitor.handleMediaKey(down:true,at:10)
        monitor.handleMediaKey(down:true,at:10.05)
        monitor.acceptCommand(at:10.1)
        monitor.handleMediaKey(down:false,at:10.15)
        monitor.handleMediaKey(down:true,at:12)
        monitor.handleMediaKey(down:false,at:12.1)
        monitor.acceptCommand(at:15)
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        assert(toggles==3)
        print("PASS Bluetooth earbuds: duplicate and repeat reports suppressed; successive media gestures toggle once each")
        let bluetooth=MicrophoneDevice(id:1,uid:"bt",name:"Bluetooth earbuds",transport:kAudioDeviceTransportTypeBluetooth)
        let builtIn=MicrophoneDevice(id:2,uid:"built-in",name:"Built-in microphone",transport:kAudioDeviceTransportTypeBuiltIn)
        let usb=MicrophoneDevice(id:3,uid:"usb",name:"USB microphone",transport:kAudioDeviceTransportTypeUSB)
        let inputs=[bluetooth,builtIn,usb]
        assert(Microphones.bluetoothGestureInput(preferredUID:"",devices:inputs,defaultID:1)?.id==2)
        assert(Microphones.bluetoothGestureInput(preferredUID:"bt",devices:inputs,defaultID:1)?.id==2)
        assert(Microphones.bluetoothGestureInput(preferredUID:"usb",devices:inputs,defaultID:1)?.id==3)
        assert(Microphones.bluetoothGestureInput(preferredUID:"",devices:inputs,defaultID:3)?.id==3)
        assert(Microphones.bluetoothGestureInput(preferredUID:"",devices:[bluetooth],defaultID:1)==nil)
        print("PASS Bluetooth earbuds: local recording input selected without opening headset microphone")
    }
}
