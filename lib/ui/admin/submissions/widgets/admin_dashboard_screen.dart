import 'dart:async' show unawaited;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/admin_submission_draft.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/repositories/admin_submission_draft_repository.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submissions_view_model.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_route.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_list_item.dart';
import 'package:moliseis/ui/core/ui/custom_back_button.dart';
import 'package:moliseis/ui/core/ui/custom_snack_bar.dart';
import 'package:moliseis/ui/core/ui/empty_view.dart';
import 'package:moliseis/utils/extensions/extensions.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

/// Moderation dashboard for loading, filtering, and opening submissions.
///
/// One Dashboard is built per Admin authority interval and Workspace entry.
/// It is the only opener of the local Editor.
class AdminDashboardScreen extends StatefulWidget {
  /// Creates the Dashboard bound at construction to [authority].
  const AdminDashboardScreen({
    required this.viewModel,
    required this.authViewModel,
    required this.authority,
    required this.editorViewModel,
    required this.onBack,
    this.draftRepository,
    super.key,
  });

  /// The dashboard list state, bound to the same [authority].
  final AdminSubmissionsViewModel viewModel;

  /// The staff session state used to log out.
  final AdminAuthViewModel authViewModel;

  /// The interval this Dashboard belongs to; it is never rebound.
  final AdminAuthority authority;

  /// Application-owned Editor opened locally by this Dashboard.
  final AdminSubmissionEditorViewModel editorViewModel;

  /// Delegates explicit landing Back to the enclosing Workspace page.
  final VoidCallback onBack;

  /// Account-checked recovery lookup for the inline recovery card.
  final AdminSubmissionDraftRepository? draftRepository;

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  static const _filters = <AdminSubmissionStatus?>[
    null,
    AdminSubmissionStatus.pending,
    AdminSubmissionStatus.accepted,
    AdminSubmissionStatus.rejected,
  ];

  int _lookup = 0;
  (bool, AdminSubmissionStatus?)? _selection;
  Object? _manualRefresh;
  // Dismissed reads retain their prior placeholders until safe settlement.
  final _manualReads =
      <(AdminSubmissionsViewModel, bool), ({Object token, bool hadError})>{};
  // Preserve scroll ownership when the selected lane replaces its indicator.
  final _scrollKey = GlobalKey<NestedScrollViewState>();
  // One synchronous Editor selection across every opening path.
  ({Object token, _RecoveryIdentity? recovery})? _opening;
  _RecoveryIdentity? _candidate;
  final _suppressed = <_RecoveryIdentity>{};

  @override
  void initState() {
    super.initState();
    _selection = (widget.viewModel.showIgnored, widget.viewModel.filter);
    widget.viewModel.addListener(_onSelection);
    unawaited(_lookupRecovery());
  }

  @override
  void dispose() {
    widget.viewModel.removeListener(_onSelection);
    _lookup++;
    _opening = null;
    super.dispose();
  }

  /// This Dashboard still owns its interval, list state and local landing.
  bool _live() =>
      mounted &&
      identical(widget.authViewModel.authority, widget.authority) &&
      !widget.viewModel.isDisposed &&
      ModalRoute.of(context)?.isCurrent != false;

  void _onSelection() {
    if (!mounted) return;
    final owner = widget.viewModel;
    final selection = (owner.showIgnored, owner.filter);
    if (selection == _selection && !owner.isDisposed) return;
    _selection = selection;
    // Selection revokes refresh feedback independently of draft eligibility.
    setState(() => _manualRefresh = null);
  }

  void _back() {
    if (_live()) widget.onBack();
  }

  _RecoveryIdentity? _identity(AdminSubmissionDraft? draft) {
    if (draft == null ||
        draft.owner.accountId != widget.authority.accountId ||
        draft.navigationIntent == null) {
      return null;
    }
    return (owner: draft.owner, nonce: draft.navigationIntent!.requestNonce);
  }

  /// Reads the exact eligible request; null on failure or ineligibility.
  Future<_RecoveryIdentity?> _readRecovery() async {
    final drafts = widget.draftRepository;
    if (drafts == null) return null;
    final result = await drafts.loadNavigationDraft(
      accountId: widget.authority.accountId,
    );
    return result is Success<AdminSubmissionDraft?>
        ? _identity(result.value)
        : null;
  }

