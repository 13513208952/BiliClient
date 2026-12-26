import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:audio_session/audio_session.dart';

class AudioSessionHandler {
  final Future<AudioSession> _ready = AudioSession.instance;
  PlPlayerController? _ducked;
  double _originalVolume = 0;
  Object? _interrupted;
  bool _shouldResume = false;

  Future<bool> setActive(bool active) async {
    return (await _ready).setActive(active);
  }

  AudioSessionHandler() {
    initSession();
  }

  Future<void> initSession() async {
    final _session = await _ready;
    await _session.configure(const AudioSessionConfiguration.music());

    _session.interruptionEventStream.listen(_onInterrupted);

    // 耳机拔出暂停
    _session.becomingNoisyEventStream.listen((_) {
      videoPlayerServiceHandler?.onPause?.call() ??
          PlPlayerController.pauseIfExists();
    });
  }

  void _onInterrupted(AudioInterruptionEvent event) {
    if (event.begin) {
      final player = PlPlayerController.instance;
      switch (event.type) {
        case .duck:
          if (_ducked == null &&
              player != null &&
              player.playerStatus.value.isPlaying) {
            _ducked = player;
            _originalVolume = player.volume.value;
            player.setVolume(player.volume.value * 0.5, showIndicator: false);
          }
        case .pause:
        case .unknown:
          _interrupted = videoPlayerServiceHandler?.onPlay ?? player;
          final isAudioPlaying = videoPlayerServiceHandler?.isPlaying;
          if (isAudioPlaying != null) {
            if (isAudioPlaying()) {
              _shouldResume = true;
              videoPlayerServiceHandler?.onPause?.call();
            }
          } else if (player != null && player.playerStatus.value.isPlaying) {
            _shouldResume = true;
            player.pause(isInterrupt: true);
          }
      }
    } else {
      switch (event.type) {
        case .duck:
          final player = PlPlayerController.instance;
          if (player != null && identical(player, _ducked)) {
            player.setVolume(_originalVolume, showIndicator: false);
          }
          _ducked = null;
        case .pause:
          final resume =
              _shouldResume &&
              identical(
                _interrupted,
                videoPlayerServiceHandler?.onPlay ??
                    PlPlayerController.instance,
              );
          _shouldResume = false;
          _interrupted = null;
          if (resume) {
            videoPlayerServiceHandler?.onPlay?.call() ??
                PlPlayerController.instance?.play();
          }
        case .unknown:
          _shouldResume = false;
          _interrupted = null;
      }
    }
  }
}
