import 'package:flutter/material.dart';
import '../models/service_flow_data.dart';
import 'app_widgets.dart';

class InspectionGallery extends StatefulWidget {
  const InspectionGallery({
    super.key,
    required this.paths,
    required this.resolve,
    this.evidence = const [],
    this.fullscreen = false,
    this.initial = 0,
    this.screenLabel = true,
  });
  final List<String> paths;
  final List<Map<String, dynamic>> evidence;
  final Future<String> Function(String) resolve;
  final bool fullscreen, screenLabel;
  final int initial;
  @override
  State<InspectionGallery> createState() => _InspectionGalleryState();
}

class _InspectionGalleryState extends State<InspectionGallery> {
  late int index = widget.initial;
  final urls = <String, Future<String>>{};
  final transform = TransformationController();
  final viewport = GlobalKey();

  void zoom(double factor) {
    final size = viewport.currentContext?.size;
    if (size == null) return;
    final center = size.center(Offset.zero);
    final anchor = transform.toScene(center);
    final scale = (transform.value.getMaxScaleOnAxis() * factor).clamp(
      1.0,
      6.0,
    );
    final dx = (center.dx - anchor.dx * scale).clamp(
      size.width * (1 - scale),
      0.0,
    );
    final dy = (center.dy - anchor.dy * scale).clamp(
      size.height * (1 - scale),
      0.0,
    );
    transform.value = Matrix4.diagonal3Values(scale, scale, 1)
      ..setTranslationRaw(dx, dy, 0);
  }

  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  void select(int n) => setState(() {
    index = n;
    transform.value = Matrix4.identity();
  });
  Widget picture(int n, BoxFit fit) {
    final path = widget.paths[n];
    return FutureBuilder<String>(
      future: urls.putIfAbsent(path, () => widget.resolve(path)),
      builder: (context, s) {
        Widget retry() => IconButton(
          tooltip: 'Reload photo',
          icon: const Icon(Icons.refresh),
          onPressed: () => setState(() => urls.remove(path)),
        );
        if (s.hasError) return retry();
        if (!s.hasData) {
          return const Center(
            child: SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        return Image.network(
          s.requireData,
          fit: fit,
          errorBuilder: (_, _, _) => retry(),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.paths.length;
    if (count == 0) return const SizedBox.shrink();
    final info = index > 0 && index - 1 < widget.evidence.length
        ? widget.evidence[index - 1]
        : null;
    final added = DateTime.tryParse(info?['added_at']?.toString() ?? '');
    final caption = index == 0
        ? (widget.screenLabel ? 'AI photo · Screen' : 'Pickup proof')
        : info?['stage'] == 'handover'
        ? 'Handover photo'
        : 'Supporting photo';
    if (widget.fullscreen) {
      return Scaffold(
        appBar: AppBar(title: Text('$caption · ${index + 1}/$count')),
        body: Column(
          children: [
            Expanded(
              child: InteractiveViewer(
                key: viewport,
                transformationController: transform,
                minScale: 1,
                maxScale: 6,
                child: SizedBox.expand(child: picture(index, BoxFit.contain)),
              ),
            ),
            SafeArea(
              top: false,
              child: Wrap(
                alignment: WrapAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Previous photo',
                    onPressed: index == 0 ? null : () => select(index - 1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  for (final dir in [-1, 1])
                    IconButton(
                      tooltip: dir == 1 ? 'Zoom in' : 'Zoom out',
                      onPressed: () => zoom(dir == 1 ? 1.5 : 1 / 1.5),
                      icon: Icon(dir == 1 ? Icons.zoom_in : Icons.zoom_out),
                    ),
                  IconButton(
                    tooltip: 'Next photo',
                    onPressed: index + 1 == count
                        ? null
                        : () => select(index + 1),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Inspection photos',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 10),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => InspectionGallery(
                  paths: widget.paths,
                  resolve: widget.resolve,
                  evidence: widget.evidence,
                  initial: index,
                  fullscreen: true,
                  screenLabel: widget.screenLabel,
                ),
              ),
            ),
            child: Stack(
              children: [
                SizedBox(
                  height: 208,
                  width: double.infinity,
                  child: picture(index, BoxFit.contain),
                ),
                const Positioned(
                  right: 8,
                  bottom: 8,
                  child: Chip(label: Icon(Icons.zoom_in, size: 18)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text('$caption · ${index + 1}/$count'),
          if (added != null)
            Text(
              formatMalaysiaDayTime(added),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (count > 1)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (int n = 0; n < count; n++)
                    Semantics(
                      button: true,
                      selected: n == index,
                      label: 'Photo ${n + 1}',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => select(n),
                        child: Container(
                          width: 54,
                          height: 54,
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              width: 2,
                              color: n == index
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.transparent,
                            ),
                          ),
                          child: picture(n, BoxFit.cover),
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
}
