import '../../widgets/app_loading_indicator.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import '../../widgets/logout_confirmation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app_routes.dart';
import '../../models/account_data.dart';
import '../../models/app_models.dart';
import '../../services/account_store.dart';
import '../../services/marketplace_store.dart';
import '../../services/auth_service.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/account_avatar.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/glass.dart';
import '../auth/auth_navigation.dart';
import 'profile_edit_screens.dart';
import 'profile_photo_editor.dart';
import 'my_orders_page.dart';
import 'rewards_page.dart';
import '../../services/reward_store.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({
    super.key,
    required this.subsystem,
    this.active = true,
    this.store,
    this.onAccountUpdated,
    this.marketplaceStore,
    this.onViewRewards,
    this.rewardStore,
  });

  final Subsystem subsystem;
  final bool active;
  final AccountStore? store;
  final ValueChanged<AccountDetails>? onAccountUpdated;
  final MarketplaceStore? marketplaceStore;
  final VoidCallback? onViewRewards;
  final RewardStore? rewardStore;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  AccountStore? _store;
  Future<AccountDetails>? _details;

  /// The name on the page, for the logout confirmation.
  String? _shownName;
  bool _signingOut = false;
  bool _photoBusy = false;
  bool _deleting = false;

  AccountStore get store =>
      _store ??= widget.store ?? SupabaseAccountStore(Supabase.instance.client);

  @override
  void initState() {
    super.initState();
    if (widget.active) _details = store.load();
  }

  @override
  void didUpdateWidget(covariant ProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) _store = null;
    if (widget.active &&
        (!oldWidget.active || oldWidget.store != widget.store)) {
      _details = store.load();
    }
  }

  Future<void> _refresh() {
    setState(() {
      _details = store.load();
    });
    return waitForPageRead(_details!);
  }

  Future<void> _openRewards() async {
    if (widget.onViewRewards != null) {
      widget.onViewRewards!();
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Rewards')),
          body: RewardsPage(store: widget.rewardStore),
        ),
      ),
    );
    if (mounted) _refresh();
  }

  Future<void> _editDetails(AccountDetails details) async {
    final updated = await Navigator.of(context).push<AccountDetails>(
      MaterialPageRoute(
        builder: (_) =>
            EditPersonalDetailsScreen(details: details, store: store),
      ),
    );
    if (mounted && updated != null) {
      _showUpdated(updated);
    }
  }

  Future<void> _editAddress(AccountDetails details) async {
    final updated = await Navigator.of(context).push<AccountDetails>(
      MaterialPageRoute(
        builder: (_) => EditPickupAddressScreen(details: details, store: store),
      ),
    );
    if (mounted && updated != null) {
      _showUpdated(updated);
    }
  }

  void _showUpdated(AccountDetails updated) {
    setState(() {
      _details = Future.value(updated);
    });
    widget.onAccountUpdated?.call(updated);
  }

  Future<void> _changePhoto(AccountDetails details) async {
    if (_photoBusy) return;
    final action = await showEcoSheet<_PhotoAction>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const EcoSheetHeader('Profile photo'),
              ListTile(
                leading: const Icon(AppIcons.images),
                title: const Text('Choose from gallery'),
                onTap: () => Navigator.pop(sheetContext, _PhotoAction.gallery),
              ),
              ListTile(
                leading: const Icon(AppIcons.camera),
                title: const Text('Take photo'),
                onTap: () => Navigator.pop(sheetContext, _PhotoAction.camera),
              ),
              if (details.user.avatarPath != null)
                ListTile(
                  leading: Icon(AppIcons.trash, color: context.colors.red),
                  title: const Text('Remove photo'),
                  onTap: () => Navigator.pop(sheetContext, _PhotoAction.remove),
                ),
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    setState(() => _photoBusy = true);
    try {
      if (action == _PhotoAction.remove) {
        final updated = await store.removeAvatar();
        if (mounted) _showUpdated(updated);
        return;
      }
      final picked = await ImagePicker().pickImage(
        source: action == _PhotoAction.camera
            ? ImageSource.camera
            : ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 90,
      );
      if (picked == null || !mounted) return;
      final sourceBytes = await picked.readAsBytes();
      if (sourceBytes.lengthInBytes > 12 * 1024 * 1024) {
        throw const AccountDataException('Choose a photo smaller than 12 MB.');
      }
      if (!mounted) return;
      final png = await Navigator.of(context).push<Uint8List>(
        MaterialPageRoute(
          builder: (_) => ProfilePhotoEditor(imageBytes: sourceBytes),
        ),
      );
      if (png == null || !mounted) return;
      final updated = await store.saveAvatar(png);
      if (mounted) _showUpdated(updated);
    } catch (error) {
      if (mounted) {
        AppNotice.show(
          context,
          error is PlatformException
              ? 'Photo access is unavailable. Check camera and photo permissions.'
              : accountErrorMessage(error),
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Future<void> _signOut() async {
    if (_signingOut) return;
    await confirmEcoLogout(
      context,
      name: _shownName,
      onConfirmed: () async {
        if (!mounted) return;
        setState(() => _signingOut = true);
        try {
          await AuthScope.of(context).signOut();
          if (!mounted) return;
          Navigator.of(
            context,
          ).pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
        } catch (error) {
          if (mounted) {
            AppNotice.show(
              context,
              authErrorMessage(error),
              kind: NoticeKind.error,
            );
          }
        } finally {
          if (mounted) setState(() => _signingOut = false);
        }
      },
    );
  }

  Future<void> _deleteAccount() async {
    if (_deleting) return;
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (_) => const _DeleteAccountDialog(),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _deleting = true);
    final auth = AuthScope.of(context);
    try {
      final loginClosed = await store.deleteAccount();
      try {
        await auth.signOut();
      } catch (_) {
        // The profile is already closed; a failed sign-out only leaves an
        // unusable local session that the next launch clears.
      }
      if (!mounted) return;
      Navigator.of(context).pushNamedAndRemoveUntil(
        AppRoutes.login,
        (_) => false,
        arguments: LoginArguments(
          message:
              'Your EcoCycle account was deleted. Your personal details were '
              'erased; transaction records are kept without them.'
              '${loginClosed ? '' : ' Contact EcoCycle to remove your sign-in email.'}',
        ),
      );
    } catch (error) {
      if (mounted) {
        AppNotice.show(
          context,
          accountErrorMessage(error),
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active && _details == null) return const SizedBox.shrink();
    return AppPage(
      onRefresh: _refresh,
      children: [
        ScreenTitle(
          title: 'My account',
          subtitle: 'Your details, addresses and preferences',
          trailing: IconButton(
            tooltip: 'Refresh profile',
            onPressed: _refresh,
            icon: Icon(AppIcons.refresh, color: context.accent),
          ),
        ),
        const SizedBox(height: 18),
        FutureBuilder<AccountDetails>(
          future: _details,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 90),
                child: Center(child: AppLoadingIndicator()),
              );
            }
            _shownName = snapshot.data?.user.fullName;
            if (snapshot.hasError || !snapshot.hasData) {
              return SurfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(AppIcons.offline, color: context.colors.muted),
                    const SizedBox(height: 10),
                    Text(
                      snapshot.hasError
                          ? accountErrorMessage(snapshot.error!)
                          : 'Account data is unavailable.',
                      style: TextStyle(color: context.colors.ink),
                    ),
                    const SizedBox(height: 12),
                    TextButton.icon(
                      onPressed: _refresh,
                      icon: const Icon(AppIcons.refresh),
                      label: const Text('Try again'),
                    ),
                  ],
                ),
              );
            }
            return Column(
              children: [
                _ProfileContent(
                  details: snapshot.data!,
                  onEditDetails: () => _editDetails(snapshot.data!),
                  onEditAddress: () => _editAddress(snapshot.data!),
                  onEditPhoto: () => _changePhoto(snapshot.data!),
                  photoBusy: _photoBusy,
                  onViewRewards: _openRewards,
                  onViewOrders: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          MyOrdersPage(store: widget.marketplaceStore),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 20),
        // The shared settings card takes the same pane as the cards above.
        Theme(
          data: Theme.of(context).copyWith(
            cardTheme: Theme.of(context).cardTheme.copyWith(
              color: GlassStyle.of(context).fillTop,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.xl),
                side: BorderSide(color: GlassStyle.of(context).edge),
              ),
            ),
          ),
          child: const AppearanceSettings(),
        ),
        const SizedBox(height: 20),
        Divider(color: context.colors.line),
        // A Material of their own, so a press on these rows shows over the
        // page backdrop.
        Material(
          type: MaterialType.transparency,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(AppIcons.swap, color: context.colors.blue),
            title: const Text('Switch subsystem'),
            trailing: const Icon(AppIcons.chevronRight),
            onTap: () => Navigator.of(
              context,
            ).pushNamedAndRemoveUntil(AppRoutes.subsystem, (_) => false),
          ),
        ),
        Material(
          type: MaterialType.transparency,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(AppIcons.logOut, color: context.colors.muted),
            title: Text(_signingOut ? 'Signing out...' : 'Log out'),
            onTap: _signingOut ? null : _signOut,
          ),
        ),
        Material(
          type: MaterialType.transparency,
          child: ListTile(
            key: const Key('delete-account'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(AppIcons.userX, color: context.colors.red),
            title: Text(
              _deleting ? 'Deleting account...' : 'Delete my account',
              style: TextStyle(color: context.colors.red),
            ),
            subtitle: const Text('Erase your personal details from EcoCycle'),
            onTap: _deleting || _signingOut ? null : _deleteAccount,
          ),
        ),
      ],
    );
  }
}

