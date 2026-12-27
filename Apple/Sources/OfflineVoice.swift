import AVFoundation
import Speech
import UIKit

// One foreground press, one on-device recognition request, at most one commit.
// Never resume recording after a permission sheet or an interrupted gesture.
@MainActor final class OfflineVoice {
    private let status:(String)->Void
    private let send:([Data])->Void
    private var session:UUID?
    private var speech:SFSpeechRecognizer?
    private var recognition:SFSpeechRecognitionTask?
    private var request:SFSpeechAudioBufferRecognitionRequest?
    private var engine:AVAudioEngine?
    private var deadline:Task<Void,Never>?
    private var audioActive=false
    private var released=false
    private var finalText:String?

    init(status:@escaping(String)->Void,send:@escaping([Data])->Void) {
        self.status=status
        self.send=send
    }

    func handle(_ phase:PadHold.Voice) {
        switch phase {
        case .start: start()
        case .finish:
            guard session != nil,!released else{return}
            released=true
            if finalText != nil {commit();return}
            stopAudio()
            status("正在识别…")
            timeout(6)
        case .cancel: cancel()
        }
    }

    private func timeout(_ seconds:Int) {
        deadline?.cancel()
        deadline=Task{ [weak self] in
            try? await Task.sleep(for:.seconds(seconds))
            guard !Task.isCancelled,let self else{return}
            if self.session != nil {self.message("语音输入超时，请重试")}
            else {self.status("")}
        }
    }
    private func message(_ text:String) {
        cancel()
        status(text)
        timeout(3)
    }
    private func stopAudio() {
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus:0)
            self.engine=nil
        }
        request?.endAudio()
        request=nil
        if audioActive {
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            audioActive=false
        }
    }
    func cancel() {
        deadline?.cancel()
        deadline=nil
        session=nil
        stopAudio()
        recognition?.cancel()
        recognition=nil
        speech=nil
        finalText=nil
        released=false
        status("")
    }
    private func commit() {
        guard released,let text=finalText else{return}
        guard let frames=DictationWire.encode(text) else{message("请缩短语句后再试");return}
        cancel()
        send(frames)
    }
    private func start() {
        cancel()
        guard UIApplication.shared.applicationState == .active else{return}
        guard let recognizer=SFSpeechRecognizer(locale:Locale(identifier:"zh-CN")),
              recognizer.supportsOnDeviceRecognition else{
            message("本机未启用中文离线听写");return
        }
        let permission=SFSpeechRecognizer.authorizationStatus()
        if permission == .notDetermined || AVAudioApplication.shared.recordPermission == .undetermined {
            // The prompt interrupts the gesture. Only a fresh hold may open the microphone.
            Task { [weak self] in
                let allowed=await withCheckedContinuation { continuation in
                    SFSpeechRecognizer.requestAuthorization{continuation.resume(returning:$0 == .authorized)}
                }
                let mic=allowed ? await AVAudioApplication.requestRecordPermission():false
                if let self,self.session == nil {
                    self.message(mic ? "请重新五指按住说话":"请在设置中允许麦克风和语音识别")
                }
            }
            return
        }
        guard permission == .authorized,AVAudioApplication.shared.recordPermission == .granted else{
            message("请在设置中允许麦克风和语音识别");return
        }
        let id=UUID()
        session=id
        speech=recognizer
        let audio=AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.record,mode:.measurement)
            try audio.setActive(true)
            audioActive=true
            let capture=AVAudioEngine()
            let input=capture.inputNode
            let format=input.outputFormat(forBus:0)
            guard format.sampleRate>0,format.channelCount>0 else{message("麦克风不可用");return}
            let buffer=SFSpeechAudioBufferRecognitionRequest()
            buffer.requiresOnDeviceRecognition=true
            buffer.shouldReportPartialResults=false
            buffer.taskHint = .dictation
            request=buffer
            recognition=recognizer.recognitionTask(with:buffer) { [weak self] result,error in
                let text=result?.isFinal == true ? result?.bestTranscription.formattedString:nil
                let failed=error != nil
                Task { @MainActor in
                    guard let self,self.session==id,self.finalText==nil else{return}
                    if failed {self.message("本机听写失败，请重试");return}
                    guard let text else{return}
                    self.stopAudio()
                    self.finalText=text
                    if self.released {self.commit()}
                    else {self.status("已识别，松手输入")}
                }
            }
            input.installTap(onBus:0,bufferSize:1024,format:format){ samples,_ in
                buffer.append(samples)
            }
            engine=capture
            capture.prepare()
            try capture.start()
            timeout(60)
            status("正在听写 · 松手输入")
            UIImpactFeedbackGenerator(style:.light).impactOccurred()
        } catch {message("麦克风或本机听写不可用")}
    }
}
