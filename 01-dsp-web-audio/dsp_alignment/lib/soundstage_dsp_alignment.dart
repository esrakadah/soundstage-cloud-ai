/// Pure-Dart audio alignment, waveform peaks, and vocal onset detection.
///
/// Pipeline:
///
/// 1. Mono PCM in, for the master and for the take's camera audio.
/// 2. [Envelope]: rectify, box-average and decimate to about 1 kHz, remove
///    the slow trend, scale to unit RMS.
/// 3. [CrossCorrelation]: linear cross-correlation through a radix-2 [Fft].
///    The lag of the peak is where the song starts inside the take.
/// 4. [Aligner]: restrict the search to lags with enough overlap, score the
///    peak with a Pearson correlation (the confidence), then refine the lag
///    at about 8 kHz on the loudest ten seconds of the master.
/// 5. [WaveformPeaks] + [OnsetDetector]: reduce mono PCM into 20 ms peak
///    buckets once and snap human lyric taps to real vocal starts.
library;

import 'package:soundstage_dsp_alignment/soundstage_dsp_alignment.dart'
    show Aligner, CrossCorrelation, Envelope, Fft, OnsetDetector, WaveformPeaks;

export 'src/aligner.dart';
export 'src/alignment_result.dart';
export 'src/cross_correlation.dart';
export 'src/envelope.dart';
export 'src/fft.dart';
export 'src/onset_detector.dart';
export 'src/wav.dart';
export 'src/waveform_peaks.dart';
