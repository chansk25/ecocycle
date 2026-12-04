import 'history_preview.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/service_flow_data.dart';
import '../services/error_messages.dart';
import '../theme/app_icons.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';

/// Delivery diagnostics for the live admin console. Reads only delivery
/// metadata; server credentials and SMTP configuration never enter this UI.
class NotificationEmailAdminPanel extends StatefulWidget {
  const NotificationEmailAdminPanel({super.key, this.client});

  final SupabaseClient? client;

  @override
  State<NotificationEmailAdminPanel> createState() =>
      _NotificationEmailAdminPanelState();
}

class _NotificationEmailAdminPanelState
    extends State<NotificationEmailAdminPanel> {
  late final _client = widget.client ?? Supabase.instance.client;
  List<_Delivery>? _deliveries;
  Future<void>? _load;
  bool _loading = false;
  bool _owner = false;
  bool _sendingTest = false;
  String? _loadError;
  String? _ownerError;
  String? _testMessage;
  bool _testFailed = false;
  final _retrying = <String>{};
  final _retryMessages = <String, String>{};
  final _retryErrors = <String>{};

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() {
    if (_load case final pending?) return pending;
    setState(() {
      _loading = true;
      _loadError = null;
      _ownerError = null;
      _owner = false;
    });
    return _load = Future.wait([_readDeliveries(), _readOwner()]).then((_) {
      _load = null;
      if (mounted) setState(() => _loading = false);
    });
  }

  Future<void> _readDeliveries() async {
    try {
      final rows = await _client
          .from('notification_email_delivery')
          .select(
            'delivery_id,recipient_email,delivery_status,attempt_count,last_error,sent_at',
          )
          .order('created_at', ascending: false)
          .limit(20);
      if (mounted) {
        setState(() => _deliveries = rows.map(_Delivery.fromMap).toList());
      }
    } catch (error) {
      if (mounted) setState(() => _loadError = _emailError(error));
    }
  }

  Future<void> _readOwner() async {
    try {
      final owner = await _client.rpc('is_owner_admin');
      if (mounted) setState(() => _owner = owner == true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _ownerError =
              'Owner access could not be checked. Refresh to enable the test-email action.',
        );
      }
    }
  }

  Future<void> _refreshAfterChange() async {
    if (_load case final pending?) await pending;
    if (mounted) await _refresh();
  }

  Future<void> _retry(_Delivery delivery) async {
    if (_loading || _retrying.contains(delivery.id) || !delivery.canRetry) {
      return;
    }
    // Hold the row while the confirmation dialog is open as well as while
    // the RPC is pending, so repeated clicks cannot enqueue another retry.
    setState(() {
      _retrying.add(delivery.id);
      _retryMessages.remove(delivery.id);
      _retryErrors.remove(delivery.id);
    });
    try {
      final unknown = delivery.status == 'delivery_unknown';
      if (unknown) {
        final confirmed = await showEcoDialog<bool>(
          context: context,
          builder: (_) => _UnknownDeliveryDialog(email: delivery.email),
        );
        if (confirmed != true || !mounted) return;
      }
      await _client.rpc(
        'admin_retry_notification_email',
        params: {'p_delivery_id': delivery.id, 'p_confirm_unknown': unknown},
      );
      if (!mounted) return;
      setState(
        () => _retryMessages[delivery.id] =
            'Retry queued. The worker checks pending email about every minute.',
      );
      await _refreshAfterChange();
    } catch (error) {
      if (mounted) {
        setState(() {
          _retryErrors.add(delivery.id);
          _retryMessages[delivery.id] = _emailError(error);
        });
      }
    } finally {
      if (mounted) setState(() => _retrying.remove(delivery.id));
    }
  }

  Future<void> _sendTest() async {
    if (!_owner || _loading || _sendingTest) return;
    setState(() {
      _sendingTest = true;
      _testMessage = null;
      _testFailed = false;
    });
    try {
      // Authorization is verified again inside the function. This client
      // sends its signed-in session, never a worker key or SMTP secret.
      final response = await _client.functions.invoke(
        'notification-email',
        body: {'mode': 'test'},
      );
      final data = response.data;
      if (response.status < 200 ||
          response.status >= 300 ||
          data is! Map ||
          data['error'] != null) {
        throw FunctionException(status: response.status, details: data);
      }
      final results = data['deliveries'];
      if (data['processed'] is! num || results is! List) {
        throw const FormatException('Unrecognized email worker response');
      }
      final uncertain = results.any(
        (row) =>
            row is Map &&
            const {
              'failed',
              'delivery_unknown',
              'acknowledgement_pending',
            }.contains(row['status']),
      );
      if (!mounted) return;
      setState(() {
        _testFailed = uncertain;
        _testMessage = uncertain
            ? 'The email worker reported a failed or unconfirmed delivery. Check the delivery details below before retrying.'
            : 'Test email requested for your account. Check its delivery status below and your inbox. Pending email is processed about every minute.';
      });
      await _refreshAfterChange();
    } catch (error) {
      if (mounted) {
        setState(() {
          _testFailed = true;
          _testMessage = _emailError(error);
        });
      }
    } finally {
      if (mounted) setState(() => _sendingTest = false);
    }
  }

  @override
  Widget build(BuildContext context) => SurfaceCard(
    key: const Key('notification-email-panel'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Business email delivery',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
              ),
            ),
            IconButton(
              key: const Key('refresh-email-deliveries'),
              tooltip: 'Refresh email delivery',
              onPressed: _loading ? null : _refresh,
              icon: Icon(AppIcons.refresh, color: context.colors.green),
            ),
          ],
        ),
        Text(
          'Latest 20 deliveries, including booking and certificate emails. '
          'Pending email is picked up automatically about every minute; '
          'refresh to see the latest result.',
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
        const SizedBox(height: 10),
        if (_loading) const LinearProgressIndicator(),
        if (_loadError case final message?) _errorText(message),
        if (_ownerError case final message?) _errorText(message),
        if (_owner)
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              key: const Key('send-test-email'),
              onPressed: _loading || _sendingTest ? null : _sendTest,
              icon: _sendingTest ? _spinner() : const Icon(AppIcons.envelope),
              label: Text(
                _sendingTest ? 'Requesting test email…' : 'Send test email',
              ),
            ),
          ),
        if (_testMessage case final message?)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              message,
              key: const Key('email-test-result'),
              style: TextStyle(
                color: _testFailed ? context.colors.red : context.colors.green,
              ),
            ),
          ),
        if (!_loading && _deliveries?.isEmpty == true)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('No email deliveries queued yet.'),
          ),
        HistoryPreview(
          items: _deliveries ?? const <_Delivery>[],
          itemBuilder: (delivery) => Column(
            key: ValueKey('email-delivery-${delivery.id}'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Divider(height: 22, color: context.colors.lineSoft),
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    delivery.email,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  StatusBadge(delivery.label, color: delivery.color),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Attempts: ${delivery.attempts} · Delivery ${delivery.id}',
                style: TextStyle(color: context.colors.muted, fontSize: 12),
              ),
              if (delivery.sentAt case final sent?)
                Text(
                  'Sent ${formatDayTime(sent)}',
                  style: TextStyle(color: context.colors.muted, fontSize: 12),
                ),
              if (delivery.lastError case final error? when error.isNotEmpty)
                _errorText(_safeDiagnostic(error)),
              if (_retryMessages[delivery.id] case final message?)
                Text(
                  message,
                  style: TextStyle(
                    color: _retryErrors.contains(delivery.id)
                        ? context.colors.red
                        : context.colors.green,
                  ),
                ),
              if (delivery.canRetry) const SizedBox(height: 8),
              if (delivery.canRetry)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    key: ValueKey('retry-email-${delivery.id}'),
                    onPressed: _loading || _retrying.contains(delivery.id)
                        ? null
                        : () => _retry(delivery),
                    icon: _retrying.contains(delivery.id)
                        ? _spinner()
                        : const Icon(AppIcons.refresh),
                    label: Text(
                      _retrying.contains(delivery.id)
                          ? 'Retrying…'
                          : 'Retry email',
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

Widget _spinner() => const SizedBox.square(
  dimension: 16,
  child: CircularProgressIndicator(strokeWidth: 2),
);

Widget _errorText(String message) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 6),
  child: Text(message, style: const TextStyle(color: AppColors.red)),
);

class _Delivery {
  const _Delivery(
    this.id,
    this.email,
    this.status,
    this.attempts,
    this.lastError,
    this.sentAt,
  );

  factory _Delivery.fromMap(Map<String, dynamic> row) => _Delivery(
    row['delivery_id'] as String,
    row['recipient_email'] as String,
    row['delivery_status'] as String,
    (row['attempt_count'] as num?)?.toInt() ?? 0,
    row['last_error'] as String?,
    DateTime.tryParse(row['sent_at'] as String? ?? ''),
  );

  final String id;
  final String email;
  final String status;
  final int attempts;
  final String? lastError;
  final DateTime? sentAt;

  bool get canRetry => status == 'failed' || status == 'delivery_unknown';
  String get label => switch (status) {
    'pending' => 'Pending',
    'sending' => 'Sending',
    'sent' => 'Sent',
    'failed' => 'Failed',
    'delivery_unknown' => 'Delivery unknown',
    'skipped' => 'Skipped',
    _ => 'Status unavailable',
  };
  Color get color => switch (status) {
    'sent' => AppColors.green,
    'failed' => AppColors.red,
    'pending' || 'sending' || 'delivery_unknown' => AppColors.amber,
    _ => AppColors.muted,
  };
}

class _UnknownDeliveryDialog extends StatefulWidget {
  const _UnknownDeliveryDialog({required this.email});
  final String email;

  @override
  State<_UnknownDeliveryDialog> createState() => _UnknownDeliveryDialogState();
}

class _UnknownDeliveryDialogState extends State<_UnknownDeliveryDialog> {
  bool _checkedSent = false;
  bool _acceptDuplicate = false;

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    cancelAction: TextButton(
      onPressed: () => Navigator.pop(context, false),
      child: const Text('Cancel'),
    ),
    title: const Text('Check Gmail Sent before retrying'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Delivery to ${widget.email} was not confirmed. Gmail may have '
              'already sent this email. Check the sender mailbox’s Sent folder '
              'for this message before deciding to retry.',
            ),
            CheckboxListTile(
              key: const Key('email-checked-gmail-sent'),
              contentPadding: EdgeInsets.zero,
              title: const Text('I checked Gmail Sent for this message.'),
              value: _checkedSent,
              onChanged: (value) =>
                  setState(() => _checkedSent = value == true),
            ),
            CheckboxListTile(
              key: const Key('email-accept-duplicate'),
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'I understand retrying may send a duplicate email.',
              ),
              value: _acceptDuplicate,
              onChanged: (value) =>
                  setState(() => _acceptDuplicate = value == true),
            ),
          ],
        ),
      ),
    ),
    actions: [
      FilledButton(
        key: const Key('confirm-email-retry'),
        onPressed: _checkedSent && _acceptDuplicate
            ? () => Navigator.pop(context, true)
            : null,
        child: const Text('Retry with duplicate risk'),
      ),
    ],
  );
}

