import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Claims drags on the system navigation bar edges so revealing the bar does
/// not scroll the app. Taps and other gestures pass through.
class SystemEdgeGestureGuard extends StatefulWidget {
  const SystemEdgeGestureGuard({super.key, required this.child});

  final Widget child;

  @override
  State<SystemEdgeGestureGuard> createState() => _SystemEdgeGestureGuardState();
}

class _SystemEdgeGestureGuardState extends State<SystemEdgeGestureGuard>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('roxum/system_ui');

  EdgeInsets _barInsets = EdgeInsets.zero;
  int _loadGeneration = 0;
  bool? _lastKeyboardVisible;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadInsets();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final wasKeyboardVisible = _lastKeyboardVisible;
    if (keyboardVisible == wasKeyboardVisible) return;
    _lastKeyboardVisible = keyboardVisible;
    _setImeVisible(keyboardVisible);
    if (wasKeyboardVisible == true && !keyboardVisible) {
      _loadInsets();
    }
  }

  @override
  void didChangeMetrics() {
    if (_lastKeyboardVisible == true) return;
    _loadInsets();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadInsets();
  }

  @override
  void dispose() {
    _loadGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _loadInsets() async {
    final generation = ++_loadGeneration;
    try {
      final result = await _channel.invokeMapMethod<String, double>(
        'getNavigationBarInsets',
      );
      if (!mounted || generation != _loadGeneration || result == null) return;
      final nextInsets = EdgeInsets.fromLTRB(
        result['left'] ?? 0,
        0,
        result['right'] ?? 0,
        result['bottom'] ?? 0,
      );
      if (nextInsets == _barInsets) return;
      setState(() => _barInsets = nextInsets);
    } on PlatformException {
      // Keep the current band if the platform cannot report it.
    } on MissingPluginException {
      // Keep the current band if the channel is unavailable.
    } catch (error) {
      debugPrint('Failed to read navigation bar insets: $error');
    }
  }

  Future<void> _setImeVisible(bool visible) async {
    try {
      await _channel.invokeMethod<void>('setImeVisible', {
        'visible': visible,
      });
    } on PlatformException {
      _lastKeyboardVisible = null;
    } on MissingPluginException {
      _lastKeyboardVisible = null;
    } catch (error) {
      _lastKeyboardVisible = null;
      debugPrint('Failed to report keyboard visibility: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final gestureSettings = MediaQuery.maybeGestureSettingsOf(context);

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (!keyboardVisible && _barInsets.bottom > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: _barInsets.bottom,
            child: _GuardBand(
              key: const ValueKey('bottom'),
              gestures: _upwardGestures(gestureSettings),
            ),
          ),
        if (!keyboardVisible && _barInsets.left > 0)
          Positioned(
            left: 0,
            top: 0,
            bottom: _barInsets.bottom,
            width: _barInsets.left,
            child: _GuardBand(
              key: const ValueKey('left'),
              gestures: _inwardGestures(
                gestureSettings,
                inwardIsPositive: true,
              ),
            ),
          ),
        if (!keyboardVisible && _barInsets.right > 0)
          Positioned(
            right: 0,
            top: 0,
            bottom: _barInsets.bottom,
            width: _barInsets.right,
            child: _GuardBand(
              key: const ValueKey('right'),
              gestures: _inwardGestures(
                gestureSettings,
                inwardIsPositive: false,
              ),
            ),
          ),
      ],
    );
  }
}

class _GuardBand extends StatelessWidget {
  const _GuardBand({super.key, required this.gestures});

  final Map<Type, GestureRecognizerFactory> gestures;

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      gestures: gestures,
      child: const SizedBox.expand(),
    );
  }
}

// The empty start handler is required for the recognizer to win.
Map<Type, GestureRecognizerFactory> _upwardGestures(
  DeviceGestureSettings? gestureSettings,
) {
  return <Type, GestureRecognizerFactory>{
    _UpwardDragGestureRecognizer:
        GestureRecognizerFactoryWithHandlers<_UpwardDragGestureRecognizer>(
          () => _UpwardDragGestureRecognizer(),
          (instance) => instance
            ..gestureSettings = gestureSettings
            ..onStart = (_) {},
        ),
  };
}

Map<Type, GestureRecognizerFactory> _inwardGestures(
  DeviceGestureSettings? gestureSettings, {
  required bool inwardIsPositive,
}) {
  return <Type, GestureRecognizerFactory>{
    _InwardHorizontalDragGestureRecognizer:
        GestureRecognizerFactoryWithHandlers<
          _InwardHorizontalDragGestureRecognizer
        >(
          () => _InwardHorizontalDragGestureRecognizer(
            inwardIsPositive: inwardIsPositive,
          ),
          (instance) => instance
            ..gestureSettings = gestureSettings
            ..inwardIsPositive = inwardIsPositive
            ..onStart = (_) {},
        ),
  };
}

class _UpwardDragGestureRecognizer extends VerticalDragGestureRecognizer {
  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    if (globalDistanceMoved >= 0) return false;
    return super.hasSufficientGlobalDistanceToAccept(
      pointerDeviceKind,
      deviceTouchSlop,
    );
  }
}

class _InwardHorizontalDragGestureRecognizer
    extends HorizontalDragGestureRecognizer {
  _InwardHorizontalDragGestureRecognizer({required this.inwardIsPositive});

  bool inwardIsPositive;

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    if (inwardIsPositive ? globalDistanceMoved <= 0 : globalDistanceMoved >= 0) {
      return false;
    }
    return super.hasSufficientGlobalDistanceToAccept(
      pointerDeviceKind,
      deviceTouchSlop,
    );
  }
}
