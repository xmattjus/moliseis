import 'dart:async' show scheduleMicrotask;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The GoRouter-owned Workspace entry with Material route semantics.
class AdminWorkspacePage extends MaterialPage<void> {
  const AdminWorkspacePage({
    required super.child,
    required super.key,
    required super.name,
    required super.arguments,
    required super.restorationId,
  });

  @override
  Route<void> createRoute(BuildContext context) =>
      AdminWorkspacePageRoute<void>(
        settings: this,
        builder: (context) =>
            (ModalRoute.of(context)!.settings as AdminWorkspacePage).child,
      );
}

/// A Workspace or private Material route with Android gesture settlement.
class AdminWorkspacePageRoute<T> extends MaterialPageRoute<T> {
  AdminWorkspacePageRoute({required super.builder, super.settings});

  final _settlement = _PredictiveBackSettlement();
  ValueGetter<bool>? _landingAuthorityValid;
  ValueGetter<bool>? _gestureAuthorityValid;
  bool _presentationRetired = false;

  /// Binds a Dashboard's authority and returns its disposal callback.
  VoidCallback bindLandingAuthority(ValueGetter<bool> isValid) {
    _landingAuthorityValid = isValid;
    return () {
      if (identical(_landingAuthorityValid, isValid)) {
        _landingAuthorityValid = null;
      }
      if (identical(_gestureAuthorityValid, isValid)) {
        _gestureAuthorityValid = null;
        _presentationRetired = true;
      }
    };
  }

  @override
  void install() {
    super.install();
    if (defaultTargetPlatform == TargetPlatform.android) {
      final binding = WidgetsBinding.instance;
      // The Material transition registers its observer while building this
      // route. Flutter 3.47.5 visits observers in that registration order.
      final settlement = _settlement;
      binding.addPostFrameCallback((_) => settlement.register());
    }
  }

  @override
  void handleStartBackGesture({double progress = 0.0}) {
    _presentationRetired = false;
    if (defaultTargetPlatform == TargetPlatform.android) {
      _gestureAuthorityValid = _landingAuthorityValid;
    }
    super.handleStartBackGesture(progress: progress);
    _settlement.routeStarted = true;
  }

  @override
  void handleCommitBackGesture() {
    // Authority can end before listeners run or the Dashboard is disposed.
    final isValid = _gestureAuthorityValid;
    _gestureAuthorityValid = null;
    if (_presentationRetired || isValid?.call() == false) {
      handleCancelBackGesture();
      return;
    }
    super.handleCommitBackGesture();
  }

  @override
  void handleCancelBackGesture() {
    _gestureAuthorityValid = null;
    _presentationRetired = false;
    super.handleCancelBackGesture();
  }

  @override
  void dispose() {
    _landingAuthorityValid = null;
    _gestureAuthorityValid = null;
    final owner = navigator;
    if (_settlement.retire() && owner != null && owner.userGestureInProgress) {
      // The removed Material observer cannot stop this Navigator's gesture.
      owner.didStopUserGesture();
    }
    super.dispose();
  }
}

/// Keeps the binding's selected observer list nonempty until native settlement
/// if the Material observer is removed. Owns no route or navigation callback.
class _PredictiveBackSettlement with WidgetsBindingObserver {
  bool routeStarted = false;
  bool _selected = false;
  bool _retired = false;

  void register() {
    if (!_retired) WidgetsBinding.instance.addObserver(this);
  }

  bool retire() {
    _retired = true;
    if (!_selected) WidgetsBinding.instance.removeObserver(this);
    return _selected;
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (_retired) {
      // A new native start replaces the binding's previous selection.
      WidgetsBinding.instance.removeObserver(this);
      return false;
    }
    _selected = routeStarted;
    routeStarted = false;
    return _selected;
  }

  @override
  void handleCommitBackGesture() => _settle();

  @override
  void handleCancelBackGesture() => _settle();

  void _settle() {
    // The pinned binding iterates its selected list in place and leaves it
    // populated after settlement. Remove this observer once dispatch returns.
    scheduleMicrotask(() {
      _selected = false;
      WidgetsBinding.instance.removeObserver(this);
      register();
    });
  }
}