class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog();

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _confirm = TextEditingController();

  @override
  void initState() {
    super.initState();
    _confirm.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _confirm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    cancelAction: TextButton(
      onPressed: () => Navigator.pop(context, false),
      child: const Text('Keep account'),
    ),
    title: const Text('Delete your account?'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'This cannot be undone.\n\n'
            '• Your name, phone, email, address and photo are erased.\n'
            '• Your notifications and saved receipts are removed.\n'
            '• Completed bookings, orders and payouts stay as anonymous '
            'records for accounting.\n'
            '• You cannot sign in with this account again.\n\n'
            'Finish or cancel open pickups, payouts and return requests first.',
            style: TextStyle(height: 1.4),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('delete-confirm'),
            controller: _confirm,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'Type DELETE to confirm',
            ),
          ),
        ],
      ),
    ),
    actions: [
      FilledButton(
        key: const Key('confirm-delete-account'),
        style: FilledButton.styleFrom(
          backgroundColor: context.colors.red,
          foregroundColor: Theme.of(context).colorScheme.onError,
        ),
        onPressed: _confirm.text.trim().toUpperCase() == 'DELETE'
            ? () => Navigator.pop(context, true)
            : null,
        child: const Text('Delete account'),
      ),
    ],
  );
}

enum _PhotoAction { gallery, camera, remove }

