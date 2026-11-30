import AVFoundation
import CoreMedia

/// Opens one explicit recording device. Unlike a shared AVAudioEngine I/O
/// graph, this session never initializes against the default Bluetooth input.
final class LocalMicrophoneCapture:NSObject,AVCaptureAudioDataOutputSampleBufferDelegate {
    private let session=AVCaptureSession()
    private let output=AVCaptureAudioDataOutput()
    private let queue=DispatchQueue(label:"studio.yapper.local.microphone")
    private let receive:(AVAudioPCMBuffer)->Void

    init?(uid:String,receive:@escaping(AVAudioPCMBuffer)->Void) {
        self.receive=receive
        super.init()
        guard let device=AVCaptureDevice(uniqueID:uid),let input=try? AVCaptureDeviceInput(device:device) else{return nil}
        session.beginConfiguration()
        defer{session.commitConfiguration()}
        guard session.canAddInput(input),session.canAddOutput(output) else{return nil}
        session.addInput(input)
        output.audioSettings=[AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMBitDepthKey:32,
            AVLinearPCMIsFloatKey:true,AVLinearPCMIsNonInterleaved:true]
        output.setSampleBufferDelegate(self,queue:queue)
        session.addOutput(output)
    }

    func start()->Bool {
        session.startRunning()
        return session.isRunning
    }

    func stop(){
        if session.isRunning {session.stopRunning()}
        output.setSampleBufferDelegate(nil,queue:nil)
        queue.sync{}
    }

    func captureOutput(_ output:AVCaptureOutput,didOutput sampleBuffer:CMSampleBuffer,from connection:AVCaptureConnection){
        guard let description=CMSampleBufferGetFormatDescription(sampleBuffer),
              let audioDescription=CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let format=AVAudioFormat(streamDescription:audioDescription) else{return}
        let frames=CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames>0,let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(frames)) else{return}
        pcm.frameLength=AVAudioFrameCount(frames)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer,at:0,frameCount:Int32(frames),into:pcm.mutableAudioBufferList)==noErr else{return}
        if format.commonFormat == .pcmFormatFloat32 && !format.isInterleaved {
            receive(pcm)
        } else if let standard=AVAudioFormat(standardFormatWithSampleRate:format.sampleRate,channels:format.channelCount),
                  let converted=AVAudioPCMBuffer(pcmFormat:standard,frameCapacity:pcm.frameLength),
                  let converter=AVAudioConverter(from:format,to:standard),
                  (try? converter.convert(to:converted,from:pcm)) != nil {
            receive(converted)
        }
    }
}
