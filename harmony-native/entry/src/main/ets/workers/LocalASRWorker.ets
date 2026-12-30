import worker, { MessageEvents, ThreadWorkerGlobalScope } from '@ohos.worker';
import {
  OfflineModelConfig,
  OfflinePunctuation,
  OfflinePunctuationConfig,
  OfflineRecognizer,
  OfflineRecognizerConfig,
  OnlineModelConfig,
  OnlineParaformerModelConfig,
  OnlineRecognizer,
  OnlineRecognizerConfig,
  OnlineStream
} from 'sherpa_onnx';

const SAMPLE_RATE: number = 16000;
const port: ThreadWorkerGlobalScope = worker.workerPort;
let engine: string = '';
let offline: OfflineRecognizer | undefined = undefined;
let online: OnlineRecognizer | undefined = undefined;
let stream: OnlineStream | undefined = undefined;
let punctuation: OfflinePunctuation | undefined = undefined;
let offlineSamples: number[] = [];
let decodedCount: number = 0;
let settled: string = '';
let shown: string = '';
let timer: number | undefined = undefined;
let hardCut: number = 25 * SAMPLE_RATE;
let softCut: number = 12 * SAMPLE_RATE;
let decoding: boolean = false;
let stopped: boolean = false;

function send(type: string, text: string = ''): void {
  if (type === 'error') {
    try {
      port.postMessage({ type: type, message: text });
    } catch (_) {}
    return;
  }
  try {
    port.postMessage({ type: type, text: text });
  } catch (_) {}
}

function joinStretches(first: string, second: string): string {
  if (first.length === 0) return second;
  if (second.length === 0) return first;
  const left = first.charAt(first.length - 1);
  const right = second.charAt(0);
  const latin = left.charCodeAt(0) < 128 && right.charCodeAt(0) < 128;
  return latin ? `${first} ${second}` : first + second;
}

function punctuate(text: string): string {
  if (text.length === 0 || punctuation === undefined) return text;
  try { return punctuation.addPunct(text); } catch (_) { return text; }
}

function modelPath(root: string, folder: string, name: string): string {
  return `${root}/speech-models/${folder}/${name}`;
}

/** Drop references before the parent terminates this worker. sherpa-onnx's
 * Harmony wrappers expose no explicit release method; worker termination is
 * the native-handle lifetime boundary. */
function releaseModels(): void {
  stopped = true;
  if (timer !== undefined) clearInterval(timer);
  timer = undefined;
  offlineSamples = [];
  decodedCount = 0;
  settled = '';
  shown = '';
  stream = undefined;
  online = undefined;
  offline = undefined;
  punctuation = undefined;
}

