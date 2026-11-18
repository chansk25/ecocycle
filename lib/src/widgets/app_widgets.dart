import 'package:flutter/material.dart';
export '../theme/appearance.dart';

import '../models/app_models.dart';
import '../theme/app_icons.dart';
import '../theme/app_theme.dart';
import 'motion.dart';

class AppPage extends StatelessWidget {
  const AppPage({
    super.key,
    required this.children,
    this.maxWidth = 390,
    this.padding = const EdgeInsets.fromLTRB(20, 18, 20, 30),
  });

  final List<Widget> children;
  final double maxWidth;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [context.colors.bgTop, context.colors.bg],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: StaggeredEntrance(
            builder: (context, entrance) => ListView(
              padding: padding,
              children: [
                for (var i = 0; i < children.length; i++)
                  EntranceItem(
                    key: children[i].key == null
                        ? null
                        : ValueKey<Key>(children[i].key!),
                    entrance: entrance,
                    index: i,
                    child: children[i],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class EcoBottomNav extends StatelessWidget {
  const EcoBottomNav({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.activeColor = AppColors.green,
  });

  final List<EcoNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Color activeColor;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        height: 76,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: context.colors.panel,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadii.xl),
          ),
          border: Border(top: BorderSide(color: context.colors.lineSoft)),
          boxShadow: AppShadows.nav,
        ),
        child: Row(
          children: List.generate(items.length, (index) {
            return Expanded(
              child: _NavButton(
                item: items[index],
                active: selectedIndex == index,
                activeColor: activeColor,
                onTap: () => onSelected(index),
              ),
            );
          }),
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.item,
    required this.active,
    required this.activeColor,
    required this.onTap,
  });

  final EcoNavItem item;
  final bool active;
  final Color activeColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.of(context, AppMotion.medium);
    final color = active
        ? context.colors.tone(activeColor)
        : context.colors.muted;
    return Semantics(
      button: true,
      selected: active,
      label: item.label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: duration,
              curve: AppMotion.curve,
              width: active ? 54 : 40,
              height: 30,
              decoration: BoxDecoration(
                color: active
                    ? activeColor.withValues(alpha: 0.13)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              child: AnimatedScale(
                scale: active ? 1.08 : 1,
                duration: duration,
                curve: Curves.easeOutBack,
                child: Icon(
                  active ? item.activeIcon : item.icon,
                  color: context.colors.tone(color),
                  size: 23,
                ),
              ),
            ),
            const SizedBox(height: 5),
            AnimatedDefaultTextStyle(
              duration: duration,
              style: DefaultTextStyle.of(context).style.copyWith(
                color: color,
                fontSize: 10.5,
                height: 1,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
              ),
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class EcoPrimaryBottomNav extends StatelessWidget {
  const EcoPrimaryBottomNav({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  }) : assert(items.length == 5);

  final List<EcoNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final centerActive = selectedIndex == 2;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: 100,
        child: Stack(
          children: [
            Positioned(
              top: 22,
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: context.colors.panel,
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(AppRadii.xl),
                  ),
                  border: Border(
                    top: BorderSide(color: context.colors.lineSoft),
                  ),
                  boxShadow: AppShadows.nav,
                ),
                child: Row(
                  children: List.generate(items.length, (index) {
                    if (index == 2) return const Expanded(child: SizedBox());
                    return Expanded(
                      child: _NavButton(
                        item: items[index],
                        active: index == selectedIndex,
                        activeColor: AppColors.green,
                        onTap: () => onSelected(index),
                      ),
                    );
                  }),
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Center(
                child: Tooltip(
                  message: 'Book home pickup',
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedScale(
                        duration: AppMotion.of(context, AppMotion.medium),
                        curve: Curves.easeOutBack,
                        scale: centerActive ? 1.06 : 1,
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: context.colors.panel,
                              width: 4,
                            ),
                          ),
                          child: Pressable(
                            key: const Key('primary-book-nav'),
                            onTap: () => onSelected(2),
                            semanticLabel: items[2].label,
                            pressedScale: 0.92,
                            borderRadius: BorderRadius.circular(32),
                            gradient: const LinearGradient(
                              colors: [AppColors.green2, AppColors.greenDeep],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            shadow: AppShadows.glow(AppColors.green),
                            hoverShadow: AppShadows.glow(
                              AppColors.green,
                              strength: 1.4,
                            ),
                            pressedShadow: AppShadows.glow(
                              AppColors.green,
                              strength: 0.5,
                            ),
                            child: SizedBox(
                              width: 58,
                              height: 58,
                              child: Icon(
                                centerActive
                                    ? items[2].activeIcon
                                    : items[2].icon,
                                color: Colors.white,
                                size: 27,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        items[2].label,
                        style: TextStyle(
                          color: context.colors.green,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SurfaceCard extends StatelessWidget {
  const SurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.margin = EdgeInsets.zero,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? context.colors.panel,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: context.colors.lineSoft),
        boxShadow: AppShadows.card,
      ),
      child: child,
    );
  }
}

class SearchPill extends StatelessWidget {
  const SearchPill({
    super.key,
    required this.text,
    this.icon = AppIcons.search,
    this.trailing,
  });

  final String text;
  final IconData icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 50),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: context.colors.panel,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: context.colors.line),
        boxShadow: AppShadows.card,
      ),
      child: Row(
        children: [
          Icon(icon, color: context.colors.muted, size: 19),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: context.colors.muted,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                height: 1.18,
              ),
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

class PartBadge extends StatelessWidget {
  const PartBadge({super.key, required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final color = context.colors.tone(this.color);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: context.colors.tone(color),
          fontSize: 11,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.label, {super.key, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final color = context.colors.tone(this.color);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: context.colors.tone(color),
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Fills [field] with the address found for a map pin only when the field is
/// empty. Otherwise returns the suggestion to offer, so a typed house or unit
/// number is never overwritten.
String? pinAddressSuggestion(TextEditingController field, String? suggested) {
  final found = suggested?.trim();
  if (found == null || found.isEmpty) return null;
  final typed = field.text.trim();
  if (typed.isEmpty) {
    field.text = found;
    return null;
  }
  return typed.toLowerCase() == found.toLowerCase() ? null : found;
}

class AddressSuggestion extends StatelessWidget {
  const AddressSuggestion({
    super.key,
    required this.address,
    required this.onUse,
    required this.onDismiss,
  });

  final String address;
  final VoidCallback onUse;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 4, bottom: 8),
    padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
    decoration: BoxDecoration(
      color: context.colors.greenSoft.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(AppRadii.md),
      border: Border.all(color: AppColors.green.withValues(alpha: 0.25)),
    ),
    child: Row(
      children: [
        Icon(AppIcons.mapPin, color: context.colors.green, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Address found for this pin',
                style: TextStyle(
                  color: context.colors.greenDeep,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                address,
                style: TextStyle(color: context.colors.ink, fontSize: 13),
              ),
            ],
          ),
        ),
        TextButton(onPressed: onUse, child: const Text('Use')),
        IconButton(
          tooltip: 'Keep my address',
          onPressed: onDismiss,
          icon: const Icon(AppIcons.close, size: 18),
        ),
      ],
    ),
  );
}

/// Marketplace order status in customer wording, with a matching colour.
class OrderStatusBadge extends StatelessWidget {
  const OrderStatusBadge(this.status, {super.key});

  final String status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      'processing' => ('Processing', AppColors.blue),
      'shipped' => ('Shipped', AppColors.purple),
      'completed' => ('Delivered', AppColors.green),
      'cancelled' => ('Cancelled', AppColors.red),
      'refunded' => ('Refunded', AppColors.red),
      _ => (status, context.colors.muted),
    };
    return StatusBadge(label, color: color);
  }
}

class ModuleHero extends StatelessWidget {
  const ModuleHero({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.badge,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final String badge;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final deep = Color.lerp(color, AppColors.ink, 0.28)!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final showVisual = constraints.maxWidth > 330;
        final textWidth = showVisual
            ? constraints.maxWidth - 120
            : constraints.maxWidth;
        return Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 156),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.xl),
            gradient: LinearGradient(
              colors: [color, deep],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            boxShadow: AppShadows.glow(color),
          ),
          child: Stack(
            children: [
              const Positioned(
                right: -36,
                top: -46,
                child: _HeroBubble(size: 160, opacity: 0.10),
              ),
              const Positioned(
                right: 54,
                bottom: -58,
                child: _HeroBubble(size: 120, opacity: 0.07),
              ),
              if (showVisual)
                Positioned(right: 20, top: 22, child: _HeroIcon(icon: icon)),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _HeroBadge(label: badge),
                    const SizedBox(height: 14),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: textWidth),
                      child: Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 25,
                          height: 1.14,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(height: 9),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: textWidth),
                      child: Text(
                        subtitle,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.88),
                          fontSize: 13,
                          height: 1.4,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (trailing != null) ...[
                      const SizedBox(height: 18),
                      trailing!,
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _HeroBubble extends StatelessWidget {
  const _HeroBubble({required this.size, required this.opacity});

  final double size;
  final double opacity;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: Colors.white.withValues(alpha: opacity),
    ),
  );
}

class _HeroBadge extends StatelessWidget {
  const _HeroBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(8, 5, 11, 5),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(AppRadii.pill),
      border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(AppIcons.leaf, color: Colors.white, size: 14),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.2,
          ),
        ),
      ],
    ),
  );
}

class _HeroIcon extends StatelessWidget {
  const _HeroIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: AppMotion.of(context, const Duration(milliseconds: 700)),
    curve: Curves.easeOutBack,
    builder: (context, t, child) => Transform.rotate(
      angle: -0.25 * (1 - t),
      child: Transform.scale(scale: 0.6 + 0.4 * t, child: child),
    ),
    child: Container(
      width: 76,
      height: 76,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: Colors.white.withValues(alpha: 0.32)),
      ),
      child: Icon(icon, color: Colors.white, size: 38),
    ),
  );
}