  Future<void> _lookupRecovery() async {
    final revision = ++_lookup;
    final identity = await _readRecovery();
    if (!_live() || revision != _lookup) return;
    setState(() => _candidate = _eligibleRecovery(identity));
  }

  _RecoveryIdentity? _eligibleRecovery(_RecoveryIdentity? identity) =>
      _suppressed.contains(identity) ? null : identity;

  void _dismissRecovery(_RecoveryIdentity identity) {
    if (!_live() || _candidate != identity) return;
    setState(() {
      _suppressed.add(identity);
      _candidate = null;
      if (_opening?.recovery == identity) _opening = null;
    });
  }

  Future<void> _resumeRecovery(_RecoveryIdentity identity) async {
    if (!_live() || _candidate != identity || _opening != null) return;
    final reservation = Object();
    _opening = (token: reservation, recovery: identity);
    _lookup++;
    final fresh = await _readRecovery();
    if (!identical(_opening?.token, reservation)) return;
    if (!_live() || fresh != identity) {
      _opening = null;
      if (_live()) setState(() => _candidate = _eligibleRecovery(fresh));
      return;
    }
    await _presentEditor(
      reservation,
      submissionId: identity.owner.submissionId,
      sessionId: identity.owner.sessionId,
      recovery: identity,
    );
  }

  /// Reopens the app-owned session that owes an explicit checkpoint.
  Future<void> _resumeActive() async {
    final active = widget.editorViewModel.activation;
    if (!_live() ||
        _opening != null ||
        active == null ||
        active.owner.accountId != widget.authority.accountId ||
        !widget.editorViewModel.isActivationCurrent(active)) {
      return;
    }
    final reservation = Object();
    _opening = (token: reservation, recovery: null);
    await _presentEditor(
      reservation,
      submissionId: active.owner.submissionId,
      sessionId: active.owner.sessionId,
    );
  }

  Future<void> _openEditor(
    AdminSubmissionsViewModel owner, {
    int? submissionId,
    bool pending = false,
  }) async {
    if (!_live() || !identical(owner, widget.viewModel) || _opening != null) {
      return;
    }
    if (pending &&
        (!owner.canOpenPendingSubmission ||
            owner.unignoredPendingId != submissionId)) {
      return;
    }
    final reservation = Object();
    _opening = (token: reservation, recovery: null);
    await _presentEditor(reservation, submissionId: submissionId);
  }

