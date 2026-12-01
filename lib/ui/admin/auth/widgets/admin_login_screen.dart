import 'package:material_ui/material_ui.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/core/ui/custom_back_button.dart';
import 'package:moliseis/ui/core/ui/custom_circular_progress_indicator.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:moliseis/utils/string_validator.dart';

/// Staff sign-in form shown in place by the Admin Workspace entry.
///
/// A successful login changes the entry's content; it never navigates.
class AdminLoginScreen extends StatefulWidget {
  /// Creates the login form backed by the global staff auth [viewModel].
  const AdminLoginScreen({required this.viewModel, super.key});

  /// Authentication state and sign-in command of the Workspace entry.
  final AdminAuthViewModel viewModel;

  @override
  State<AdminLoginScreen> createState() => _AdminLoginScreenState();
}

class _AdminLoginScreenState extends State<AdminLoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _login() {
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    final owner = widget.viewModel;
    if (_formKey.currentState!.validate()) {
      owner.requestLogin((
        email: _emailController.text.trim(),
        password: _passwordController.text,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final owner = widget.viewModel;

    return Scaffold(
      appBar: AppBar(
        leading: const CustomBackButton(),
        title: const Text('Area redazione'),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: <Widget>[
                  TextFormField(
                    controller: _emailController,
                    decoration: const InputDecoration(labelText: 'E-mail'),
                    keyboardType: TextInputType.emailAddress,
                    validator: (value) {
                      if (StringValidator.isValidEmail(value?.trim())) {
                        return null;
                      }
                      return 'Inserisci un indirizzo e-mail valido';
                    },
                  ),
                  TextFormField(
                    controller: _passwordController,
                    decoration: const InputDecoration(labelText: 'Password'),
                    obscureText: true,
                    validator: (value) {
                      if (value?.isNotEmpty ?? false) return null;
                      return 'Inserisci la password';
                    },
                  ),
                  ListenableBuilder(
                    listenable: owner,
                    builder: (_, _) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          FilledButton(
                            onPressed: owner.canLogin ? _login : null,
                            child: owner.isAuthenticating
                                ? const CustomCircularProgressIndicator(
                                    size: 20,
                                  )
                                : const Text('Accedi'),
                          ),
                          if (owner.loginSnapshot.hasFailure)
                            const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text(
                                'Accesso non riuscito. Verifica le '
                                'credenziali e riprova.',
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
