import 'package:flutter/material.dart';

/// Inline history, in the newest-first order supplied by the feature.
class HistoryPreview<T> extends StatefulWidget {
  const HistoryPreview({
    super.key,
    required this.items,
    required this.itemBuilder,
    this.spacing = 0,
    this.moreButton,
    this.initiallyExpanded = false,
  });

  final List<T> items;
  final Widget Function(T item) itemBuilder;
  final double spacing;
  final Widget? moreButton;
  final bool initiallyExpanded;

  @override
  State<HistoryPreview<T>> createState() => _HistoryPreviewState<T>();
}

class _HistoryPreviewState<T> extends State<HistoryPreview<T>>
    with AutomaticKeepAliveClientMixin {
  static const previewCount = 3;
  late bool _expanded = widget.initiallyExpanded;

  @override
  bool get wantKeepAlive => _expanded;

  void _toggle() {
    setState(() => _expanded = !_expanded);
    updateKeepAlive();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final canExpand =
        widget.items.length > previewCount || widget.moreButton != null;
    final rows = _expanded ? widget.items : widget.items.take(previewCount);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final row in rows) ...[
          widget.itemBuilder(row),
          if (widget.spacing > 0) SizedBox(height: widget.spacing),
        ],
        if (_expanded && widget.moreButton != null) widget.moreButton!,
        if (canExpand)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Semantics(
              expanded: _expanded,
              child: TextButton.icon(
                onPressed: _toggle,
                icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
                label: Text(_expanded ? 'Show less' : 'View all'),
              ),
            ),
          ),
      ],
    );
  }
}
