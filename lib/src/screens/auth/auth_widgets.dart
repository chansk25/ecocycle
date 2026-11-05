import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../theme/appearance.dart';

class AuthLayout extends StatelessWidget {
  const AuthLayout({
    super.key,
    required this.title,
    required this.subtitle,
    required this.children,
    this.onBack,
    this.step,
    this.focused = false,
    this.animateSubtitle = false,
  });
  final String title;
  final String subtitle;
  final List<Widget> children;
  final VoidCallback? onBack;
  final int? step;
  final bool focused;
  final bool animateSubtitle;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.of(context).disableAnimations;
    final content = <Widget>[
      Row(
        children: [
          if (onBack != null) ...[
            IconButton(
              tooltip: 'Back',
              onPressed: onBack,
              icon: const Icon(AppIcons.arrowLeft),
            ),
            const SizedBox(width: 4),
          ],
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              gradient: AppGradients.brand,
              borderRadius: BorderRadius.circular(AppRadii.md),
              boxShadow: AppShadows.glow(AppColors.green, strength: 0.7),
            ),
            alignment: Alignment.center,
            child: const Icon(AppIcons.recycle, color: Colors.white, size: 27),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'EcoCycle',
                  style: TextStyle(
                    color: context.colors.ink,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  'SMART E-WASTE',
                  style: TextStyle(
                    color: context.colors.muted,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const ThemeToggleButton(),
        ],
      ),
      SizedBox(height: focused ? 28 : 32),
      Text(
        title,
        style: TextStyle(
          color: context.colors.ink,
          fontSize: 28,
          height: 1.2,
          fontWeight: FontWeight.w800,
        ),
      ),
      const SizedBox(height: 8),
      if (animateSubtitle)
        AnimatedSwitcher(
          duration: reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: Align(
            key: ValueKey(subtitle),
            alignment: Alignment.centerLeft,
            child: Text(
              subtitle,
              style: TextStyle(
                color: context.colors.muted,
                fontSize: 14,
                height: 1.5,
              ),
            ),
          ),
        )
      else
        Text(
          subtitle,
          style: TextStyle(
            color: context.colors.muted,
            fontSize: 14,
            height: 1.5,
          ),
        ),
      SizedBox(height: focused ? 22 : 28),
      if (step != null) ...[
        RecoverySteps(current: step!),
        const SizedBox(height: 28),
      ],
      ...children,
    ];

    return Scaffold(
      backgroundColor: context.colors.bg,
      body: SafeArea(
        child: focused
            ? LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 480),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0, end: 1),
                            duration: reducedMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 280),
                            curve: Curves.easeOutCubic,
                            builder: (context, progress, child) => Opacity(
                              opacity: progress,
                              child: Transform.translate(
                                offset: Offset(0, 12 * (1 - progress)),
                                child: child,
                              ),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: content,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              )
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: content,
                  ),
                ),
              ),
      ),
    );
  }
}

class AuthField extends StatefulWidget {
  const AuthField({
    super.key,
    required this.label,
    required this.controller,
    required this.icon,
    this.validator,
    this.password = false,
    this.enabled = true,
    this.hint,
    this.keyboardType,
    this.autofillHints,
    this.action = TextInputAction.next,
    this.onSubmitted,
    this.onChanged,
    this.inputFormatters,
    this.textAlign = TextAlign.start,
    this.fontSize = 15,
    this.autovalidateMode = AutovalidateMode.disabled,
    this.editingRevision = 0,
  });
  final String label;
  final TextEditingController controller;
  final IconData icon;
  final FormFieldValidator<String>? validator;
  final bool password;
  final bool enabled;
  final String? hint;
  final TextInputType? keyboardType;
  final Iterable<String>? autofillHints;
  final TextInputAction action;
  final VoidCallback? onSubmitted;
  final ValueChanged<String>? onChanged;
  final List<TextInputFormatter>? inputFormatters;
  final TextAlign textAlign;
  final double fontSize;
  final AutovalidateMode autovalidateMode;

  /// Renew the platform editor after a failed submission without discarding
  /// the controller, focus node or this field's password visibility preference.
  final int editingRevision;

  @override
  State<AuthField> createState() => _AuthFieldState();
}

