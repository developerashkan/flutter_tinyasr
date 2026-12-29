# flutter_tinyasr

Offline speech to text for Flutter in 73 languages. The sound never leaves the device, and there is no account, key or
server. The engine adds about 1 MB to an app; the model of a language is downloaded when it is first used.

It is built on [tinyasr](https://github.com/dkaraush/tinyasr), a small and fast recognition engine. This package adds what
an app needs around it: the microphone, permission handling, model downloads, audio files and a Flutter-friendly API.

![Dictation: words appear in a lighter color while they may still change, then settle.](doc/dictation.png)

This is an unofficial package. It is not made or endorsed by the authors of tinyasr.

## Dictation

```dart
import 'package:flutter_tinyasr/flutter_tinyasr.dart';

final asr = TinyAsr(language: 'en');

// Asks for the microphone and, the first time, downloads the model (30 to 40 MB).
await asr.start();

// TinyAsr is a ChangeNotifier: the text grows while the user speaks.
ListenableBuilder(listenable: asr, builder: (context, _) => Text(asr.text));

final transcript = await asr.stop();
print(transcript.text);

asr.dispose();
```

Useful while listening:

| | |
| --- | --- |
| `asr.status` | `idle`, `preparing`, `ready`, `listening` or `finishing` |
| `asr.downloadProgress` | 0 to 1 during a download, otherwise null |
| `asr.words`, `asr.partialWords` | words that are final, and words that may still change |
| `asr.level` | loudness from 0 to 1, for an animation |
| `asr.error` | why listening ended early, if it did |

Call `asr.prepare()` before the first `start()` to download at a moment that suits your app.

## Audio files

```dart
final transcript = await asr.transcribeFile(
  '/path/to/voice.m4a',
  onProgress: (progress) => print('${(progress * 100).round()}%'),
);
for (final word in transcript.words) {
  print('${word.start} ${word.text}');
}
```

| Format | Android | iOS, macOS | Linux, Windows |
| --- | --- | --- | --- |
| WAV (PCM) | yes | yes | yes |
| M4A, MP3 and other formats the system decodes | yes | yes | no |

## Languages

`TinyAsrModels.languages` lists every language with its English and native name. Codes such as `en_US`, `pt-BR` and `zh-TW`
are understood, so you can pass the locale of the device.

One recording is recognized in one language. If you do not know which, ask first:

```dart
final found = await TinyAsr.detectLanguage(path, candidates: ['en', 'es', 'hi']);
if (found != null) await asr.setLanguage(found.language);
```

## Options

```dart
TinyAsr(
  language: 'en',
  paragraphs: true, // split long text into paragraphs
  context: TinyAsrContext(title: 'Kubernetes, Grafana'), // names and terms to prefer
  store: TinyAsrModelStore(mirrors: [Uri.parse('https://models.example.com/')]), // your own server first
);
```

Every downloaded file is checked against a SHA-256 that is part of this package, whichever server it came from. Interrupted
downloads continue where they stopped.

For full control there are `TinyAsrEngine` and `TinyAsrSession`: load model files yourself, push your own samples and receive
typed events.

## Setup

**iOS and macOS**: add the reason for using the microphone to `Info.plist`.

```xml
<key>NSMicrophoneUsageDescription</key>
<string>To write down what you say.</string>
```

**macOS**: also add these to both `.entitlements` files.

```xml
<key>com.apple.security.device.audio-input</key>
<true/>
<key>com.apple.security.network.client</key>
<true/>
```

**Android**: nothing. The permissions come with the package.

**Linux**: the microphone needs `parecord`, from the package `pulseaudio-utils`.

**Rust**: building your app compiles the engine, which needs [Rust](https://rustup.rs) on the computer that builds it. Users
of the app need nothing. <!-- Remove this paragraph once prebuilt engines are pinned: see CONTRIBUTING.md. -->

| | Minimum |
| --- | --- |
| Flutter | 3.44 |
| Android | 7.0 (API 24) |
| iOS | 15 |
| macOS | 12 |

## What has been tested

Version 0.1.0 was run on Linux: the engine with real models, and the example app from microphone to text in English,
Spanish, Hindi, Japanese and Persian. The example also compiles for Android (arm64, armv7, x64), but has not been run on a
phone yet. The iOS, macOS and Windows parts have been neither compiled nor run. Reports are welcome.

## License

[Apache-2.0](LICENSE), like tinyasr and its models. It may be used in open and closed source apps, free or paid; keep the
license and the credits below with your app. Flutter's `showLicensePage` includes the license text by itself.

## Credits

- [tinyasr](https://github.com/dkaraush/tinyasr) and its models: Apache-2.0. The source, with a small change,
  is in [third_party/tinyasr](third_party/README.md).
- The models were trained mainly on [YODAS v3](https://huggingface.co/datasets/espnet/yodas3) by ESPnet, CC BY 3.0. The Uzbek
  model was made with [kotib.ai](https://kotib.ai/).
- Voice activity detection: [Silero VAD](https://github.com/snakers4/silero-vad), MIT.
- Recording: [record](https://pub.dev/packages/record).
