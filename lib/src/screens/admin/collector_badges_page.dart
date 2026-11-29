import 'package:flutter/material.dart';
import '../../models/home_collection_data.dart' show CollectorAccount;
import '../../services/bin_clearance_store.dart';
import '../../services/error_messages.dart';
import '../../widgets/app_confirmation.dart';
import '../../widgets/app_widgets.dart';

class CollectorBadgesPage extends StatefulWidget {
  const CollectorBadgesPage({super.key, required this.store});
  final ClearanceStore store;
  @override
  State<CollectorBadgesPage> createState() => _CollectorBadgesPageState();
}

class _CollectorBadgesPageState extends State<CollectorBadgesPage> {
  late Future<List<CollectorAccount>> collectors = widget.store.collectors();
  CollectorAccount? selected;
  final uid = TextEditingController();
  String? lastFour, error;
  bool loading = false, writing = false, confirmed = false;

  @override
  void dispose() {
    uid.dispose();
    super.dispose();
  }

  Future<void> select(CollectorAccount account) async {
    setState(() {
      selected = account;
      loading = true;
      confirmed = false;
      lastFour = error = null;
      uid.clear();
    });
    try {
      final value = await widget.store.badge(account.collectorId);
      if (mounted && selected == account) {
        setState(() {
          lastFour = value;
          confirmed = true;
        });
      }
    } catch (e) {
      if (mounted && selected == account) {
        setState(() => error = friendlyErrorMessage(e));
      }
    } finally {
      if (mounted && selected == account) setState(() => loading = false);
    }
  }

  Future<void> save({bool revoke = false}) async {
    final account = selected;
    if (!confirmed || writing || account == null) return;
    final value = uid.text.replaceAll(RegExp(r'[\s:-]'), '').toUpperCase();
    if (!revoke &&
        !RegExp(
          r'^(?:[0-9A-F]{8}|[0-9A-F]{14}|[0-9A-F]{20})$',
        ).hasMatch(value)) {
      setState(
        () => error =
            'Enter 8, 14 or 20 hexadecimal digits from the collector’s card.',
      );
      return;
    }
    if (lastFour != null) {
      final verb = revoke ? 'Remove' : 'Replace';
      final yes = await showEcoConfirmation(
        context: context,
        title: '$verb RFID card?',
        target: account.name,
        message:
            'The card ending in $lastFour will stop opening bins for this collector.',
        confirmLabel: '$verb card',
        destructive: revoke,
      );
      if (yes != true || !mounted || selected != account) return;
    }
    setState(() {
      writing = true;
      error = null;
    });
    try {
      final result = await widget.store.setBadge(
        account.collectorId,
        revoke ? null : value,
      );
      if (mounted) {
        setState(() {
          lastFour = result;
          uid.clear();
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = friendlyErrorMessage(e);
          confirmed = false;
        });
      }
    } finally {
      if (mounted) setState(() => writing = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Collector RFID cards')),
    body: AppPage(
      maxWidth: 600,
      children: [
        FutureBuilder<List<CollectorAccount>>(
          future: collectors,
          builder: (_, snapshot) {
            if (snapshot.hasError) {
              return Column(
                children: [
                  Text(friendlyErrorMessage(snapshot.error!)),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    style: ecoActionOutline(context),
                    onPressed: () =>
                        setState(() => collectors = widget.store.collectors()),
                    child: const Text('Retry'),
                  ),
                ],
              );
            }
            final accounts = snapshot.data;
            if (accounts == null) return const LinearProgressIndicator();
            if (accounts.isEmpty) {
              return const Text('No active collectors available.');
            }
            return ecoSelectField<CollectorAccount>(
              context,
              decoration: const InputDecoration(labelText: 'Collector'),
              items: accounts
                  .map((a) => DropdownMenuItem(value: a, child: Text(a.name)))
                  .toList(),
              onChanged: writing
                  ? null
                  : (a) {
                      if (a != null) select(a);
                    },
            );
          },
        ),
        const SizedBox(height: 16),
        if (loading || writing) const LinearProgressIndicator(),
        if (error != null) Semantics(liveRegion: true, child: Text(error!)),
        if (selected != null && !loading && !confirmed)
          OutlinedButton(
            style: ecoActionOutline(context),
            onPressed: () => select(selected!),
            child: const Text('Refresh card status'),
          ),
        if (confirmed)
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  lastFour == null
                      ? 'No card linked'
                      : 'Linked card ending in $lastFour',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: uid,
                  enabled: !writing,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Card UID',
                    hintText: 'e.g. A1 B2 C3 D4',
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: writing ? null : save,
                  child: Text(
                    lastFour == null ? 'Link card' : 'Replace linked card',
                  ),
                ),
                if (lastFour != null)
                  OutlinedButton(
                    style: ecoActionOutline(
                      context,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    onPressed: writing ? null : () => save(revoke: true),
                    child: const Text('Remove linked card'),
                  ),
              ],
            ),
          ),
      ],
    ),
  );
}
