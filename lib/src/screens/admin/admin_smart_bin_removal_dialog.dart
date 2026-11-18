import 'dart:async';
import 'package:flutter/material.dart';
import '../../models/smart_bin_disposal_data.dart';
import '../../services/smart_bin_admin_store.dart';
import '../../widgets/app_confirmation.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_notice.dart';

enum AdminBinAction { archive, delete, restore }

Future<bool?> showAdminBinAction(
  BuildContext context,
  SmartBinAdminStore store,
  DisposalBin bin, {
  required AdminBinAction action,
}) => showEcoDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _BinRemoval(store: store, bin: bin, action: action),
);

class _BinRemoval extends StatefulWidget {
  const _BinRemoval({
    required this.store,
    required this.bin,
    required this.action,
  });
  final SmartBinAdminStore store;
  final DisposalBin bin;
  final AdminBinAction action;
  @override
  State<_BinRemoval> createState() => _BinRemovalState();
}

class _BinRemovalState extends State<_BinRemoval> {
  late final String? _owner = widget.store.userId;
  late final StreamSubscription<String?> _auth;
  final _errorKey = GlobalKey();
  bool _busy = false, _accountChanged = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _auth = widget.store.accountChanges.listen((id) {
      if (mounted && id != _owner) setState(() => _accountChanged = true);
    });
  }

  @override
  void dispose() {
    _auth.cancel();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy ||
        _accountChanged ||
        _owner == null ||
        widget.store.userId != _owner) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      switch (widget.action) {
        case AdminBinAction.delete:
          await widget.store.deleteBin(widget.bin);
        case AdminBinAction.archive:
          await widget.store.archiveBin(widget.bin);
        case AdminBinAction.restore:
          await widget.store.restoreBin(widget.bin);
      }
      if (!mounted || _accountChanged || widget.store.userId != _owner) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted || _accountChanged || widget.store.userId != _owner) return;
      setState(() => _error = smartBinAdminError(error));
      unawaited(
        AppNotice.show(
          context,
          _error!,
          title: switch (widget.action) {
            AdminBinAction.archive => 'Could not archive',
            AdminBinAction.delete => 'Could not delete',
            AdminBinAction.restore => 'Could not restore',
          },
          kind: NoticeKind.error,
          centerMessage: true,
        ),
      );
      if (!mounted || _accountChanged || widget.store.userId != _owner) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _accountChanged || _error == null) return;
        final target = _errorKey.currentContext;
        if (target != null) {
          unawaited(
            Scrollable.ensureVisible(
              target,
              alignment: 1,
              duration: const Duration(milliseconds: 250),
            ),
          );
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final action = switch (widget.action) {
      AdminBinAction.delete => 'Delete bin',
      AdminBinAction.archive => 'Archive bin',
      AdminBinAction.restore => 'Restore bin',
    };
    return EcoDialog(
      form: true,
      scrollable: true,
      title: Text('$action?'),
      cancelAction: TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      content: SizedBox(
        width: 520,
        child: _accountChanged
            ? const Text(
                'Your account changed. Close this window and sign in again.',
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  EcoConfirmationTarget(
                    title: widget.bin.location.locationName,
                    subtitle: widget.bin.binCode,
                  ),
                  const SizedBox(height: 16),
                  Text(switch (widget.action) {
                    AdminBinAction.delete =>
                      'Permanently delete this bin? This cannot be undone.',
                    AdminBinAction.archive =>
                      'Are you sure you want to archive this bin? It will be hidden from customers and its ESP32 access will be revoked. You can restore it later as Unavailable.',
                    AdminBinAction.restore =>
                      'Restore this bin as Unavailable? Old ESP32 access stays revoked.',
                  }),
                  if (_error != null)
                    Padding(
                      key: _errorKey,
                      padding: const EdgeInsets.only(top: 16),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
      ),
      actions: [
        FilledButton(
          style: widget.action == AdminBinAction.delete
              ? FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                )
              : null,
          onPressed: _busy || _accountChanged || _owner == null
              ? null
              : _confirm,
          child: _busy
              ? const AppLoadingIndicator(size: 22)
              : Text('Confirm ${widget.action.name}'),
        ),
      ],
    );
  }
}
