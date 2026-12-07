import 'dart:async' show unawaited;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/repositories/admin_submission_draft_repository.dart';
import 'package:moliseis/routing/explicit_back.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/admin/auth/widgets/admin_login_screen.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submissions_view_model.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_dashboard_screen.dart';
import 'package:moliseis/ui/admin/workspace/widgets/admin_workspace_page_route.dart';
import 'package:moliseis/ui/core/ui/custom_back_button.dart';
import 'package:moliseis/ui/core/ui/empty_view.dart';
import 'package:provider/provider.dart';

/// The sole global Admin entry.
///
/// It shows Login, safe verification or one authorized private subtree whose
/// Navigator, Dashboard, modals, feedback and focus belong to exactly one
/// authority interval of this entry. Authority changes never navigate.
class AdminWorkspaceScreen extends StatefulWidget {
  const AdminWorkspaceScreen({required this.auth, super.key});

  final AdminAuthViewModel auth;

  @override
  State<AdminWorkspaceScreen> createState() => _AdminWorkspaceScreenState();
}

class _AdminWorkspaceScreenState extends State<AdminWorkspaceScreen>
    with WidgetsBindingObserver {
  ModalRoute<dynamic>? _route;
  var _verificationQueued = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.auth.addListener(_authChanged);
    _queueVerification();
  }

  @override
  void didUpdateWidget(AdminWorkspaceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.auth, widget.auth)) {
      oldWidget.auth.removeListener(_authChanged);
      widget.auth.addListener(_authChanged);
      _queueVerification();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (mounted &&
        _route?.isActive == true &&
        state == AppLifecycleState.resumed) {
      widget.auth.reconcileLiveAuthority();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.auth.removeListener(_authChanged);
    super.dispose();
  }

  void _authChanged() {
    if (!mounted) return;
    setState(() {});
    _queueVerification();
  }

  /// Fresh online authorization starts on entry, never from cached metadata.
  void _queueVerification() {
    if (_verificationQueued) return;
    _verificationQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _verificationQueued = false;
      if (!mounted || _route?.isActive != true) return;
      final auth = widget.auth..reconcileLiveAuthority();
      if (!auth.hasUnverifiedSession ||
          auth.isVerifying ||
          auth.verificationFailed) {
        return;
      }
      auth.requestVerification();
    });
  }

  /// Explicit landing Back uses this GoRouter-owned page's departure policy.
  void _back() {
    if (mounted) requestExplicitBack(context);
  }

  @override
  Widget build(BuildContext context) {
    final auth = widget.auth;
    final authority = auth.authority;
    if (authority != null &&
        auth.ownsLiveAuthority(
          authority,
          deferNotification:
              SchedulerBinding.instance.schedulerPhase ==
              SchedulerPhase.persistentCallbacks,
        )) {
      return _AuthorizedWorkspace(
        // A fresh subtree, Navigator and Dashboard per interval.
        key: ObjectKey(authority),
        auth: auth,
        authority: authority,
        onBack: _back,
      );
    }
    if (auth.verificationFailed) {
      bool ownsFailedPresentation() =>
          mounted &&
          _route?.isCurrent == true &&
          identical(widget.auth, auth) &&
          auth.verificationFailed;
      return Scaffold(
        appBar: AppBar(
          leading: const CustomBackButton(),
          title: const Text('Area redazione'),
        ),
        body: Center(
          child: SingleChildScrollView(
            child: EmptyView.error(
              text: const Text(
                'Impossibile verificare l’accesso all’area redazione. '
                'Il lavoro già salvato nella bozza locale resta conservato.',
              ),
              action: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () {
                      if (ownsFailedPresentation()) auth.requestVerification();
                    },
                    child: const Text('Riprova'),
                  ),
                  TextButton(
                    onPressed: auth.canLogout
                        ? () {
                            if (ownsFailedPresentation()) auth.requestLogout();
                          }
                        : null,
                    child: const Text('Esci'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (auth.isVerifying || auth.hasUnverifiedSession) {
      return Scaffold(
        appBar: AppBar(
          leading: const CustomBackButton(),
          title: const Text('Area redazione'),
        ),
        body: const Center(
          child: EmptyView.loading(text: Text('Verifica dell’accesso...')),
        ),
      );
    }
    return AdminLoginScreen(viewModel: auth);
  }
}

/// Private presentation of one authority interval within one entry.
class _AuthorizedWorkspace extends StatefulWidget {
  const _AuthorizedWorkspace({
    required this.auth,
    required this.authority,
    required this.onBack,
    super.key,
  });

  final AdminAuthViewModel auth;
  final AdminAuthority authority;
  final VoidCallback onBack;

  @override
  State<_AuthorizedWorkspace> createState() => _AuthorizedWorkspaceState();
}

class _AuthorizedWorkspaceState extends State<_AuthorizedWorkspace> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  late final AdminSubmissionsViewModel _dashboard;
  bool _bound = false;
  ModalRoute<dynamic>? _route;
  VoidCallback? _unbindLandingAuthority;

  bool _sourceActive() => mounted && _route?.isActive == true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_bound) return;
    _bound = true;
    _route = ModalRoute.of(context);
    final auth = widget.auth;
    final authority = widget.authority;
    final entry = _route;
    if (entry is AdminWorkspacePageRoute<void>) {
      _unbindLandingAuthority = entry.bindLandingAuthority(
        () => auth.ownsLiveAuthority(authority),
      );
    }
    // Bound before its initial read; never rebound to a successor interval.
    _dashboard = AdminSubmissionsViewModel(
      repository: context.read(),
      authorityValid: () =>
          _sourceActive() &&
          auth.ownsLiveAuthority(
            authority,
            deferNotification:
                SchedulerBinding.instance.schedulerPhase ==
                SchedulerPhase.persistentCallbacks,
          ),
    );
    unawaited(_dashboard.refreshSubmissions());
  }

  @override
  void dispose() {
    _unbindLandingAuthority?.call();
    _dashboard.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NavigatorPopHandler(
    // System Back first unwinds the private Navigator; at the Dashboard
    // landing the Workspace page keeps its ordinary platform behavior.
    onPopWithResult: (_) => _navigatorKey.currentState?.maybePop(),
    child: ScaffoldMessenger(
      child: Navigator(
        key: _navigatorKey,
        onGenerateInitialRoutes: (_, _) => [
          MaterialPageRoute<void>(
            builder: (context) => AdminDashboardScreen(
              viewModel: _dashboard,
              authViewModel: widget.auth,
              authority: widget.authority,
              editorViewModel: context.read<AdminSubmissionEditorViewModel>(),
              draftRepository: context.read<AdminSubmissionDraftRepository>(),
              onBack: widget.onBack,
              workspaceActive: _sourceActive,
            ),
          ),
        ],
      ),
    ),
  );
}
