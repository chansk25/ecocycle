import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../models/home_collection_data.dart';
import '../../models/service_flow_data.dart';
import '../../services/handover_qr.dart';
import '../../services/home_collection_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';

/// Debug builds keep a demo shortcut; the server still refuses it unless
/// its demo switch is on (service_flow_setup.sql).
const _demoVerifyEnabled = kDebugMode;

/// Project 1 Figure 4.12: the collector enters the customer's 6-digit
/// handover code and records the device serial before inspecting.
class HandoverVerificationPanel extends StatefulWidget {
  const HandoverVerificationPanel({
    super.key,
    required this.job,
    required this.store,
    required this.onVerified,
  });

  final CollectionJob job;
  final HomeCollectionStore store;
  final ValueChanged<HandoverResult> onVerified;

  @override
  State<HandoverVerificationPanel> createState() =>
      _HandoverVerificationPanelState();
}

class HandoverScanner extends StatefulWidget {
  const HandoverScanner({super.key, required this.bookingId});
  final String bookingId;

  @override
  State<HandoverScanner> createState() => _HandoverScannerState();
}

class _HandoverScannerState extends State<HandoverScanner> {
  bool _finished = false;
  String? _message;

  void _detect(BarcodeCapture capture) {
    if (!mounted || _finished || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    String? problem;
    for (final barcode in capture.barcodes) {
      final payload = barcode.rawValue;
      if (barcode.format != BarcodeFormat.qrCode || payload == null) continue;
      try {
        final code = handoverCodeFromQr(payload, widget.bookingId);
        _finished = true;
        Navigator.of(context).pop(code);
        return;
      } on FormatException catch (error) {
        problem = error.message;
      }
    }
    if (problem != null && _message != problem) {
      setState(() => _message = problem);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan handover QR')),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: MobileScanner(
              onDetect: _detect,
              errorBuilder: (context, error) => ColoredBox(
                color: Theme.of(context).colorScheme.surface,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      error.errorCode == MobileScannerErrorCode.permissionDenied
                          ? 'Allow camera access in Settings, or enter the six-digit code below.'
                          : 'Camera unavailable. Enter the six-digit code instead.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _message ??
                        'Point the camera at the QR in the customer’s Activity page.',
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Enter code manually'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _HandoverVerificationPanelState extends State<HandoverVerificationPanel> {
  final _code = TextEditingController();
  final _codeFocus = FocusNode();
  final _serial = TextEditingController();
  bool _busy = false;
  bool _scanning = false;
  bool _scanned = false;
  String? _error;

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _scanned = false;
      _error = null;
    });
    try {
      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.windows ||
              defaultTargetPlatform == TargetPlatform.linux)) {
        setState(
          () => _error =
              'Live scanning is available on a phone or in a supported browser. Enter the six-digit code here.',
        );
        return;
      }
      final code = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => HandoverScanner(bookingId: widget.job.bookingId),
        ),
      );
      if (!mounted || code == null) return;
      _code.text = code;
      setState(() => _scanned = true);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on PlatformException {
      if (mounted) {
        setState(
          () => _error = 'Camera is unavailable. Check the camera permission.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not read the QR code. Type the code instead.',
        );
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  @override
  void dispose() {
    _code.dispose();
    _codeFocus.dispose();
    _serial.dispose();
    super.dispose();
  }

  Future<void> _verify({bool demo = false}) async {
    final code = _code.text.trim();
    final serial = _serial.text.replaceAll(RegExp(r'\s'), '');
    if (!demo && !RegExp(r'^[0-9]{6}$').hasMatch(code)) {
      setState(() => _error = 'Enter the 6-digit code shown to the customer.');
      return;
    }
    if (!RegExp(r'^[A-Za-z0-9-]{4,40}$').hasMatch(serial)) {
      setState(
        () => _error =
            'Enter the device serial number or IMEI (4-40 characters).',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.store.verifyHandover(
        widget.job.pickupTaskId!,
        code: code,
        deviceSerial: serial,
        demo: demo,
      );
      if (!mounted) return;
      if (result.verified) {
        widget.onVerified(result);
      } else {
        _code.clear();
        _scanned = false;
        setState(
          () => _error = result.attemptsLeft <= 0
              ? 'Too many wrong codes. Ask the customer to tap New code.'
              : 'Wrong code. ${result.attemptsLeft} '
                    '${result.attemptsLeft == 1 ? 'try' : 'tries'} left.',
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = collectionErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
    decoration: BoxDecoration(
      color: context.colors.greenSoft.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(AppRadii.xl),
      border: Border.all(
        color: AppColors.green.withValues(alpha: 0.45),
        width: 1.5,
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Enter OTP from customer',
          textAlign: TextAlign.center,
          style: AppType.heading(
            size: 20,
            weight: FontWeight.w800,
            color: context.colors.greenDeep,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'The customer opens Activity and shows a 6-digit code or QR code.',
          textAlign: TextAlign.center,
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
        const SizedBox(height: 14),
        Semantics(
          label: 'Six-digit handover code',
          child: SizedBox(
            height: 58,
            child: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _busy || _scanning ? null : _codeFocus.requestFocus,
                    child: ExcludeSemantics(
                      child: ListenableBuilder(
                        listenable: Listenable.merge([_code, _codeFocus]),
                        builder: (context, _) => _CodeBoxes(
                          code: _code.text,
                          focused: _codeFocus.hasFocus,
                          enabled: !_busy && !_scanning,
                        ),
                      ),
                    ),
                  ),
                ),
                // The real field: typing, paste, autofill and the keyboard
                // all work as before; only its own paint is hidden.
                Center(
                  child: TextField(
                    key: const Key('handover-code-field'),
                    controller: _code,
                    focusNode: _codeFocus,
                    onChanged: (_) {
                      if (_scanned) setState(() => _scanned = false);
                    },
                    enabled: !_busy && !_scanning,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    showCursor: false,
                    enableInteractiveSelection: false,
                    style: const TextStyle(
                      fontSize: 26,
                      color: Colors.transparent,
                    ),
                    decoration: const InputDecoration(
                      counterText: '',
                      filled: false,
                      isCollapsed: true,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          key: const Key('scan-handover-qr'),
          onPressed: _busy || _scanning ? null : _scan,
          icon: _scanning
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(AppIcons.qrScan),
          label: Text(_scanning ? 'Reading QR code...' : 'Scan QR code'),
        ),
        AnimatedSize(
          duration: AppMotion.of(context, AppMotion.fast),
          alignment: Alignment.topCenter,
          child: _scanned
              ? Semantics(
                  liveRegion: true,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(
                      children: [
                        Icon(
                          AppIcons.check,
                          color: context.colors.green,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Code filled from the QR code. Record the serial, then verify.',
                            style: TextStyle(
                              color: context.colors.greenDeep,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('handover-serial-field'),
          controller: _serial,
          enabled: !_busy && !_scanning,
          maxLength: 40,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(
            labelText: 'Serial / IMEI',
            helperText:
                'Copy the S/N or IMEI from Settings › About. Check every character against the device before verifying.',
            helperMaxLines: 4,
            prefixIcon: Icon(AppIcons.idCard),
            counterText: '',
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            style: TextStyle(
              color: context.colors.red,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const Key('verify-handover'),
          onPressed: _busy || _scanning ? null : _verify,
          icon: const Icon(AppIcons.shieldCheck),
          label: Text(_busy ? 'Checking...' : 'Verify handover'),
        ),
        if (_demoVerifyEnabled)
          TextButton(
            key: const Key('demo-verify'),
            onPressed: _busy || _scanning ? null : () => _verify(demo: true),
            child: const Text('Demo: skip code check'),
          ),
      ],
    ),
  );
}

/// The Figure 4.12 checklist for one pickup.
class HandoverChecklist extends StatelessWidget {
  const HandoverChecklist({
    super.key,
    required this.job,
    this.verified = false,
    this.deviceSerial,
  });

  final CollectionJob job;
  final bool verified;
  final String? deviceSerial;

  @override
  Widget build(BuildContext context) {
    final serial = deviceSerial ?? job.deviceSerial;
    final matched = verified || job.handoverVerified;
    return SurfaceCard(
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Checklist',
                  style: AppType.heading(size: 18, weight: FontWeight.w800),
                ),
              ),
              StatusBadge(
                matched ? 'Verified' : 'Required',
                color: matched ? AppColors.green : AppColors.amber,
              ),
            ],
          ),
          Divider(height: 22, color: context.colors.lineSoft),
          _CheckRow(
            label: 'Customer OTP matched',
            value: matched ? 'Yes' : 'Pending',
            done: matched,
          ),
          _CheckRow(
            label: 'Device serial recorded',
            value: serial ?? 'Pending',
            done: serial != null,
          ),
          _CheckRow(
            label: 'Photos uploaded',
            value: job.proofImageUrl == null ? 'At inspection' : 'Uploaded',
            done: job.proofImageUrl != null,
          ),
          _CheckRow(
            label: 'Data wipe consent',
            value: job.wipeConsentedAt == null ? 'Not recorded' : 'Given',
            done: job.wipeConsentedAt != null,
          ),
        ],
      ),
    );
  }
}

/// The handover code as six boxes. Display only: the text field over it
/// owns the value and the keyboard.
class _CodeBoxes extends StatelessWidget {
  const _CodeBoxes({
    required this.code,
    required this.focused,
    required this.enabled,
  });
  final String code;
  final bool focused;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // The box the next digit will land in.
    final cursor = code.length.clamp(0, 5);
    return Opacity(
      opacity: enabled ? 1 : .55,
      child: Row(
        children: [
          for (var i = 0; i < 6; i++) ...[
            if (i > 0) const SizedBox(width: 7),
            Expanded(
              child: AnimatedContainer(
                duration: AppMotion.of(context, AppMotion.fast),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: dark
                      ? Colors.white.withValues(alpha: .08)
                      : colors.panel,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(
                    color: focused && i == cursor
                        ? context.accent
                        : i < code.length
                        ? colors.green.withValues(alpha: .45)
                        : colors.lineSoft,
                    width: focused && i == cursor ? 2 : 1.2,
                  ),
                ),
                child: Text(
                  i < code.length ? code[i] : '',
                  textScaler: TextScaler.noScaling,
                  style: AppType.heading(
                    size: 24,
                    weight: FontWeight.w800,
                    color: colors.ink,
                    height: 1,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One checklist line: a mark for its state, what is checked, and the value.
class _CheckRow extends StatelessWidget {
  const _CheckRow({
    required this.label,
    required this.value,
    required this.done,
  });
  final String label;
  final String value;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                done ? AppIcons.checkCircleSolid : AppIcons.circle,
                size: 20,
                color: done ? colors.green : colors.muted,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: colors.ink,
                    ),
                  ),
                  Text(
                    value,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      fontWeight: done ? FontWeight.w700 : FontWeight.w400,
                      color: done ? colors.greenDeep : colors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opened from a task card when the collector inspects before verifying.
class HandoverVerificationPage extends StatelessWidget {
  const HandoverVerificationPage({
    super.key,
    required this.job,
    required this.store,
  });

  final CollectionJob job;
  final HomeCollectionStore store;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Pickup verification')),
    body: AppPage(
      maxWidth: 560,
      children: [
        ScreenTitle(
          title: job.deviceName,
          subtitle: '${job.reference} · ${job.customerName}',
        ),
        const SizedBox(height: 10),
        HandoverVerificationPanel(
          job: job,
          store: store,
          onVerified: (result) => Navigator.of(context).pop(result),
        ),
        const SizedBox(height: 14),
        HandoverChecklist(job: job),
      ],
    ),
  );
}

String payoutSummary(BuybackPayout payout) => [
  payout.method.label,
  if (payout.amount != null) formatRm(payout.amount!),
  payout.paid
      ? 'Paid ${payout.payoutRef ?? ''}'.trim()
      : payoutStatusLabel(payout.status),
].join(' · ');