  /// Pushes one local Editor and handles its normal return.
  Future<void> _presentEditor(
    Object reservation, {
    int? submissionId,
    String? sessionId,
    _RecoveryIdentity? recovery,
  }) async {
    final editor = widget.editorViewModel;
    final result = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(
        builder: (_) => AdminSubmissionEditorRoute(
          viewModel: editor,
          auth: widget.authViewModel,
          authority: widget.authority,
          submissionId: submissionId,
          sessionId: sessionId,
        ),
      ),
    );
    if (!identical(_opening?.token, reservation)) return;
    _opening = null;
    // Retirement never refreshes; only a normal return under live ownership.
    if (!_live()) return;
    unawaited(widget.viewModel.refreshAfterEditorChange());
    if (recovery != null) {
      final activation = editor.activation;
      if (activation?.owner == recovery.owner &&
          editor.isActivationCurrent(activation)) {
        _suppressed.add(recovery);
      }
    }
    unawaited(_lookupRecovery());
    if (identical(result, adminEditorResumeActive)) {
      unawaited(_resumeActive());
    }
  }

  Future<void> _refreshSubmissions(AdminSubmissionsViewModel owner) {
    if (!_live() || !identical(owner, widget.viewModel)) {
      return Future<void>.value();
    }
    return owner.refreshSubmissions();
  }

  Future<void> _refreshIgnoredSources(AdminSubmissionsViewModel owner) {
    if (!_live() || !identical(owner, widget.viewModel)) {
      return Future<void>.value();
    }
    return owner.refreshIgnoredSources();
  }

  Future<void> _refreshVisible(AdminSubmissionsViewModel owner) async {
    if (!_live() || !identical(owner, widget.viewModel)) return;
    final readKey = (owner, owner.showIgnored);
    final hadError = owner.showIgnored
        ? owner.loadIgnoredSnapshot.hasFailure
        : owner.error;
    final operation = owner.startSelectedLaneRefresh();
    if (operation == null) return;
    unawaited(_lookupRecovery());
    final progress = Object();
    _manualReads[readKey] = (token: progress, hadError: hadError);
    setState(() => _manualRefresh = progress);
    final outcome = await operation.settled;
    if (!mounted) return;
    if (identical(_manualReads[readKey]?.token, progress)) {
      setState(() => _manualReads.remove(readKey));
    }
    if (!identical(_manualRefresh, progress)) return;
    setState(() => _manualRefresh = null);
    if (!_live() || !identical(owner, widget.viewModel)) return;
    if (outcome.outcome == AdminDashboardRefreshOutcome.expectedFailure ||
        outcome.outcome == AdminDashboardRefreshOutcome.unexpectedFailure) {
      showSnackBar(
        context: context,
        textContent:
            "Si è verificato un errore durante l'aggiornamento dei contenuti",
        type: SnackBarType.error,
      );
    }
  }

  void _dismissRefresh(Object progress) {
    if (!mounted) return;
    if (!identical(_manualRefresh, progress)) return;
    setState(() => _manualRefresh = null);
  }

  void _logout(AdminAuthViewModel auth) {
    if (!_live() || !identical(widget.authViewModel, auth)) return;
    // Logout ends the interval; the Workspace entry shows Login in place.
    auth.requestLogout();
  }

  Widget _recoveryCard() => ListenableBuilder(
    listenable: widget.editorViewModel,
    builder: (context, _) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [_activeCheckpointCard(), _interruptedCard()],
    ),
  );

  /// Accepted remote fields still owe an explicit checkpoint.
  Widget _activeCheckpointCard() {
    final editor = widget.editorViewModel;
    final active = editor.activation;
    if (active == null ||
        active.owner.accountId != widget.authority.accountId ||
        !editor.isActivationCurrent(active) ||
        !editor.pendingRecoveryCheckpoint) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Card(
        key: const ValueKey('admin_active_checkpoint_card'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Salva nella bozza locale i campi remoti accettati '
                'prima di aprire un altro contributo.',
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  key: const ValueKey('admin_return_active_editor'),
                  onPressed: () => unawaited(_resumeActive()),
                  child: const Text('Torna all’editor corrente'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _interruptedCard() {
    final identity = _candidate;
    if (identity == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Card(
        key: const ValueKey('admin_recovery_card'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Hai una modifica interrotta da recuperare.'),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => _dismissRecovery(identity),
                    child: const Text('Ignora'),
                  ),
                  TextButton(
                    onPressed: () => unawaited(_resumeRecovery(identity)),
                    child: const Text('Riprendi'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actions(
    BuildContext context,
    AdminSubmissionsViewModel owner,
    AdminAuthViewModel auth,
  ) {
    final refresh = owner.canRefreshSelectedLane
        ? () => unawaited(_refreshVisible(owner))
        : null;
    final logout = auth.canLogout ? () => _logout(auth) : null;
    if (context.windowSizeClass.isCompact) {
      return MenuAnchor(
        menuChildren: [
          MenuItemButton(
            onPressed: refresh,
            leadingIcon: const Icon(Symbols.sync, weight: 500),
            child: const Text('Aggiorna'),
          ),
          MenuItemButton(
            onPressed: logout,
            leadingIcon: const Icon(Symbols.logout),
            child: const Text('Logout'),
          ),
        ],
        builder: (_, controller, _) => IconButton(
          onPressed: () {
            if (!mounted) return;
            if (!_live()) return;
            controller.isOpen ? controller.close() : controller.open();
          },
          tooltip: 'Altro',
          icon: const Icon(Symbols.more_vert, weight: 900),
        ),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          onPressed: refresh,
          tooltip: 'Aggiorna i contenuti',
          icon: const Icon(Symbols.sync, weight: 500),
        ),
        IconButton(
          onPressed: logout,
          tooltip: 'Esegui il logout',
          icon: const Icon(Symbols.logout),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.authViewModel,
    // A retired interval's data has no rendering path, even before teardown.
    builder: (context, _) =>
        identical(widget.authViewModel.authority, widget.authority)
        ? _buildDashboard(context)
        : const SizedBox.shrink(),
  );

  Widget _buildDashboard(BuildContext context) {
    final viewModel = widget.viewModel;

    return Scaffold(
      body: RefreshIndicator.noSpinner(
        key: ValueKey((viewModel, viewModel.showIgnored)),
        onRefresh: () => _refreshVisible(viewModel),
        notificationPredicate: (notification) {
          return notification.depth == 1;
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            Visibility(
              visible: _manualRefresh == null,
              maintainState: true,
              child: NestedScrollView(
                key: _scrollKey,
                headerSliverBuilder: (context, _) {
                  return [
                    SliverOverlapAbsorber(
                      handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                        context,
                      ),
                      sliver: SliverAppBar(
                        title: const Text('Area redazione'),
                        leading: CustomBackButton(onPressed: _back),
                        actions: <Widget>[
                          ListenableBuilder(
                            listenable: Listenable.merge([
                              widget.authViewModel,
                              viewModel,
                            ]),
                            builder: (context, _) => _actions(
                              context,
                              viewModel,
                              widget.authViewModel,
                            ),
                          ),
                        ],
                        floating: true,
                        snap: true,
                        forceMaterialTransparency: true,
                      ),
                    ),
                    SliverAppBar(
                      flexibleSpace: FlexibleSpaceBar(
                        background: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: ListenableBuilder(
                              listenable: viewModel,
                              builder: (context, _) {
                                return ToggleButtons(
                                  borderRadius:
                                      context.appShapes.circular.cornerFull,
                                  constraints: const BoxConstraints(
                                    minHeight: 40,
                                    maxHeight: 40,
                                  ),
                                  isSelected: [
                                    ..._filters.map(
                                      (status) =>
                                          !viewModel.showIgnored &&
                                          viewModel.filter == status,
                                    ),
                                    viewModel.showIgnored,
                                  ],
                                  onPressed: (index) {
                                    if (!mounted) return;
                                    if (!_live()) return;
                                    if (index == _filters.length) {
                                      viewModel.setIgnoredFilter();
                                      unawaited(
                                        _refreshIgnoredSources(viewModel),
                                      );
                                    } else {
                                      viewModel.setFilter(_filters[index]);
                                    }
                                  },
                                  children: const [
                                    Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                      child: Text('Tutti'),
                                    ),
                                    Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                      child: Text('Da revisionare'),
                                    ),
                                    Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                      child: Text('Accettati'),
                                    ),
                                    Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                      child: Text('Rifiutati'),
                                    ),
                                    Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                      child: Text('Fonti ignorate'),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                      automaticallyImplyLeading: false,
                      elevation: 0,
                      scrolledUnderElevation: 0,
                      backgroundColor: Theme.of(context).colorScheme.surface,
                      pinned: true,
                    ),
                  ];
                },
                body: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    // Independent of remote list loading, empty or error state.
                    SliverToBoxAdapter(child: _recoveryCard()),
                    ListenableBuilder(
                      listenable: viewModel,
                      builder: (context, _) {
                        final manualRead =
                            _manualReads[(viewModel, viewModel.showIgnored)];
                        final hasFailure =
                            manualRead?.hadError ??
                            (viewModel.showIgnored
                                ? viewModel.loadIgnoredSnapshot.hasFailure
                                : viewModel.error);
                        if (viewModel.showIgnored) {
                          if (viewModel.loadIgnoredSnapshot.isRunning &&
                              viewModel.ignoredSources.isEmpty &&
                              manualRead == null) {
                            return const SliverFillRemaining(
                              child: EmptyView.loading(
                                text: Text('Caricamento fonti ignorate...'),
                              ),
                            );
                          }
                          return SliverList.list(
                            children: [
                              // Keep the action below the pinned filter.
                              const SizedBox(height: kToolbarHeight + 16),
                              if (hasFailure)
                                ListTile(
                                  title: const Text(
                                    'Impossibile caricare le fonti ignorate',
                                  ),
                                  trailing: TextButton(
                                    onPressed: () =>
                                        _refreshIgnoredSources(viewModel),
                                    child: const Text('Riprova'),
                                  ),
                                ),
                              if (viewModel.unIgnoreSnapshot.hasFailure)
                                const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Text(
                                    'Impossibile riattivare la fonte. Riprova.',
                                  ),
                                ),
                              if (viewModel.unIgnoreSnapshot.completed)
                                const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Text('Fonte riattivata'),
                                ),
                              if (viewModel.unignoredPendingId
                                  case final pending?
                                  when viewModel.canOpenPendingSubmission)
                                TextButton(
                                  onPressed: () => _openEditor(
                                    viewModel,
                                    submissionId: pending,
                                    pending: true,
                                  ),
                                  child: const Text('Apri revisione in attesa'),
                                ),
                              if (viewModel.ignoredSources.isEmpty &&
                                  !hasFailure)
                                const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Text('Nessuna fonte ignorata'),
                                ),
                              for (final source in viewModel.ignoredSources)
                                ListTile(
                                  key: ValueKey(
                                    'admin_ignored_source_${source.id}',
                                  ),
                                  title: Text(source.name),
                                  subtitle: Text(
                                    [
                                      source.provider,
                                      source.externalId,
                                      if (source.occurrenceKey != null)
                                        source.occurrenceKey,
                                      source.ignoredAt,
                                    ].join(' · '),
                                  ),
                                  trailing: TextButton(
                                    onPressed: viewModel.canUnIgnore
                                        ? () {
                                            if (!mounted) return;
                                            if (!_live()) return;
                                            viewModel.requestUnIgnore(
                                              source.id,
                                            );
                                          }
                                        : null,
                                    child: const Text('Riattiva fonte'),
                                  ),
                                ),
                            ],
                          );
                        }
                        if (viewModel.loading &&
                            !viewModel.hasData &&
                            manualRead == null) {
                          return const SliverFillRemaining(
                            hasScrollBody: false,
                            child: EmptyView.loading(
                              text: Text('Caricamento in corso...'),
                            ),
                          );
                        }
                        if (hasFailure && !viewModel.hasData) {
                          return SliverFillRemaining(
                            hasScrollBody: false,
                            child: EmptyView.error(
                              text: const Text(
                                'Impossibile caricare i contributi',
                              ),
                              action: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                                child: FilledButton(
                                  onPressed: () =>
                                      _refreshSubmissions(viewModel),
                                  child: const Text('Riprova'),
                                ),
                              ),
                            ),
                          );
                        }
                        if (!viewModel.hasData) {
                          return const SliverFillRemaining(
                            hasScrollBody: false,
                            child: EmptyView(
                              icon: Icon(Symbols.inbox),
                              text: Text('Nessun contributo da mostrare'),
                            ),
                          );
                        }

                        final filteredItems = viewModel.filteredItems;
                        if (filteredItems.isEmpty) {
                          return const SliverFillRemaining(
                            hasScrollBody: false,
                            child: EmptyView(
                              icon: Icon(Symbols.filter_alt_off),
                              text: Text(
                                'Nessun contributo corrisponde al filtro '
                                'selezionato',
                              ),
                            ),
                          );
                        }

                        return SliverList.builder(
                          itemCount: filteredItems.length,
                          itemBuilder: (context, index) {
                            final item = filteredItems[index];
                            return Padding(
                              padding: EdgeInsets.fromLTRB(
                                16,
                                index == 0 ? 16 : 0,
                                16,
                                index == filteredItems.length - 1 ? 16 : 8,
                              ),
                              child: AdminSubmissionListItem(
                                summary: item,
                                onTap: () => _openEditor(
                                  viewModel,
                                  submissionId: item.id,
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            if (_manualRefresh case final progress?)
              Positioned.fill(
                child: Scaffold(
                  appBar: AppBar(
                    title: const Text('Area redazione'),
                    leading: CustomBackButton(onPressed: _back),
                    actions: [
                      ListenableBuilder(
                        listenable: Listenable.merge([
                          widget.authViewModel,
                          viewModel,
                        ]),
                        builder: (context, _) =>
                            _actions(context, viewModel, widget.authViewModel),
                      ),
                    ],
                  ),
                  body: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const EmptyView.loading(
                            text: Text('Caricamento in corso'),
                          ),
                          MergeSemantics(
                            child: Semantics(
                              hint:
                                  'Termina l’attesa; '
                                  'l’aggiornamento può continuare',
                              child: TextButton(
                                onPressed: () => _dismissRefresh(progress),
                                child: const Text('Annulla'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      // Hide immediately instead of retaining Scaffold's outgoing FAB.
      floatingActionButton: Visibility(
        visible: _manualRefresh == null,
        child: FloatingActionButton.extended(
          onPressed: () => _openEditor(viewModel),
          foregroundColor: context.colorScheme.onTertiaryContainer,
          backgroundColor: context.colorScheme.tertiaryContainer,
          icon: const Icon(Symbols.add),
          label: const Text('Nuovo contributo'),
        ),
      ),
    );
  }
}

typedef _RecoveryIdentity = ({AdminDraftOwner owner, String nonce});