class ScreenTitle extends StatelessWidget {
  const ScreenTitle({
    super.key,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: context.colors.ink,
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    height: 1.18,
                    letterSpacing: -0.4,
                  ),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: context.colors.muted,
                      fontSize: 14,
                      height: 1.34,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
  }
}

class AdminHeader extends StatelessWidget {
  const AdminHeader({
    super.key,
    required this.title,
    required this.subtitle,
    required this.owner,
  });

  final String title;
  final String subtitle;
  final String owner;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: context.colors.ink,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    height: 1.22,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: context.colors.muted,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          PartBadge(label: owner, color: AppColors.green),
        ],
      ),
    );
  }
}

class SoftIcon extends StatelessWidget {
  const SoftIcon({
    super.key,
    required this.icon,
    required this.color,
    this.size = 46,
  });

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = context.colors.tone(this.color);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            color.withValues(alpha: 0.18),
            color.withValues(alpha: 0.08),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Icon(icon, color: context.colors.tone(color), size: size * 0.5),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle({super.key, required this.title, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              color: context.colors.ink,
              fontSize: 18,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.2,
              height: 1.3,
            ),
          ),
        ),
        ?action,
      ],
    );
  }
}

class StatsRow extends StatelessWidget {
  const StatsRow({super.key, required this.stats});

