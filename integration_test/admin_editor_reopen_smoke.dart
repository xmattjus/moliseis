import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/admin_external_event.dart';
import 'package:moliseis/ui/core/themes/base_theme_data.dart';
import 'package:moliseis/utils/result.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthChangeEvent;

import '../test/support/admin_editor_reopen_fixture.dart';
import '../test/support/admin_save_route_harness.dart';
import '../test/support/fake_repositories.dart';

/// Interactive native smoke for reopening an Admin Editor and leaving it.
///
/// Runs the production router, Workspace, Editor and ViewModel over in-memory
/// repositories: no network, account or production data. Start it with
/// `flutter run -t integration_test/admin_editor_reopen_smoke.dart`.
///
/// Detail reads and candidate searches stay pending until «Rispondi» or
/// «Errore» ends the oldest one. «Ricarica» reads an open detail again. The
/// strip shows each repository entry in order. «Rispondi tra 5 s» leaves time
/// to start and hold a Back gesture before the response arrives.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AdminEditorReopenSmoke());
}

class AdminEditorReopenSmoke extends StatefulWidget {
  const AdminEditorReopenSmoke({super.key});

  @override
  State<AdminEditorReopenSmoke> createState() => _AdminEditorReopenSmokeState();
}

class _AdminEditorReopenSmokeState extends State<AdminEditorReopenSmoke> {
  final _harness = AdminSaveRouteHarness();
  final _fixture = AdminEditorReopenFixture();
  final _pending = <void Function({required bool failed})>[];
  final _entries = <String>[];
  Timer? _delayed;

  /// Records one repository entry and holds it until the operator ends it.
  Future<Result<T>> _hold<T>(String label, T value) {
    final request = Completer<Result<T>>();
    setState(() => _entries.add(label));
    _pending.add(({required failed}) {
      request.complete(
        failed
            ? Result.error(TestException('Errore controllato'))
            : Result.success(value),
      );
    });
    return request.future;
  }

  void _settle({required bool failed}) {
    if (_pending.isEmpty) return;
    setState(() => _pending.removeAt(0)(failed: failed));
  }

  /// Answers during a system gesture, when Android sends no other touch.
  void _settleLater() {
    _delayed?.cancel();
    _delayed = Timer(const Duration(seconds: 5), () => _settle(failed: false));
  }

  @override
  void initState() {
    super.initState();
    _harness.repository
      ..listResult = Result.success([
        for (final id in [1, 2, 3])
          sampleAdminSubmission(id: id, name: 'Target $id'),
      ])
      ..onGetById = (id) {
        return _hold('dettaglio $id', _fixture.detail(id));
      }
      ..onEventCandidates = (_, _, _) {
        return _hold(
          'candidati',
          AdminEventCandidates(events: const [], pendingWarnings: const []),
        );
      };
    _harness.router.go('/admin');
  }

  void _replaceAuthority() => _harness.auth
    ..setUser(_harness.auth.client.currentUser)
    ..viewModel.reconcileLiveAuthority();

  void _signOut() => _harness.auth
    ..setUser(null)
    ..emit(AuthChangeEvent.signedOut);

  @override
  void dispose() {
    _delayed?.cancel();
    _harness.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Column(
      children: [
        Expanded(child: _harness.app(theme: BaseThemeData.get())),
        MediaQuery.fromView(
          view: View.of(context),
          child: Theme(
            data: ThemeData(),
            child: Material(
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'In sospeso: ${_pending.length} · '
                      'Entrate: ${_entries.join(', ')}',
                    ),
                    Wrap(
                      children: [
                        TextButton(
                          onPressed: () => _settle(failed: false),
                          child: const Text('Rispondi'),
                        ),
                        TextButton(
                          onPressed: _settleLater,
                          child: const Text('Rispondi tra 5 s'),
                        ),
                        TextButton(
                          onPressed: () => _settle(failed: true),
                          child: const Text('Errore'),
                        ),
                        TextButton(
                          onPressed: () => _harness.owner.requestLoad(
                            activation: _harness.owner.activation,
                          ),
                          child: const Text('Ricarica'),
                        ),
                        TextButton(
                          onPressed: _replaceAuthority,
                          child: const Text('Nuova sessione'),
                        ),
                        TextButton(
                          onPressed: _signOut,
                          child: const Text('Disconnetti'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