class _ProfileContent extends StatelessWidget {
  const _ProfileContent({
    required this.details,
    required this.onEditDetails,
    required this.onEditAddress,
    required this.onEditPhoto,
    required this.photoBusy,
    required this.onViewOrders,
    this.onViewRewards,
  });

  final AccountDetails details;
  final VoidCallback onEditDetails;
  final VoidCallback onEditAddress;
  final VoidCallback onEditPhoto;
  final bool photoBusy;
  final VoidCallback onViewOrders;
  final VoidCallback? onViewRewards;

  @override
  Widget build(BuildContext context) {
    final user = details.user;
    final customer = details.customer;
    final address = customer.defaultAddress?.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          // The same lit-to-deep surface as the home hero.
          decoration: Theme.of(context).brightness == Brightness.dark
              ? BoxDecoration(
                  color: context.accentSoft,
                  borderRadius: BorderRadius.circular(AppRadii.xl),
                )
              : BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Color.lerp(context.accent, Colors.white, .10)!,
                      context.accent,
                      Color.lerp(context.accent, AppColors.ink, .34)!,
                    ],
                    stops: const [0, .42, 1],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(AppRadii.xl),
                  boxShadow: AppShadows.glow(context.accent, strength: .6),
                ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.xl),
            border: Border.all(color: Colors.white.withValues(alpha: .16)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  AccountAvatar(
                    name: user.fullName,
                    imageUrl: details.avatarUrl,
                    size: 56,
                    light: true,
                    semanticLabel: 'Edit profile photo',
                    onTap: photoBusy ? null : onEditPhoto,
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: IgnorePointer(
                      child: Container(
                        key: const Key('profile-camera-badge'),
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: context.colors.panel,
                          shape: BoxShape.circle,
                          border: Border.all(color: context.accent, width: 1.5),
                        ),
                        child: Icon(
                          AppIcons.camera,
                          size: 12,
                          color: context.accent,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.fullName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      user.email,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      'Member since ${_date(user.createdAt)}',
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _AccountShortcuts(
          points: user.rewardPoints,
          onViewOrders: onViewOrders,
          onViewRewards: onViewRewards,
        ),
        const SizedBox(height: 24),
        _SectionHeading(
          title: 'Personal details',
          action: 'Edit',
          icon: AppIcons.edit,
          onPressed: onEditDetails,
        ),
        const SizedBox(height: 10),
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ProfileField(label: 'Full name', value: user.fullName),
              Divider(height: 24, color: context.colors.line),
              _ProfileField(label: 'Email address', value: user.email),
              Divider(height: 24, color: context.colors.line),
              _ProfileField(
                label: 'Phone number',
                value: user.phoneNo?.isNotEmpty == true
                    ? user.phoneNo!
                    : 'Not added',
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        _SectionHeading(
          title: 'Home address',
          action: address == null || address.isEmpty ? 'Add' : 'Edit',
          icon: AppIcons.editLocation,
          onPressed: onEditAddress,
        ),
        const SizedBox(height: 10),
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ProfileField(
                label: 'Saved address',
                value: address == null || address.isEmpty
                    ? 'Add your home address'
                    : address,
              ),
              if (customer.pickupPoint != null) ...[
                Divider(height: 24, color: context.colors.line),
                _ProfileField(
                  label: 'Map pin',
                  value:
                      '${customer.pickupLat!.toStringAsFixed(5)}, '
                      '${customer.pickupLng!.toStringAsFixed(5)}',
                ),
              ],
              if (customer.preferredContact != null) ...[
                Divider(height: 24, color: context.colors.line),
                _ProfileField(
                  label: 'Preferred contact',
                  value: customer.preferredContact == 'phone'
                      ? 'Phone'
                      : 'Email',
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  String _date(DateTime date) {
    final local = date.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/'
        '${local.month.toString().padLeft(2, '0')}/${local.year}';
  }
}

class _AccountShortcuts extends StatelessWidget {
  const _AccountShortcuts({
    required this.points,
    required this.onViewOrders,
    this.onViewRewards,
  });

  final int points;
  final VoidCallback onViewOrders;
  final VoidCallback? onViewRewards;

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _AccountShortcut(
            key: const Key('profile-orders'),
            icon: AppIcons.package,
            title: 'My orders',
            value: 'View purchases',
            caption: 'Track & return',
            onTap: onViewOrders,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _AccountShortcut(
            key: const Key('profile-rewards'),
            icon: AppIcons.gift,
            title: 'Rewards',
            value: '$points points',
            caption: onViewRewards == null ? 'Coming soon' : 'View wallet',
            onTap:
                onViewRewards ??
                () => AppNotice.show(
                  context,
                  'Reward earning and redemption are coming soon. Your current balance is $points points.',
                ),
          ),
        ),
      ],
    ),
  );
}

class _AccountShortcut extends StatelessWidget {
  const _AccountShortcut({
    super.key,
    required this.icon,
    required this.title,
    required this.value,
    required this.caption,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String value;
  final String caption;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(AppRadii.lg + 2),
      gradient: GlassStyle.of(context).gradient,
      border: Border.all(color: GlassStyle.of(context).edge),
      boxShadow: GlassStyle.of(context).shadow,
    ),
    child: _tile(context),
  );

  Widget _tile(BuildContext context) => Material(
    type: MaterialType.transparency,
    borderRadius: BorderRadius.circular(AppRadii.lg + 2),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SoftIcon(icon: icon, color: context.accent, size: 40),
                const Spacer(),
                Icon(
                  AppIcons.chevronRight,
                  size: 20,
                  color: context.colors.muted,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
            const SizedBox(height: 5),
            Text(
              value,
              style: TextStyle(
                color: context.accent,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              caption,
              style: TextStyle(color: context.colors.muted, fontSize: 12),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ProfileField extends StatelessWidget {
  const _ProfileField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => InfoRow(label: label, value: value);
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({
    required this.title,
    required this.action,
    required this.icon,
    required this.onPressed,
  });

  final String title;
  final String action;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: TextStyle(
            color: context.colors.ink,
            fontSize: 17,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
      TextButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        label: Text(action),
      ),
    ],
  );
}
