import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../theme.dart';
import '../widgets.dart';

/// Panneau prune avec les barres, à gauche sur grand écran, en haut sur téléphone.
class _Brand extends StatelessWidget {
  const _Brand(this.title, {this.compact = false});
  final String title;

  /// En haut d'un téléphone : bandeau bas, qui prend sa hauteur naturelle (sous l'encoche).
  final bool compact;
  @override
  Widget build(BuildContext context) {
    return Container(
      color: Brand.side,
      padding: compact
          ? const EdgeInsets.fromLTRB(24, 16, 24, 20)
          : const EdgeInsets.all(32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          Text(title,
              style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 30 : 36,
                  fontWeight: FontWeight.w700,
                  height: 1.1)),
          SizedBox(height: compact ? 16 : 24),
          SizedBox(
            height: compact ? 56 : 110,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (final (h, c) in [
                (.3, Brand.peach),
                (.5, Brand.peach),
                (.75, Brand.peach),
                (1.0, Brand.coral)
              ])
                Expanded(
                  child: FractionallySizedBox(
                    heightFactor: h,
                    child: Container(
                        margin: const EdgeInsets.only(right: 12),
                        decoration: BoxDecoration(
                            color: c, borderRadius: BorderRadius.circular(6))),
                  ),
                ),
            ]),
          ),
        ],
      ),
    );
  }
}

class _Split extends StatelessWidget {
  const _Split({required this.title, required this.form});
  final String title;
  final Widget form;
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: LayoutBuilder(builder: (context, c) {
        final body = Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380), child: form),
          ),
        );
        if (c.maxWidth >= 760) {
          return Row(children: [
            Expanded(child: _Brand(title)),
            Expanded(child: body)
          ]);
        }
        // Icônes de la barre d'état en blanc sur le bandeau prune.
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light,
          child: SafeArea(
            top: false,
            child: Column(children: [
              ColoredBox(
                color: Brand.side,
                child: SafeArea(
                    bottom: false,
                    child: SizedBox(
                        width: double.infinity,
                        child: _Brand(title, compact: true))),
              ),
              Expanded(child: body),
            ]),
          ),
        );
      }),
    );
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  late final _server =
      TextEditingController(text: Store.read(context).serverUrl);
  final _email = TextEditingController(), _pass = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _error = Store.read(context).error;
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Store.read(context).login(_server.text, _email.text, _pass.text);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    String? req(String? v) =>
        (v ?? '').trim().isEmpty ? 'Champ obligatoire' : null;
    return _Split(
      title: 'Cadence',
      form: Form(
        key: _form,
        child: AutofillGroup(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Connexion',
                style: Theme.of(context)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 20),
            TextFormField(
              controller: _server,
              decoration: const InputDecoration(
                  labelText: 'Adresse du serveur',
                  hintText: 'taches.exemple.com'),
              keyboardType: TextInputType.url,
              autocorrect: false,
              validator: req,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _email,
              decoration: const InputDecoration(labelText: 'E-mail'),
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [
                AutofillHints.username,
                AutofillHints.email
              ],
              autocorrect: false,
              validator: req,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _pass,
              decoration: const InputDecoration(labelText: 'Mot de passe'),
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              validator: req,
              onFieldSubmitted: (_) => _submit(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Text(_error!,
                  style: TextStyle(color: cs.hot, fontWeight: FontWeight.w600)),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Se connecter'),
            ),
            const SizedBox(height: 12),
            Text(
                'Mot de passe oublié ? Demandez au responsable de le réinitialiser.',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
          ]),
        ),
      ),
    );
  }
}

/// Champs « mot de passe actuel / nouveau », partagés avec l'écran Compte.
class PasswordForm extends StatefulWidget {
  const PasswordForm({super.key, required this.button, this.onDone});
  final String button;
  final VoidCallback? onDone;
  @override
  State<PasswordForm> createState() => _PasswordFormState();
}

class _PasswordFormState extends State<PasswordForm> {
  final _form = GlobalKey<FormState>();
  final _cur = TextEditingController(), _new = TextEditingController();
  bool _busy = false;

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final ok = await run(
        context,
        (a) => a.post(
            '/api/password', {'current': _cur.text, 'password': _new.text}),
        ok: 'Mot de passe enregistré.');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      _cur.clear();
      _new.clear();
      widget.onDone?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _form,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextFormField(
          controller: _cur,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Mot de passe actuel'),
          autofillHints: const [AutofillHints.password],
          validator: (v) => (v ?? '').isEmpty ? 'Champ obligatoire' : null,
        ),
        const SizedBox(height: 14),
        TextFormField(
          controller: _new,
          obscureText: true,
          decoration: const InputDecoration(
              labelText: 'Nouveau mot de passe (10 caractères minimum)'),
          autofillHints: const [AutofillHints.newPassword],
          validator: (v) =>
              (v ?? '').length < 10 ? 'Au moins 10 caractères' : null,
          onFieldSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 16),
        FilledButton(
            onPressed: _busy ? null : _submit, child: Text(widget.button)),
      ]),
    );
  }
}

class ForcePasswordScreen extends StatelessWidget {
  const ForcePasswordScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    return _Split(
      title: 'Bienvenue, ${s.me.first}',
      form: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Choisissez votre mot de passe',
            style: Theme.of(context)
                .textTheme
                .headlineSmall
                ?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        const Text('Remplacez le mot de passe provisoire reçu du responsable.'),
        const SizedBox(height: 20),
        const PasswordForm(button: 'Enregistrer'),
        const SizedBox(height: 8),
        TextButton(onPressed: s.logout, child: const Text('Se déconnecter')),
      ]),
    );
  }
}
