import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';

import '../core/navigation_service.dart';
import '../models/shared_trip_model.dart';
import '../screens/shared_trip_screen.dart';

/// Opens `myride://track-trip?...` links — a ride someone shared — on the
/// shared trip screen, whether the link launched the app or arrived while it
/// was already running.
///
/// Also a [NavigatorObserver], because of when a link can arrive. One that
/// launches the app lands while the splash is still deciding where to go,
/// and the splash leaves with `pushReplacementNamed`, which replaces whatever
/// is on top — a trip screen pushed then would be thrown away a moment later.
/// So a link waits until the launch flow has handed over to a real screen, and
/// watching the navigator is how it knows.
class DeepLinkService extends NavigatorObserver {
  DeepLinkService._();

  static final DeepLinkService instance = DeepLinkService._();

  /// Screens the app shows while it is still working out where to open.
  static const _launchRoutes = {'/', '/language'};

  StreamSubscription<Uri>? _subscription;
  SharedTripLink? _pending;
  bool _scheduled = false;

  /// Starts listening. The stream delivers the link that launched the app as
  /// well as any that arrive later, so nothing else needs to ask for it.
  void start() {
    _subscription ??= AppLinks().uriLinkStream.listen(
          _onLink,
          onError: (Object e) => debugPrint('[DeepLink] stream error: $e'),
        );
  }

  void _onLink(Uri uri) {
    final link = SharedTripLink.parse(uri);
    if (link == null) {
      debugPrint('[DeepLink] ignoring $uri');
      return;
    }
    _pending = link;
    _schedule();
  }

  /// Never navigates from inside a navigator callback, and never twice for
  /// one frame.
  void _schedule() {
    if (_pending == null || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _open();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _open() {
    final link = _pending;
    final navigator = NavigationService.navigator;
    if (link == null || navigator == null) return;

    final top = _topRouteName(navigator);
    // Still launching: the navigator callbacks below bring us back here once
    // the splash has handed over.
    if (_launchRoutes.contains(top)) return;

    _pending = null;
    // Already looking at this ride — a repeat delivery of the same link.
    if (top == SharedTripScreen.routeName(link.rideId)) return;

    navigator.push(SharedTripScreen.route(link));
  }

  /// The name of the route on top, read without popping anything.
  static String? _topRouteName(NavigatorState navigator) {
    String? name;
    navigator.popUntil((route) {
      name = route.settings.name;
      return true;
    });
    return name;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _schedule();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _schedule();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _schedule();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _schedule();
}
