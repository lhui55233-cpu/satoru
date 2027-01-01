import 'package:flutter/widgets.dart';

/// TickerMode mutes tickers, but a Timer also needs to stop on covered routes
/// and while the app has no visible view.
mixin VisibleTimers<T extends StatefulWidget> on State<T> {
  late final AppLifecycleListener _lifecycle;
  bool _routeEnabled = false;
  bool _visible = _appVisible(WidgetsBinding.instance.lifecycleState);

  static bool _appVisible(AppLifecycleState? state) =>
      state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;

  bool get timersEnabled => _routeEnabled && _visible;

  void pauseTimers();

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        final visible = _appVisible(state);
        if (_visible == visible) return;
        _visible = visible;
        if (!visible) pauseTimers();
        if (visible && _routeEnabled) setState(() {});
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeEnabled = TickerMode.valuesOf(context).enabled;
    if (!_routeEnabled) pauseTimers();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }
}