class _AuthFieldState extends State<AuthField> {
  bool visible = false;
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _togglePassword() {
    final selection = widget.controller.selection;
    setState(() => visible = !visible);
    // The suffix button can take keyboard focus on the web. Keep the editor's
    // node and selection so toggling obscureText leaves typing usable.
    _focus.requestFocus();
    widget.controller.selection = selection;
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      key: ValueKey(widget.editingRevision),
      controller: widget.controller,
      focusNode: _focus,
      enabled: widget.enabled,
      autovalidateMode: widget.autovalidateMode,
      validator: widget.validator,
      obscureText: widget.password && !visible,
      keyboardType: widget.keyboardType,
      autofillHints: widget.autofillHints,
      textInputAction: widget.action,
      autocorrect: false,
      enableSuggestions: !widget.password,
      inputFormatters: widget.inputFormatters,
      textAlign: widget.textAlign,
      style: TextStyle(color: context.colors.ink, fontSize: widget.fontSize),
      onFieldSubmitted: (_) => widget.onSubmitted?.call(),
      onChanged: widget.onChanged,
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        fillColor: context.colors.panel,
        errorMaxLines: 3,
        prefixIcon: Icon(widget.icon, size: 21),
        suffixIcon: widget.password
            ? IconButton(
                tooltip: visible ? 'Hide password' : 'Show password',
                onPressed: widget.enabled ? _togglePassword : null,
                icon: Icon(visible ? AppIcons.hide : AppIcons.show, size: 21),
              )
            : null,
      ),
    );
  }
}

class AuthSubmitButton extends StatelessWidget {
  const AuthSubmitButton({
    super.key,
    required this.label,
    required this.icon,
    required this.loading,
    required this.onPressed,
    this.backgroundColor,
  });
  final String label;
  final IconData icon;
  final bool loading;
  final VoidCallback onPressed;
  final Color? backgroundColor;
  @override
  Widget build(BuildContext context) => FilledButton.icon(
    onPressed: loading ? null : onPressed,
    style: backgroundColor == null
        ? null
        : FilledButton.styleFrom(
            backgroundColor: backgroundColor,
            foregroundColor: Colors.white,
          ),
    icon: loading
        ? const SizedBox(
            width: 19,
            height: 19,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(icon, size: 20),
    label: Text(loading ? 'Please wait...' : label),
  );
}

class AuthNotice extends StatelessWidget {
  const AuthNotice({super.key, required this.message, this.error = false});
  final String message;
  final bool error;
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: error ? context.colors.redSoft : context.colors.blueSoft,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(
          color: error
              ? context.colors.red.withValues(alpha: .3)
              : context.colors.blue.withValues(alpha: .3),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            error ? AppIcons.error : AppIcons.info,
            size: 19,
            color: error ? context.colors.red : context.colors.blue,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: context.colors.ink,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class PasswordRequirements extends StatelessWidget {
  const PasswordRequirements({super.key, required this.controller});
  final TextEditingController controller;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller,
    builder: (context, value, _) {
      final password = value.text;
      return Wrap(
        spacing: 16,
        runSpacing: 6,
        children: [
          _rule(
            context,
            '8+ characters',
            password.length >= 8 && password.length <= 72,
          ),
          _rule(context, 'A letter', RegExp(r'[A-Za-z]').hasMatch(password)),
          _rule(context, 'A number', RegExp(r'\d').hasMatch(password)),
        ],
      );
    },
  );

  Widget _rule(BuildContext context, String label, bool met) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(
        met ? AppIcons.checkCircleSolid : AppIcons.circle,
        size: 14,
        color: met ? context.colors.green : context.colors.muted,
      ),
      const SizedBox(width: 5),
      Text(
        label,
        style: TextStyle(
          fontSize: 12,
          color: met ? context.colors.green : context.colors.muted,
        ),
      ),
    ],
  );
}

class RecoverySteps extends StatelessWidget {
  const RecoverySteps({super.key, required this.current});
  final int current;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (var i = 1; i <= 3; i++) ...[
        if (i > 1) const Expanded(child: Divider(indent: 10, endIndent: 10)),
        Column(
          children: [
            CircleAvatar(
              radius: 14,
              backgroundColor: i <= current
                  ? AppColors.green
                  : context.colors.line,
              child: i < current
                  ? const Icon(AppIcons.check, size: 16, color: Colors.white)
                  : Text(
                      '$i',
                      style: TextStyle(
                        fontSize: 12,
                        color: i <= current
                            ? Colors.white
                            : context.colors.muted,
                      ),
                    ),
            ),
            const SizedBox(height: 7),
            Text(
              ['Email', 'Verify', 'Reset'][i - 1],
              style: TextStyle(
                fontSize: 12,
                color: i <= current ? context.colors.ink : context.colors.muted,
              ),
            ),
          ],
        ),
      ],
    ],
  );
}