function startEngine(selected: string, root: string): void {
  engine = selected;
  const punctuationPath = modelPath(root, 'Punctuation/ct-transformer-zh-en-2024-04-12', 'model.onnx');
  const punctuationConfig = new OfflinePunctuationConfig();
  punctuationConfig.model.ctTransformer = punctuationPath;
  punctuationConfig.model.numThreads = 1;
  punctuationConfig.model.provider = 'cpu';
  punctuationConfig.model.debug = false;

  if (selected === 'senseVoice') {
    const folder = 'SenseVoice/int8-2024-07-17';
    const model = new OfflineModelConfig();
    model.senseVoice.model = modelPath(root, folder, 'model.int8.onnx');
    model.senseVoice.language = 'auto';
    model.senseVoice.useItn = true;
    model.tokens = modelPath(root, folder, 'tokens.txt');
    model.numThreads = 2;
    model.provider = 'cpu';
    model.debug = false;
    const config = new OfflineRecognizerConfig();
    config.modelConfig = model;
    config.decodingMethod = 'greedy_search';
    offline = new OfflineRecognizer(config);
    hardCut = 25 * SAMPLE_RATE;
    softCut = 12 * SAMPLE_RATE;
  } else if (selected === 'fireRed') {
    const folder = 'FireRedASR/large-zh_en-int8-2025-02-16';
    const model = new OfflineModelConfig();
    model.fireRedAsr.encoder = modelPath(root, folder, 'encoder.int8.onnx');
    model.fireRedAsr.decoder = modelPath(root, folder, 'decoder.int8.onnx');
    model.tokens = modelPath(root, folder, 'tokens.txt');
    model.numThreads = 4;
    model.provider = 'cpu';
    model.debug = false;
    const config = new OfflineRecognizerConfig();
    config.modelConfig = model;
    config.decodingMethod = 'greedy_search';
    offline = new OfflineRecognizer(config);
    punctuation = new OfflinePunctuation(punctuationConfig);
    hardCut = 15 * SAMPLE_RATE;
    softCut = 7 * SAMPLE_RATE;
  } else if (selected === 'paraformer') {
    const folder = 'Paraformer/streaming-bilingual-zh-en-int8';
    const model = new OnlineModelConfig();
    model.paraformer = new OnlineParaformerModelConfig();
    model.paraformer.encoder = modelPath(root, folder, 'encoder.int8.onnx');
    model.paraformer.decoder = modelPath(root, folder, 'decoder.int8.onnx');
    model.tokens = modelPath(root, folder, 'tokens.txt');
    model.numThreads = 2;
    model.provider = 'cpu';
    model.debug = false;
    const config = new OnlineRecognizerConfig();
    config.modelConfig = model;
    config.decodingMethod = 'greedy_search';
    config.enableEndpoint = true;
    config.rule1MinTrailingSilence = 2.4;
    config.rule2MinTrailingSilence = 1.2;
    config.rule3MinUtteranceLength = 20;
    online = new OnlineRecognizer(config);
    stream = online.createStream();
    punctuation = new OfflinePunctuation(punctuationConfig);
  } else {
    throw new Error('Unknown local speech model.');
  }

  if (selected !== 'senseVoice' && selected !== 'fireRed' && selected !== 'paraformer') {
    throw new Error('Unknown local speech model.');
  }
  if (selected !== 'senseVoice') {
    // SenseVoice already emits punctuation. The punctuation model is used by
    // FireRed and streaming Paraformer, matching the mobile pipelines.
  }
  if (offline !== undefined) timer = setInterval((): void => {
    try { decodeOffline(false); }
    catch (e) { send('error', e instanceof Error ? e.message : 'Local speech recognition failed.'); }
  }, 600);
}

function pcmToFloats(pcm: ArrayBuffer): Float32Array {
  const view = new DataView(pcm);
  const count = Math.floor(pcm.byteLength / 2);
  const values = new Float32Array(count);
  for (let index = 0; index < count; index += 1) {
    values[index] = view.getInt16(index * 2, true) / 32768;
  }
  return values;
}

function takePCM(pcm: ArrayBuffer): void {
  if (stopped) return;
  const values = pcmToFloats(pcm);
  if (offline !== undefined) {
    for (let index = 0; index < values.length; index += 1) offlineSamples.push(values[index]);
    return;
  }
  if (online === undefined || stream === undefined) return;
  onlineAudio(values);
}

function onlineAudio(values: Float32Array): void {
  if (online === undefined || stream === undefined) return;
  stream.acceptWaveform({ samples: values, sampleRate: SAMPLE_RATE });
  while (online.isReady(stream)) online.decode(stream);
  const text = online.getResult(stream).text.trim();
  if (online.isEndpoint(stream)) {
    if (text.length > 0) settled = joinStretches(settled, punctuate(text));
    online.reset(stream);
    report(settled);
  } else {
    report(joinStretches(settled, text));
  }
}

function report(text: string): void {
  if (text === shown) return;
  shown = text;
  send('text', text);
}

function readOffline(samples: number[]): string {
  if (offline === undefined || samples.length === 0) return '';
  const stream = offline.createStream();
  stream.acceptWaveform({ samples: new Float32Array(samples), sampleRate: SAMPLE_RATE });
  offline.decode(stream);
  let text = offline.getResult(stream).text.trim();
  if (engine === 'fireRed') text = lowercasingShouts(text);
  return engine === 'fireRed' ? punctuate(text) : text;
}

function endsQuiet(samples: number[]): boolean {
  const count = SAMPLE_RATE / 3;
  if (samples.length <= count) return false;
  let sum = 0;
  for (let index = samples.length - count; index < samples.length; index += 1) {
    sum += samples[index] * samples[index];
  }
  return Math.sqrt(sum / count) < 0.01;
}