  final List<StatData> stats;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 760 ? stats.length : 2;
        final gap = 10.0;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: stats
              .map(
                (stat) => SizedBox(
                  width: width,
                  child: StatCard(data: stat),
                ),
              )
              .toList(),
        );
      },
    );
  }
}

class StatCard extends StatelessWidget {
  const StatCard({super.key, required this.data});

  final StatData data;

  @override
  Widget build(BuildContext context) {
    final color = data.color ?? AppColors.green;
    return SurfaceCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SoftIcon(icon: data.icon, color: color, size: 36),
          const SizedBox(height: 12),
          Text(
            data.value,
            style: TextStyle(
              color: context.colors.ink,
              fontSize: 21,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            data.label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class ShortcutStrip extends StatelessWidget {
  const ShortcutStrip({super.key, required this.items});

  final List<ActionData> items;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(child: _ShortcutTile(item: items[i])),
        ],
      ],
    );
  }
}

class _ShortcutTile extends StatelessWidget {
  const _ShortcutTile({required this.item});

  final ActionData item;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: item.onTap,
    border: Border.all(color: context.colors.lineSoft),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(6, 14, 6, 12),
      child: Column(
        children: [
          SoftIcon(icon: item.icon, color: item.color, size: 46),
          const SizedBox(height: 9),
          Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: context.colors.ink,
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    ),
  );
}

