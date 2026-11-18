import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/collector_account_store.dart';
import '../services/error_messages.dart';
import '../screens/auth/auth_validators.dart';
import '../theme/app_theme.dart';
import 'app_notice.dart';
import 'app_widgets.dart';

class CollectorInvitationPanel extends StatefulWidget {
  const CollectorInvitationPanel({
    super.key,
    this.store,
    this.onChanged,
    this.leading,
  });
  final CollectorAccountStore? store;
  final VoidCallback? onChanged;
  final Widget? leading;
  @override
  State<CollectorInvitationPanel> createState() =>
      _CollectorInvitationPanelState();
}

class _CollectorInvitationPanelState extends State<CollectorInvitationPanel> {
  late final store =
      widget.store ?? SupabaseCollectorAccountStore(Supabase.instance.client);
  late Future<List<Map<String, dynamic>>> rows = store.invitations();
  bool busy = false;
  Future<void> create() async {
    final success = await showEcoDialog<bool>(
      context: context,
      builder: (_) => CreateCollectorDialog(store: store),
    );
    if (success == true && mounted) {
      setState(() {
        rows = store.invitations();
      });
      widget.onChanged?.call();
    }
  }

  Future<void> resend(Map<String, dynamic> row) async {
    setState(() => busy = true);
    try {
      final message = await store.invite({'email': row['email']}, resend: true);
      if (mounted) AppNotice.show(context, message);
    } catch (e) {
      if (mounted) {
        AppNotice.show(
          context,
          friendlyErrorMessage(e),
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          rows = store.invitations();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LayoutBuilder(
        builder: (context, constraints) {
          final createButton = FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: busy ? null : create,
            icon: const Icon(Icons.person_add_alt_1),
            label: const Text('Create collector'),
          );
          final tabs = widget.leading;
          if (tabs == null) {
            return Align(
              alignment: AlignmentDirectional.centerEnd,
              child: createButton,
            );
          }
          if (constraints.maxWidth <
              480 * MediaQuery.textScalerOf(context).scale(14) / 14) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [tabs, const SizedBox(height: 12), createButton],
            );
          }
          return Row(
            children: [
              Expanded(child: tabs),
              const SizedBox(width: 12),
              createButton,
            ],
          );
        },
      ),
      FutureBuilder<List<Map<String, dynamic>>>(
        future: rows,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(friendlyErrorMessage(snapshot.error!)),
            );
          }
          if (!snapshot.hasData) return const LinearProgressIndicator();
          final pending = snapshot.data!
              .where((r) => r['activated_at'] == null)
              .toList();
          if (pending.isEmpty) return const SizedBox.shrink();
          return SurfaceCard(
            margin: const EdgeInsets.only(top: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Pending activation',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                for (final row in pending)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${row['display_name']}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text('${row['email']}'),
                        const SizedBox(height: 6),
                        Text(
                          'Email: ${row['delivery_status']}',
                          style: TextStyle(color: context.colors.muted),
                        ),
                        if (row['last_error'] != null)
                          Text(
                            '${row['last_error']}',
                            style: TextStyle(color: context.colors.amber),
                          ),
                        TextButton.icon(
                          onPressed: busy ? null : () => resend(row),
                          icon: const Icon(Icons.send_outlined),
                          label: const Text('Resend invitation'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    ],
  );
}

class CreateCollectorDialog extends StatefulWidget {
  const CreateCollectorDialog({super.key, required this.store});
  final CollectorAccountStore store;
  @override
  State<CreateCollectorDialog> createState() => _CreateCollectorDialogState();
}

class _CreateCollectorDialogState extends State<CreateCollectorDialog> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(),
      email = TextEditingController(),
      phone = TextEditingController(),
      vehicle = TextEditingController(),
      area = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    for (final c in [name, email, phone, vehicle, area]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final message = await widget.store.invite({
        'name': name.text.trim(),
        'email': email.text.trim().toLowerCase(),
        'phone': phone.text.trim(),
        'vehicle_no': vehicle.text.trim(),
        'assigned_area': area.text.trim(),
      });
      if (mounted) {
        Navigator.pop(context, true);
        AppNotice.show(context, message);
      }
    } catch (e) {
      if (mounted) setState(() => error = friendlyErrorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    cancelAction: TextButton(
      onPressed: busy ? null : () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    title: const Text('Create collector'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'An invitation will be emailed. The collector verifies their email and chooses their own password.',
              ),
              const SizedBox(height: 20),
              TextFormField(
                controller: name,
                enabled: !busy,
                maxLength: 100,
                validator: AuthValidators.name,
                decoration: const InputDecoration(labelText: 'Full name'),
              ),
              const SizedBox(height: 18),
              TextFormField(
                controller: email,
                enabled: !busy,
                validator: AuthValidators.email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email address'),
              ),
              const SizedBox(height: 18),
              TextFormField(
                controller: phone,
                enabled: !busy,
                validator: (s) => (s ?? '').trim().isEmpty
                    ? 'Enter a contact phone number.'
                    : AuthValidators.phone(s),
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Phone number'),
              ),
              const SizedBox(height: 18),
              TextFormField(
                controller: vehicle,
                enabled: !busy,
                maxLength: 30,
                decoration: const InputDecoration(
                  labelText: 'Vehicle number (optional)',
                ),
              ),
              const SizedBox(height: 18),
              TextFormField(
                controller: area,
                enabled: !busy,
                maxLength: 100,
                decoration: const InputDecoration(
                  labelText: 'Work area note (optional)',
                  helperText:
                      'Set the actual service area and working slots in Timetable.',
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'New accounts remain unavailable for assignments until activation, work details and timetable setup are complete.',
              ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!, style: TextStyle(color: context.colors.red)),
              ],
            ],
          ),
        ),
      ),
    ),
    actions: [
      FilledButton.icon(
        onPressed: busy ? null : save,
        icon: const Icon(Icons.mail_outline),
        label: Text(busy ? 'Creating invitation…' : 'Create & send invitation'),
      ),
    ],
  );
}
