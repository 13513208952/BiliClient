import 'dart:async';
import 'package:flutter/material.dart';
import 'package:visibility_detector/visibility_detector.dart';

class ExposureCard extends StatefulWidget {
  const ExposureCard({
    required super.key,
    this.onVisible,
    required this.onExposure,
    required this.child,
  });

  final VoidCallback? onVisible;
  final Future<void> Function() onExposure;
  final Widget child;

  @override
  State<ExposureCard> createState() => _VisibleCardState();
}

class _VisibleCardState extends State<ExposureCard> {
  Timer? _timer;
  bool _recorded = false;
  bool _visible = false;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => VisibilityDetector(
    key: widget.key!,
    onVisibilityChanged: (info) {
      if (!mounted) return;
      if (info.visibleFraction > 0) widget.onVisible?.call();
      if (_recorded) return;
      _visible = info.visibleFraction >= 0.5;
      if (!_visible) {
        _timer?.cancel();
        _timer = null;
        return;
      }
      _timer ??= Timer(const Duration(milliseconds: 300), () async {
        VisibilityDetectorController.instance.notifyNow();
        _timer = null;
        if (!mounted ||
            !_visible ||
            ModalRoute.of(context)?.isCurrent != true ||
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed) {
          return;
        }
        try {
          _recorded = true;
          await widget.onExposure();
        } catch (error, stack) {
          _recorded = false;
          FlutterError.reportError(
            FlutterErrorDetails(exception: error, stack: stack),
          );
        }
      });
    },
    child: widget.child,
  );
}