class InfoRow extends StatelessWidget {
  const InfoRow({
    super.key,
    required this.label,
    required this.value,
    this.stacked = false,
  });

  final String label;
  final String value;

  /// Addresses and narrative content use the full reading width.
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    Widget fields(BuildContext context, BoxConstraints constraints) {
      final scaler = MediaQuery.textScalerOf(context);
      final width = constraints.hasBoundedWidth
          ? constraints.maxWidth
          : MediaQuery.sizeOf(context).width;
      final labelWidth = (width * .34).clamp(104.0, 168.0).toDouble();
      final valueStyle = TextStyle(
        color: context.colors.ink,
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 1.45,
      );
      var useStack =
          stacked ||
          !constraints.hasBoundedWidth ||
          width < 300 ||
          scaler.scale(14) > 19.6;
      final labelStyle = TextStyle(
        color: context.colors.muted,
        fontSize: 13,
        fontWeight: FontWeight.w500,
        height: 1.45,
      );
      if (!useStack) {
        final labelPainter = TextPainter(
          text: TextSpan(text: label, style: labelStyle),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 2,
        )..layout(maxWidth: labelWidth);
        final painter = TextPainter(
          text: TextSpan(text: value, style: valueStyle),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 2,
        )..layout(maxWidth: width - labelWidth - 16);
        useStack = painter.didExceedMaxLines || labelPainter.didExceedMaxLines;
        labelPainter.dispose();
        painter.dispose();
      }
      final labelText = Text(
        label,
        textAlign: TextAlign.start,
        style: labelStyle,
      );
      final valueText = Text(
        value,
        textAlign: TextAlign.start,
        softWrap: true,
        style: valueStyle.copyWith(
          fontWeight: useStack ? FontWeight.w500 : FontWeight.w600,
        ),
      );
      return MergeSemantics(
        child: useStack
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [labelText, const SizedBox(height: 8), valueText],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: labelWidth, child: labelText),
                  const SizedBox(width: 16),
                  Expanded(child: valueText),
                ],
              ),
      );
    }

    // AlertDialog measures content intrinsically; stacked fields support that
    // measurement without asking LayoutBuilder to run a speculative layout.
    final inDialog =
        context.findAncestorWidgetOfExactType<AlertDialog>() != null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: stacked || inDialog
          ? fields(context, const BoxConstraints())
          : LayoutBuilder(builder: fields),
    );
  }
}

/// Totals keep a shared trailing edge; reading fields use [InfoRow] instead.
class AmountRow extends StatelessWidget {
  const AmountRow({
    super.key,
    required this.label,
    required this.value,
    this.emphasized = false,
  });

  final String label;
  final String value;
  final bool emphasized;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final largeText = MediaQuery.textScalerOf(context).scale(14) > 19.6;
        final labelText = Text(
          label,
          textAlign: TextAlign.start,
          style: TextStyle(
            color: emphasized ? context.colors.ink : context.colors.muted,
            fontSize: emphasized ? 16 : 14,
            fontWeight: emphasized ? FontWeight.w700 : FontWeight.w500,
            height: 1.45,
          ),
        );
        final valueText = Text(
          value,
          textAlign: TextAlign.end,
          style: TextStyle(
            color: emphasized ? context.colors.green : context.colors.ink,
            fontSize: emphasized ? 22 : 14,
            fontWeight: emphasized ? FontWeight.w800 : FontWeight.w600,
            height: 1.35,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        );
        return MergeSemantics(
          child: constraints.maxWidth < 280 || largeText
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [labelText, const SizedBox(height: 6), valueText],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: labelText),
                    const SizedBox(width: 16),
                    Expanded(child: valueText),
                  ],
                ),
        );
      },
    ),
  );
}

