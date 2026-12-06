import 'package:soundstage_web_audio_lab/src/web_audio/web_audio_synth_interface.dart';
import 'package:soundstage_web_audio_lab/src/web_audio/web_audio_synth_stub.dart'
    if (dart.library.js_interop) 'package:soundstage_web_audio_lab/src/web_audio/web_audio_synth_web.dart'
    as platform_synth;

export 'web_audio_synth_interface.dart';
export 'web_audio_waveform.dart';

WebAudioSynth createWebAudioSynth() => platform_synth.createPlatformSynth();
