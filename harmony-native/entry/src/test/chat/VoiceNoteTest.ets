import { describe, it, expect } from '@ohos/hypium';
import { VoiceNote, VoiceSend, VoiceWaveform } from '../../main/ets/core/chat/VoiceNote';

class VoiceMetadataFixture {
  url: string = '';
  mediaType: string = 'audio/mp4';
  durationMs: number = 0;
  waveform: number[] = [];
  localPath: string = '';
}

export default function voiceNoteTest() {
  describe('VoiceNote', () => {
    it('decodes message metadata and caps the waveform', 0, () => {
      const values: number[] = [];
      for (let i = 0; i < 100; i++) values.push(i / 100);
      const raw = new VoiceMetadataFixture();
      raw.url = '/api/gallery/cache/voice-1.wav';
      raw.mediaType = 'audio/wav';
      raw.durationMs = 1500;
      raw.waveform = values;
      const note = VoiceNote.from(raw);
      expect(note?.url).assertEqual('/api/gallery/cache/voice-1.wav');
      expect(note?.mediaType).assertEqual('audio/wav');
      expect(note?.durationMs).assertEqual(1500);
      expect(note?.waveform.length).assertEqual(64);
      expect(note?.waveform[63]).assertEqual(0.99);
    });

    it('rejects malformed audio metadata and keeps local recording URLs local', 0, () => {
      expect(VoiceNote.from(undefined)).assertUndefined();
      const malformed = new VoiceMetadataFixture();
      malformed.mediaType = 'audio/wav';
      expect(VoiceNote.from(malformed)).assertUndefined();
      const note = new VoiceNote('file:///data/voice-1.wav', 'audio/wav', 900, [0.2, 0.4]);
      expect(note.localPath()).assertEqual('/data/voice-1.wav');
      expect(note.json()['durationMs']).assertEqual(900);
    });

    it('resamples waveform peaks and formats voice capsule time', 0, () => {
      const downsampled = VoiceWaveform.downsample([0.1, 0.8, 0.2, 0.4], 2);
      expect(downsampled.length).assertEqual(2);
      expect(downsampled[0]).assertEqual(0.8);
      expect(downsampled[1]).assertEqual(0.4);
      expect(VoiceWaveform.resample([], 3).length).assertEqual(3);
      expect(VoiceWaveform.progress(new VoiceNote('/voice.wav', 'audio/wav', 1000), 500, 1000)).assertEqual(0.5);
      expect(VoiceNote.clock(65000)).assertEqual('1:05');
    });

    it('round-trips an outbox voice and preserves its local and server forms', 0, () => {
      const raw = new VoiceMetadataFixture();
      raw.localPath = '/data/voice.wav';
      raw.durationMs = 2300;
      raw.waveform = [0.2, 0.5];
      raw.url = '/api/gallery/cache/voice.wav';
      raw.mediaType = 'audio/wav';
      const send = VoiceSend.from(raw);
      expect(send?.local.url).assertEqual('file:///data/voice.wav');
      expect(send?.server?.url).assertEqual('/api/gallery/cache/voice.wav');
      expect(send?.withUpload('/api/gallery/cache/next.wav', 'audio/wav').server?.durationMs).assertEqual(2300);
    });
  });
}
