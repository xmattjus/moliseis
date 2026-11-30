import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/repositories/admin_submission_draft_repository.dart';
import 'package:moliseis/routing/explicit_back.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/admin/auth/widgets/admin_login_screen.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submissions_view_model.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_dashboard_screen.dart';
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

class _AdminWorkspaceScreenState extends State<AdminWorkspaceScreen> {
  var _verificationQueued = false;

  @override
  void initState() {
    super.initState();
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
  void dispose() {
    widget.auth
      ..removeListener(_authChanged)
      ..cancelVerification();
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
      final auth = widget.auth;
      if (!mounted ||
          !auth.hasUnverifiedSession ||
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
    if (authority != null) {
      return _AuthorizedWorkspace(
        // A fresh subtree, Navigator and Dashboard per interval.
        key: ObjectKey(authority),
        auth: auth,
        authority: authority,
        onBack: _back,
      );
    }
    if (auth.verificationFailed) {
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
                'Il lavoro locale è conservato.',
              ),
              action: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: auth.requestVerification,
                    child: const Text('Riprova'),
                  ),
                  TextButton(
                    onPressed: auth.canLogout ? auth.requestLogout : null,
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

  @override
  void initState() {
    super.initState();
    final auth = widget.auth;
    final authority = widget.authority;
    // Bound before its initial read; never rebound to a successor interval.
    _dashboard = AdminSubmissionsViewModel(
      repository: context.read(),
      authorityValid: () => identical(auth.authority, authority),
    );
    unawaited(_dashboard.refreshSubmissions());
  }

  @override
  void dispose() {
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
            ),
          ),
        ],
      ),
    ),
  );
}
