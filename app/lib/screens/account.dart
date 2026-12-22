import 'package:material_ui/material_ui.dart';

import '../widgets.dart';
import 'login.dart';

class AccountView extends StatelessWidget {
  const AccountView({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final h = Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Avatar(s.me, size: 48),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s.me.name, style: h),
                    Text(s.me.email, style: TextStyle(color: cs.onSurfaceVariant)),
                  ]),
                ),
              ]),
              const SizedBox(height: 28),
              Text('Alertes', style: h),
              const SizedBox(height: 6),
              if (s.boot!.mail)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Recevoir aussi mes alertes par e-mail'),
                  value: s.me.mailOn,
                  onChanged: (v) => run(context, (a) => a.patch('/api/me', {'mail_on': v}),
                      ok: v ? 'Alertes par e-mail activées.' : 'Alertes par e-mail coupées.'),
                )
              else
                Text('L’envoi par e-mail n’est pas encore configuré sur le serveur. Les alertes s’affichent dans l’application.',
                    style: TextStyle(color: cs.onSurfaceVariant)),
              if (s.isAdmin && s.boot!.mail)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    onPressed: () => run(context, (a) => a.post('/api/mailtest'), ok: 'E-mail de test envoyé à ${s.me.email}.'),
                    child: const Text('M’envoyer un e-mail de test'),
                  ),
                ),
              const SizedBox(height: 28),
              Text('Mot de passe', style: h),
              const SizedBox(height: 12),
              const PasswordForm(button: 'Changer le mot de passe'),
              const SizedBox(height: 28),
              Text('Serveur', style: h),
              const SizedBox(height: 6),
              Text(s.serverUrl, style: TextStyle(color: cs.onSurfaceVariant)),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(onPressed: s.logout, icon: const Icon(Icons.logout), label: const Text('Se déconnecter')),
              ),
            ]),
          ),
        ),
      ],
    );
  }
}