String _emailError(Object error) {
  if (isMissingDatabaseSetup(error) ||
      error is PostgrestException && error.code == '42703') {
    return 'Email delivery setup is missing. Apply the notification email database migration.';
  }
  if (error is AuthException) return 'Your session expired. Sign in again.';
  if (error is FunctionException) {
    if (error.status == 401) return 'Your session expired. Sign in again.';
    if (error.status == 404) {
      return 'The email worker is not deployed or cannot be reached.';
    }
    final details = error.details;
    if (details is Map && details['error'] is String) {
      return _safeDiagnostic(details['error'] as String);
    }
    if (error.status == 403) {
      return 'Owner administrator access is required to send a test email.';
    }
    if (error.status == 503) {
      return 'The email service is unavailable. Check the server email configuration and queue setup.';
    }
  }
  if (error is PostgrestException) return _safeDiagnostic(error.message);
  if (error is FormatException) {
    return 'The email worker response could not be verified. Refresh delivery status before requesting another test.';
  }
  return 'Unable to check email delivery. Check your connection and try again.';
}

/// The worker stores safe diagnostic categories. Do not echo arbitrary
/// provider responses or exception dumps, which may contain credentials.
String _safeDiagnostic(String message) {
  final text = message.toLowerCase();
  if (text.contains('not configured') || text.contains('notification_smtp_')) {
    return 'Email configuration is incomplete. Check the SMTP account and Gmail App Password in the server email settings.';
  }
  if (text.contains('queue unavailable')) {
    return 'Email queue unavailable. Check that the notification email database migration is applied.';
  }
  if (text.contains('owner') &&
      (text.contains('required') || text.contains('only'))) {
    return 'Owner administrator access is required to send a test email.';
  }
  if (text.contains('wait one minute')) {
    return 'Wait one minute before sending another test email.';
  }
  if (text.contains('certificate')) {
    return 'Certificate preparation failed. Check the completed wipe and recipient records.';
  }
  if (text.contains('smtp rejected') ||
      text.contains('authentication') ||
      text.contains('app password')) {
    return 'Gmail rejected the message or connection. Check the Gmail App Password, sender and recipient settings.';
  }
  if (text.contains('confirmation') ||
      text.contains('sender mailbox') ||
      text.contains('gmail sent')) {
    return 'Delivery could not be confirmed. Check Gmail Sent before retrying; another attempt may send a duplicate.';
  }
  if (text.contains('inactive') ||
      text.contains('unverified') ||
      text.contains('disabled')) {
    return 'Delivery skipped: recipient inactive, email unverified, or notification disabled.';
  }
  if (text.contains('not found')) {
    return 'Delivery no longer exists. Refresh the list.';
  }
  if (text.contains('retry') || text.contains('already')) {
    return 'This delivery cannot be retried in its current state. Refresh the list.';
  }
  if (text.contains('administrator') || text.contains('permission denied')) {
    return 'Administrator access is required to inspect or retry email delivery.';
  }
  return 'Email delivery failed. Check the email worker logs for the cause.';
}