function decodeOffline(finalPass: boolean): void {
  if (offline === undefined || decoding || stopped || offlineSamples.length <= decodedCount) return;
  if (!finalPass && offlineSamples.length - decodedCount < SAMPLE_RATE / 3) return;
  decoding = true;
  try {
    const snapshot = offlineSamples.slice();
    const text = readOffline(snapshot);
    decodedCount = snapshot.length;
    const shouldCut = snapshot.length >= hardCut || (snapshot.length >= softCut && endsQuiet(snapshot));
    if (shouldCut) {
      settled = joinStretches(settled, text);
      offlineSamples = offlineSamples.slice(snapshot.length);
      decodedCount = 0;
    }
    report(shouldCut ? settled : joinStretches(settled, text));
  } finally {
    decoding = false;
  }
}

function finish(): void {
  stopped = true;
  if (online !== undefined && stream !== undefined) {
    stream.acceptWaveform({ samples: new Float32Array(SAMPLE_RATE * 4 / 5), sampleRate: SAMPLE_RATE });
    stream.inputFinished();
    while (online.isReady(stream)) online.decode(stream);
    const tail = online.getResult(stream).text.trim();
    const text = tail.length > 0 ? joinStretches(settled, punctuate(tail)) : settled;
    releaseModels();
    send('final', text);
    return;
  }
  if (offline !== undefined) {
    const tail = offlineSamples.length >= SAMPLE_RATE / 5 ? readOffline(offlineSamples) : '';
    const text = joinStretches(settled, tail);
    releaseModels();
    send('final', text);
    return;
  }
  releaseModels();
  send('final', '');
}

function lowercasingShouts(text: string): string {
  const gaps: string[] = [''];
  const words: string[] = [];
  for (const character of text) {
    const code = character.charCodeAt(0);
    if (code < 128 && /[A-Za-z]/.test(character)) {
      if (words.length < gaps.length) words.push('');
      words[words.length - 1] += character;
    } else {
      if (gaps.length === words.length) gaps.push('');
      gaps[gaps.length - 1] += character;
    }
  }
  const shouting: boolean[] = words.map((word: string): boolean => word === word.toUpperCase());
  const commonShort: Set<string> = new Set<string>([
    'A', 'I', 'AN', 'AM', 'AS', 'AT', 'BE', 'BY', 'DO', 'GO', 'HE', 'IF', 'IN', 'IS', 'IT', 'ME', 'MY', 'NO',
    'OF', 'OK', 'ON', 'OR', 'SO', 'TO', 'UP', 'US', 'WE', 'AND', 'ARE', 'BUT', 'CAN', 'DID', 'FOR', 'GET',
    'HAS', 'HOW', 'ITS', 'LET', 'NOT', 'NOW', 'OUR', 'OUT', 'SEE', 'SHE', 'THE', 'TOO', 'TRY', 'USE', 'WAS',
    'WHO', 'WHY', 'YES', 'YOU'
  ]);
  const lower: boolean[] = words.map((word: string, index: number): boolean => shouting[index] &&
    (word.length >= 4 || commonShort.has(word)));
  let changed = true;
  while (changed) {
    changed = false;
    for (let index = 0; index < words.length; index += 1) {
      if (lower[index] || !shouting[index]) continue;
      const before = index > 0 && lower[index - 1] && gaps[index].split(' ').join('').length === 0;
      const after = index + 1 < words.length && lower[index + 1] && gaps[index + 1].split(' ').join('').length === 0;
      if (before || after) {
        lower[index] = true;
        changed = true;
      }
    }
  }
  let result = '';
  for (let index = 0; index < gaps.length; index += 1) {
    result += gaps[index];
    if (index < words.length) result += lower[index] ? words[index].toLowerCase() : words[index];
  }
  return result;
}

port.onmessage = (event: MessageEvents): void => {
  const message = event.data as Record<string, Object>;
  const type = String(message['type'] ?? '');
  try {
    if (type === 'start') {
      startEngine(String(message['engine'] ?? ''), String(message['root'] ?? ''));
      send('ready');
    } else if (type === 'audio') {
      takePCM(message['pcm'] as ArrayBuffer);
    } else if (type === 'finish') {
      finish();
    } else if (type === 'cancel') {
      releaseModels();
      send('cancelled');
    }
  } catch (e) {
    releaseModels();
    send('error', e instanceof Error ? e.message : 'Local speech recognition failed.');
  }
};
