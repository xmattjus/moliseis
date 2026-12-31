import 'package:material_ui/material_ui.dart';

/// Pins the decision while alternatives scroll independently.
class AdminSubmissionDecisionArea extends StatefulWidget {
  /// Receives already-admitted actions; only disclosure state is local.
  const AdminSubmissionDecisionArea({
    required this.expanded,
    required this.primaryAction,
    required this.secondaryActions,
    this.scrollAll = false,
    this.guidance = const [],
    this.feedback,
    this.status,
    super.key,
  });

  /// Whether available width supports the moderation side panel.
  final bool expanded;

  /// Scrolls the complete decision surface when fixed controls cannot fit.
  final bool scrollAll;

  /// Current workflow decision, including its existing disabled state.
  final Widget? primaryAction;

  /// Screen-owned alternatives in decision-precedence order.
  final List<Widget> secondaryActions;

  /// Contextual explanations and correction links for the alternatives.
  final List<Widget> guidance;

  /// Current actionable validation feedback, replacing routine status.
  final Widget? feedback;

  /// Concise operation, recovery, finalized or blocker summary.
  final Widget? status;

  @override
  State<AdminSubmissionDecisionArea> createState() => _DecisionAreaState();
}

class _DecisionAreaState extends State<AdminSubmissionDecisionArea> {
  late bool _actionsExpanded;

  @override
  void initState() {
    super.initState();
    _actionsExpanded = widget.expanded;
  }

  @override
  void didUpdateWidget(AdminSubmissionDecisionArea oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expanded != widget.expanded) {
      _actionsExpanded = widget.expanded;
    }
  }

  void _toggleActions() {
    setState(() => _actionsExpanded = !_actionsExpanded);
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 8,
            vertical: widget.scrollAll ? 0 : 8,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final alternatives = [
                ...widget.guidance,
                ...widget.secondaryActions,
              ];
              final scrollAll = widget.scrollAll;
              final panel = Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.feedback == null) ?widget.status,
                  ?widget.feedback,
                  ?widget.primaryAction,
                  if (alternatives.isNotEmpty) ...[
                    Semantics(
                      key: const ValueKey('admin_secondary_toggle'),
                      container: true,
                      button: true,
                      expanded: _actionsExpanded,
                      label: 'Altre azioni',
                      onTap: _toggleActions,
                      child: ExcludeSemantics(
                        child: TextButton.icon(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: _toggleActions,
                          icon: Icon(
                            _actionsExpanded
                                ? Icons.expand_less
                                : Icons.expand_more,
                          ),
                          label: const Text('Altre azioni'),
                        ),
                      ),
                    ),
                    if (_actionsExpanded && !scrollAll)
                      Flexible(
                        child: SingleChildScrollView(
                          key: const ValueKey(
                            'admin_decision_secondary_scroll',
                          ),
                          primary: false,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: alternatives
                                .map(
                                  (action) => Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 4,
                                    ),
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        minHeight: 48,
                                      ),
                                      child: action,
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ),
                      ),
                    if (_actionsExpanded && scrollAll)
                      ...alternatives.map(
                        (action) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: action,
                          ),
                        ),
                      ),
                  ],
                ],
              );
              return scrollAll
                  ? SingleChildScrollView(
                      key: const ValueKey('admin_decision_complete_scroll'),
                      primary: false,
                      child: panel,
                    )
                  : panel;
            },
          ),
        ),
      ),
    );
  }
}
