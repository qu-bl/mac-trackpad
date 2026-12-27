import { common, abilityAccessCtrl } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { speechRecognizer } from '@kit.CoreSpeechKit';
import { util } from '@kit.ArkTS';
import { dictationFrames } from './Wire';

export class VoiceStatus {
  type: string = 'voice';
  message: string;
  listening: boolean;
  constructor(message: string, listening: boolean = false) {
    this.message = message;
    this.listening = listening;
  }
}

// A recognizer and capturer are owned by exactly one press. All asynchronous
// completions are checked against that press before starting or sending.
export class OfflineVoice {
  private session: string = '';
  private serial: number = 0;
  private engine: speechRecognizer.SpeechRecognitionEngine | null = null;
  private capture: audio.AudioCapturer | null = null;
  private timer: number = -1;
  private buffer: Uint8Array = new Uint8Array(640);
  private count: number = 0;
  private text: string = '';
  private released: boolean = false;
  private complete: boolean = false;
  private listening: boolean = false;
  private status: (status: VoiceStatus) => void;
  private notice: (message: string) => void;
  private submit: (frames: Uint8Array[]) => boolean;

  constructor(status: (status: VoiceStatus) => void, notice: (message: string) => void,
    submit: (frames: Uint8Array[]) => boolean) {
    this.status = status;
    this.notice = notice;
    this.submit = submit;
  }

  async start(ctx: common.UIAbilityContext): Promise<void> {
    this.cancel();
    const id = 'voice_' + (++this.serial);
    this.session = id;
    this.status(new VoiceStatus('正在准备离线听写…'));
    this.timer = setTimeout(() => this.fail(id, '语音输入超时，请重试'), 60000);
    try {
      if (!canIUse('SystemCapability.AI.SpeechRecognizer') || !canIUse('SystemCapability.Multimedia.Audio.Capturer')) {
        this.fail(id, '本机没有可用的离线语音识别服务');
        return;
      }
      const permissions = abilityAccessCtrl.createAtManager();
      if (permissions.checkAccessTokenSync(ctx.applicationInfo.accessTokenId,
        'ohos.permission.MICROPHONE') !== abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
        this.cancel();
        const result = await permissions.requestPermissionsFromUser(ctx, ['ohos.permission.MICROPHONE']);
        if (!this.session) this.notice(result.authResults[0] === 0 ?
          '请重新五指按住说话' : '请在设置中允许麦克风权限');
        return;
      }
      const engine = await speechRecognizer.createEngine({ language: 'zh-CN', online: 1 });
      if (id !== this.session) { engine.shutdown(); return; }
      this.engine = engine;
      engine.setListener({
        onStart: (key: string): void => { if (key === id) this.openMic(key); },
        onEvent: (_key: string, _code: number, _msg: string): void => {},
        onResult: (key: string, value: speechRecognizer.SpeechRecognitionResult): void => {
          if (key !== id || key !== this.session || this.complete || !value.isFinal) return;
          this.text += value.result;
          if (value.isLast) this.done(key);
        },
        onComplete: (key: string): void => { if (key === id) this.done(key); },
        onError: (key: string, _code: number, _reason: string): void => {
          if (key === id && !this.complete) this.fail(key, '本机听写失败，请重试');
        }
      });
      engine.startListening({ sessionId: id, audioInfo: {
        audioType: 'pcm', sampleRate: 16000, soundChannel: 1, sampleBit: 16
      } });
    } catch { this.fail(id, '无法启动本机离线语音识别'); }
  }

  private async openMic(id: string): Promise<void> {
    if (this.session !== id || this.released || this.complete) return;
    if (!canIUse('SystemCapability.Multimedia.Audio.Core') || !canIUse('SystemCapability.Multimedia.Audio.Capturer')) {
      this.fail(id, '麦克风不可用');
      return;
    }
    try {
      const mic = await audio.createAudioCapturer({
        streamInfo: { samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
          channels: audio.AudioChannel.CHANNEL_1, sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
          encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW },
        capturerInfo: { source: audio.SourceType.SOURCE_TYPE_VOICE_RECOGNITION, capturerFlags: 0 }
      });
      if (this.session !== id || this.complete || this.released) { await mic.release(); return; }
      this.capture = mic;
      mic.on('readData', (data: ArrayBuffer): void => {
        if (this.session !== id || this.released || this.complete || this.capture !== mic) return;
        const raw = new Uint8Array(data);
        try {
          for (let at = 0; at < raw.length;) {
            const bytes = Math.min(640 - this.count, raw.length - at);
            this.buffer.set(raw.subarray(at, at + bytes), this.count);
            at += bytes;
            this.count += bytes;
            if (this.count === 640) {
              this.count = 0;
              this.engine?.writeAudio(id, this.buffer.slice());
            }
          }
        } catch { this.fail(id, '录音中断，请重试'); }
      });
      await mic.start();
      if (this.session === id && this.capture === mic && !this.complete && !this.released) {
        this.listening = true;
        this.status(new VoiceStatus('正在听写 · 松手输入', true));
      }
    } catch { this.fail(id, '麦克风不可用'); }
  }

  private stopMic(): void {
    const mic = this.capture;
    this.capture = null;
    this.listening = false;
    if (mic) {
      try { mic.off('readData'); } catch {}
      mic.release().catch(() => {});
    }
  }
  private fail(id: string, message: string): void {
    if (!id || this.session !== id) return;
    this.cancel();
    this.notice(message);
  }
  finish(): void {
    if (!this.session || this.released) return;
    this.released = true;
    if (this.complete) { this.commit(); return; }
    if (!this.listening) { this.cancel(); return; }
    this.stopMic();
    const id = this.session;
    clearTimeout(this.timer);
    this.timer = setTimeout(() => this.fail(id, '语音识别超时，请重试'), 6000);
    this.status(new VoiceStatus('正在识别…'));
    try {
      if (this.count > 0) {
        this.buffer.fill(0, this.count);
        this.engine?.writeAudio(id, this.buffer.slice());
      }
      this.engine?.finish(id);
    } catch { this.fail(id, '语音输入已取消'); }
  }
  private done(id: string): void {
    if (this.session !== id || this.complete) return;
    this.complete = true;
    this.stopMic();
    if (this.released) this.commit();
    else this.status(new VoiceStatus('已识别，松手输入'));
  }
  private commit(): void {
    const text = this.text.trim();
    this.cancel();
    if (!text) { this.notice('没有听清，请重试'); return; }
    if (/[\x00-\x1f\x7f-\x9f\u2028\u2029]/.test(text)) { this.notice('请重新输入'); return; }
    const frames = dictationFrames(new util.TextEncoder().encodeInto(text));
    if (!frames.length) this.notice('请缩短语句后再试');
    else if (!this.submit(frames)) this.notice('连接繁忙，未发送文字');
  }
  cancel(): void {
    const id = this.session;
    if (!id) return;
    this.session = '';
    clearTimeout(this.timer);
    this.stopMic();
    try { if (!this.complete) this.engine?.cancel(id); } catch {}
    try { this.engine?.shutdown(); } catch {}
    this.engine = null;
    this.released = false;
    this.complete = false;
    this.buffer.fill(0);
    this.count = 0;
    this.text = '';
    this.status(new VoiceStatus(''));
  }
}