class TimelineStep extends StatelessWidget {
  const TimelineStep({
    super.key,
    required this.title,
    required this.subtitle,
    this.active = false,
  });

  final String title;
  final String subtitle;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedContainer(
            duration: AppMotion.of(context, AppMotion.medium),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: active ? AppColors.green : context.colors.panel,
              shape: BoxShape.circle,
              border: Border.all(
                color: active ? AppColors.green : context.colors.line,
                width: 1.5,
              ),
              boxShadow: active ? AppShadows.glow(AppColors.green) : null,
            ),
            child: Icon(
              active ? AppIcons.check : AppIcons.circle,
              color: active ? Colors.white : context.colors.muted,
              size: 15,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: context.colors.ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: context.colors.muted,
                    fontSize: 12,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class BinStatusCard extends StatelessWidget {
  const BinStatusCard({super.key, required this.bin});

  final BinData bin;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SoftIcon(icon: AppIcons.trash, color: bin.color, size: 40),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      bin.name,
                      style: TextStyle(
                        color: context.colors.ink,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      bin.location,
                      style: TextStyle(
                        color: context.colors.muted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              StatusBadge(bin.status, color: bin.color),
            ],
          ),
          const SizedBox(height: 12),
          FillMeter(value: bin.fillLevel, color: bin.color),
          const SizedBox(height: 8),
          Text(
            'Fill level ${(bin.fillLevel * 100).round()}%',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// Rounded progress bar that animates to its value on first build and on
/// every change.
class FillMeter extends StatelessWidget {
  const FillMeter({
    super.key,
    required this.value,
    this.color = AppColors.green,
    this.height = 10,
  });

  final double value;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.clamp(0, 1)),
      duration: AppMotion.of(context, const Duration(milliseconds: 700)),
      curve: AppMotion.curve,
      builder: (context, progress, _) => ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: LinearProgressIndicator(
          minHeight: height,
          value: progress,
          backgroundColor: context.colors.lineSoft,
          valueColor: AlwaysStoppedAnimation<Color>(color),
        ),
      ),
    );
  }
}

class VoucherCard extends StatelessWidget {
  const VoucherCard({super.key, required this.title, required this.points});

  final String title;
  final String points;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          const SoftIcon(
            icon: AppIcons.coupon,
            color: AppColors.amber,
            size: 46,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: context.colors.ink,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  points,
                  style: TextStyle(color: context.colors.muted, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class QrPreview extends StatelessWidget {
  const QrPreview({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 172,
      height: 172,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: context.colors.line),
        boxShadow: AppShadows.card,
      ),
      child: CustomPaint(painter: QrPainter()),
    );
  }
}

class QrPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = AppColors.ink;
    final cell = size.width / 9;
    final active = <Offset>[
      Offset(0, 0),
      Offset(1, 0),
      Offset(2, 0),
      Offset(0, 1),
      Offset(2, 1),
      Offset(0, 2),
      Offset(1, 2),
      Offset(2, 2),
      Offset(6, 0),
      Offset(7, 0),
      Offset(8, 0),
      Offset(6, 1),
      Offset(8, 1),
      Offset(6, 2),
      Offset(7, 2),
      Offset(8, 2),
      Offset(0, 6),
      Offset(1, 6),
      Offset(2, 6),
      Offset(0, 7),
      Offset(2, 7),
      Offset(0, 8),
      Offset(1, 8),
      Offset(2, 8),
      Offset(4, 1),
      Offset(3, 3),
      Offset(5, 3),
      Offset(7, 4),
      Offset(4, 5),
      Offset(6, 6),
      Offset(8, 7),
      Offset(5, 8),
      Offset(7, 8),
    ];

    for (final offset in active) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            offset.dx * cell,
            offset.dy * cell,
            cell * 0.78,
            cell * 0.78,
          ),
          Radius.circular(cell * 0.12),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
