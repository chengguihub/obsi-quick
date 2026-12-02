import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../models/note.dart';
import '../theme/app_themes.dart';

enum StarPlanetMode {
  linked,
  all,
  local,
}

class StarPoint3D {
  final GraphNode node;
  final double x;
  final double y;
  final double z;
  final int degree;
  final Color color;

  const StarPoint3D({
    required this.node,
    required this.x,
    required this.y,
    required this.z,
    required this.degree,
    required this.color,
  });
}

class ProjectedStar {
  final StarPoint3D star;
  final double screenX;
  final double screenY;
  final double rotatedX;
  final double rotatedY;
  final double rotatedZ;
  final double perspective;
  final double radius;

  const ProjectedStar({
    required this.star,
    required this.screenX,
    required this.screenY,
    required this.rotatedX,
    required this.rotatedY,
    required this.rotatedZ,
    required this.perspective,
    required this.radius,
  });
}

/// Pure 3D sphere projection and folder-clustered Fibonacci layout helper.
class StarSphereMath {
  static List<StarPoint3D> buildSphereLayout(
    List<GraphNode> nodes,
    List<GraphEdge> edges,
  ) {
    if (nodes.isEmpty) return const [];

    final degreeMap = <String, int>{};
    for (final e in edges) {
      degreeMap[e.source] = (degreeMap[e.source] ?? 0) + 1;
      degreeMap[e.target] = (degreeMap[e.target] ?? 0) + 1;
    }

    // Group nodes by folder so same-folder stars form visible constellations.
    final grouped = <String, List<GraphNode>>{};
    for (final n in nodes) {
      grouped.putIfAbsent(n.folder, () => []).add(n);
    }
    final folderNames = grouped.keys.toList()..sort();

    final ordered = <GraphNode>[];
    for (final f in folderNames) {
      final list = grouped[f]!..sort((a, b) => a.title.compareTo(b.title));
      ordered.addAll(list);
    }

    final total = ordered.length;
    final goldenAngle = math.pi * (3.0 - math.sqrt(5.0));

    // Give each folder a subtle angular anchor offset to reinforce cluster cohesion.
    final folderAnchors = <String, double>{};
    for (var i = 0; i < folderNames.length; i++) {
      folderAnchors[folderNames[i]] = (i / math.max(1, folderNames.length)) * 0.65;
    }

    final points = <StarPoint3D>[];
    for (var i = 0; i < total; i++) {
      final node = ordered[i];
      final t = total == 1 ? 0.5 : i / (total - 1);
      final yBase = 1.0 - 2.0 * t; // +1 to -1
      final rSlice = math.sqrt(math.max(0.0, 1.0 - yBase * yBase));
      final anchor = folderAnchors[node.folder] ?? 0.0;
      final theta = goldenAngle * i + anchor;

      final deg = degreeMap[node.id] ?? 0;
      // Slight radial depth variation; connected hubs sit slightly closer to outer halo.
      final hash = node.id.codeUnits.fold<int>(0, (a, b) => (a * 33 + b) & 0xffff);
      final jitter = ((hash % 100) / 100.0 - 0.5) * 0.14;
      final radial = (0.94 + jitter + math.min(0.10, deg * 0.015)).clamp(0.82, 1.12);

      final x = math.cos(theta) * rSlice * radial;
      final y = yBase * radial;
      final z = math.sin(theta) * rSlice * radial;

      points.add(StarPoint3D(
        node: node,
        x: x,
        y: y,
        z: z,
        degree: deg,
        color: AppThemes.folderColor(node.folder),
      ));
    }
    return points;
  }

  static ProjectedStar projectPoint({
    required StarPoint3D star,
    required double yaw,
    required double pitch,
    required Size canvasSize,
    required double zoom,
  }) {
    final cosY = math.cos(yaw);
    final sinY = math.sin(yaw);
    final cosP = math.cos(pitch);
    final sinP = math.sin(pitch);

    // Rotate around Y axis (yaw)
    final rx = star.x * cosY + star.z * sinY;
    final rz1 = -star.x * sinY + star.z * cosY;

    // Rotate around X axis (pitch)
    final ry = star.y * cosP - rz1 * sinP;
    final rz = star.y * sinP + rz1 * cosP;

    const cameraDist = 3.1;
    final denom = math.max(0.45, cameraDist - rz);
    final perspective = cameraDist / denom;

    final sphereRadius =
        math.min(canvasSize.width, canvasSize.height) * 0.34 * zoom;

    final sx = canvasSize.width * 0.5 + rx * sphereRadius * perspective;
    final sy = canvasSize.height * 0.5 - ry * sphereRadius * perspective;
    final baseDot = 3.2 + math.min(4.6, star.degree * 0.68);
    final dotRadius = (baseDot * perspective).clamp(1.8, 12.0);

    return ProjectedStar(
      star: star,
      screenX: sx,
      screenY: sy,
      rotatedX: rx,
      rotatedY: ry,
      rotatedZ: rz,
      perspective: perspective,
      radius: dotRadius,
    );
  }
}

class StarPlanetView extends StatefulWidget {
  final List<NoteCard> allNotes;
  final GraphData graphData;
  final NoteCard? currentNote;
  final AppThemeSpec theme;
  final ValueChanged<NoteCard> onOpenNote;

  const StarPlanetView({
    super.key,
    required this.allNotes,
    required this.graphData,
    required this.currentNote,
    required this.theme,
    required this.onOpenNote,
  });

  @override
  State<StarPlanetView> createState() => _StarPlanetViewState();
}

class _StarPlanetViewState extends State<StarPlanetView>
    with SingleTickerProviderStateMixin {
  StarPlanetMode _mode = StarPlanetMode.linked;
  double _yaw = 0.45;
  double _pitch = 0.22;
  double _zoom = 1.0;
  double _scaleStartZoom = 1.0;

  double _velYaw = 0.0022; // Gentle idle spin
  double _velPitch = 0.0;
  bool _isDragging = false;

  // Smooth target animation when tapping a star
  double? _targetYaw;
  double? _targetPitch;

  String? _selectedNodeId;
  late Ticker _ticker;
  List<ProjectedStar> _lastProjected = const [];

  @override
  void initState() {
    super.initState();
    _selectedNodeId = widget.currentNote?.id;
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant StarPlanetView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedNodeId == null && widget.currentNote != null) {
      _selectedNodeId = widget.currentNote!.id;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    if (!mounted) return;
    if (_isDragging) return;

    var changed = false;
    if (_targetYaw != null && _targetPitch != null) {
      final dy = _targetYaw! - _yaw;
      final dp = _targetPitch! - _pitch;
      if (dy.abs() < 0.004 && dp.abs() < 0.004) {
        _yaw = _targetYaw!;
        _pitch = _targetPitch!;
        _targetYaw = null;
        _targetPitch = null;
      } else {
        _yaw += dy * 0.14;
        _pitch += dp * 0.14;
      }
      changed = true;
    } else {
      if (_velYaw.abs() > 0.0001 || _velPitch.abs() > 0.0001) {
        _yaw += _velYaw;
        _pitch = (_pitch + _velPitch).clamp(-1.38, 1.38);
        // Decay toward gentle idle rotation
        _velYaw = _velYaw * 0.94 + 0.0018 * 0.06;
        _velPitch *= 0.92;
        changed = true;
      }
    }

    if (changed) {
      setState(() {});
    }
  }

  ({List<GraphNode> nodes, List<GraphEdge> edges}) _filteredGraph() {
    final allNodes = widget.graphData.nodes;
    final allEdges = widget.graphData.edges;
    if (allNodes.isEmpty) return (nodes: const [], edges: const []);

    if (_mode == StarPlanetMode.all) {
      return (nodes: allNodes, edges: allEdges);
    }

    if (_mode == StarPlanetMode.linked) {
      final linkedIds = <String>{};
      for (final e in allEdges) {
        linkedIds.add(e.source);
        linkedIds.add(e.target);
      }
      if (linkedIds.isEmpty) {
        // Fallback so user doesn't see blank screen if vault has no wikilinks yet
        return (nodes: allNodes, edges: allEdges);
      }
      final nodes = allNodes.where((n) => linkedIds.contains(n.id)).toList();
      return (nodes: nodes, edges: allEdges);
    }

    // StarPlanetMode.local: current note (or selected) + 1-2 hop neighbors
    final centerId = _selectedNodeId ?? widget.currentNote?.id ?? allNodes.first.id;
    final hop1 = <String>{centerId};
    for (final e in allEdges) {
      if (e.source == centerId) hop1.add(e.target);
      if (e.target == centerId) hop1.add(e.source);
    }
    final hop2 = <String>{...hop1};
    for (final e in allEdges) {
      if (hop1.contains(e.source)) hop2.add(e.target);
      if (hop1.contains(e.target)) hop2.add(e.source);
    }
    final nodes = allNodes.where((n) => hop2.contains(n.id)).toList();
    final edges = allEdges
        .where((e) => hop2.contains(e.source) && hop2.contains(e.target))
        .toList();
    return (nodes: nodes, edges: edges);
  }

  void _handleTap(Offset localPos) {
    if (_lastProjected.isEmpty) return;
    ProjectedStar? hit;
    double bestDist = 28.0;

    // Iterate front-to-back (last item in sorted list is closest)
    for (var i = _lastProjected.length - 1; i >= 0; i--) {
      final p = _lastProjected[i];
      final d = (Offset(p.screenX, p.screenY) - localPos).distance;
      final hitRadius = math.max(18.0, p.radius + 10.0);
      if (d <= hitRadius && d < bestDist) {
        bestDist = d;
        hit = p;
      }
    }

    if (hit == null) {
      setState(() => _selectedNodeId = null);
      return;
    }

    HapticFeedback.lightImpact();

    // Rotate sphere to bring tapped star toward camera (+Z)
    final star = hit.star;
    final targetYaw = -math.atan2(star.x, star.z);
    final horiz = math.sqrt(star.x * star.x + star.z * star.z);
    final targetPitch = math.atan2(star.y, horiz).clamp(-1.25, 1.25);

    // Unwrap yaw for shortest angular path
    var deltaYaw = (targetYaw - _yaw) % (2 * math.pi);
    if (deltaYaw > math.pi) deltaYaw -= 2 * math.pi;
    if (deltaYaw < -math.pi) deltaYaw += 2 * math.pi;

    setState(() {
      _selectedNodeId = star.node.id;
      _targetYaw = _yaw + deltaYaw;
      _targetPitch = targetPitch;
      _velYaw = 0;
      _velPitch = 0;
    });
  }

  NoteCard? _findNoteById(String id) {
    for (final n in widget.allNotes) {
      if (n.id == id) return n;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredGraph();
    final stars3d = StarSphereMath.buildSphereLayout(filtered.nodes, filtered.edges);
    final selectedNote =
        _selectedNodeId != null ? _findNoteById(_selectedNodeId!) : null;
    final foldersPresent =
        filtered.nodes.map((n) => n.folder).toSet().toList()..sort();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(
            children: [
              _ModeChip(
                label: '已链接',
                selected: _mode == StarPlanetMode.linked,
                theme: widget.theme,
                onTap: () => setState(() => _mode = StarPlanetMode.linked),
              ),
              const SizedBox(width: 8),
              _ModeChip(
                label: '全库星球',
                selected: _mode == StarPlanetMode.all,
                theme: widget.theme,
                onTap: () => setState(() => _mode = StarPlanetMode.all),
              ),
              const SizedBox(width: 8),
              _ModeChip(
                label: '当前局部',
                selected: _mode == StarPlanetMode.local,
                theme: widget.theme,
                onTap: () => setState(() => _mode = StarPlanetMode.local),
              ),
              const Spacer(),
              Text(
                '${filtered.nodes.length}星 · ${filtered.edges.length}线',
                style: TextStyle(color: widget.theme.muted, fontSize: 11.5),
              ),
            ],
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final canvasSize = Size(
                    constraints.maxWidth,
                    constraints.maxHeight,
                  );
                  final projected = stars3d
                      .map((s) => StarSphereMath.projectPoint(
                            star: s,
                            yaw: _yaw,
                            pitch: _pitch,
                            canvasSize: canvasSize,
                            zoom: _zoom,
                          ))
                      .toList()
                    ..sort((a, b) => a.rotatedZ.compareTo(b.rotatedZ));
                  _lastProjected = projected;

                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) => _handleTap(details.localPosition),
                    onScaleStart: (details) {
                      _isDragging = true;
                      _targetYaw = null;
                      _targetPitch = null;
                      _scaleStartZoom = _zoom;
                    },
                    onScaleUpdate: (details) {
                      setState(() {
                        if (details.pointerCount >= 2) {
                          _zoom = (_scaleStartZoom * details.scale)
                              .clamp(0.65, 2.4);
                        }
                        final dx = details.focalPointDelta.dx;
                        final dy = details.focalPointDelta.dy;
                        _yaw += dx * 0.0085;
                        _pitch = (_pitch + dy * 0.0085).clamp(-1.38, 1.38);
                        _velYaw = dx * 0.0038;
                        _velPitch = dy * 0.0038;
                      });
                    },
                    onScaleEnd: (_) {
                      _isDragging = false;
                    },
                    child: CustomPaint(
                      size: canvasSize,
                      painter: _StarPlanetPainter(
                        projected: projected,
                        edges: filtered.edges,
                        selectedNodeId: _selectedNodeId,
                        theme: widget.theme,
                        zoom: _zoom,
                      ),
                    ),
                  );
                },
              ),
              // Folder color legend
              if (foldersPresent.isNotEmpty)
                Positioned(
                  left: 14,
                  top: 6,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: alphaColor(widget.theme.card, 0.72),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: widget.theme.hair),
                      ),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        children: foldersPresent.take(4).map((f) {
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: AppThemes.folderColor(f),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                f,
                                style: TextStyle(
                                  color: widget.theme.muted,
                                  fontSize: 10.5,
                                ),
                              ),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ),
              // Zoom controls
              Positioned(
                right: 14,
                top: 6,
                child: Column(
                  children: [
                    _ZoomButton(
                      icon: Icons.add_rounded,
                      theme: widget.theme,
                      onTap: () =>
                          setState(() => _zoom = (_zoom + 0.18).clamp(0.65, 2.4)),
                    ),
                    const SizedBox(height: 6),
                    _ZoomButton(
                      icon: Icons.remove_rounded,
                      theme: widget.theme,
                      onTap: () =>
                          setState(() => _zoom = (_zoom - 0.18).clamp(0.65, 2.4)),
                    ),
                    const SizedBox(height: 6),
                    _ZoomButton(
                      icon: Icons.center_focus_strong_rounded,
                      theme: widget.theme,
                      onTap: () => setState(() {
                        _zoom = 1.0;
                        _targetYaw = 0.45;
                        _targetPitch = 0.22;
                      }),
                    ),
                  ],
                ),
              ),
              // Bottom preview card when a star is tapped
              AnimatedPositioned(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                left: 14,
                right: 14,
                bottom: selectedNote != null ? 14 : -180,
                child: selectedNote == null
                    ? const SizedBox.shrink()
                    : _StarPreviewCard(
                        note: selectedNote,
                        theme: widget.theme,
                        onClose: () => setState(() => _selectedNodeId = null),
                        onOpen: () => widget.onOpenNote(selectedNote),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StarPlanetPainter extends CustomPainter {
  final List<ProjectedStar> projected;
  final List<GraphEdge> edges;
  final String? selectedNodeId;
  final AppThemeSpec theme;
  final double zoom;

  _StarPlanetPainter({
    required this.projected,
    required this.edges,
    required this.selectedNodeId,
    required this.theme,
    required this.zoom,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final sphereR = math.min(size.width, size.height) * 0.34 * zoom;

    // Subtle cosmic atmosphere aura behind the 3D sphere
    final bgGlow = Paint()
      ..shader = RadialGradient(
        colors: [
          alphaColor(theme.accent, theme.isDark ? 0.13 : 0.08),
          alphaColor(theme.accent, 0.0),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: sphereR * 1.45));
    canvas.drawCircle(center, sphereR * 1.45, bgGlow);

    // Subtle latitude/longitude orbital ring
    final orbitPaint = Paint()
      ..color = alphaColor(theme.muted, 0.14)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    canvas.drawCircle(center, sphereR, orbitPaint);

    final byId = <String, ProjectedStar>{};
    final neighbors = <String>{};
    for (final p in projected) {
      byId[p.star.node.id] = p;
    }
    if (selectedNodeId != null) {
      neighbors.add(selectedNodeId!);
      for (final e in edges) {
        if (e.source == selectedNodeId) neighbors.add(e.target);
        if (e.target == selectedNodeId) neighbors.add(e.source);
      }
    }

    // Draw constellation edges
    for (final e in edges) {
      final a = byId[e.source];
      final b = byId[e.target];
      if (a == null || b == null) continue;

      final isHighlighted = selectedNodeId != null &&
          (e.source == selectedNodeId || e.target == selectedNodeId);
      final avgZ = (a.rotatedZ + b.rotatedZ) * 0.5;
      final depthAlpha = ((avgZ + 1.15) / 2.3).clamp(0.12, 0.85);

      final linePaint = Paint()
        ..color = isHighlighted
            ? alphaColor(theme.accent, 0.88)
            : alphaColor(theme.muted, depthAlpha * 0.34)
        ..strokeWidth = isHighlighted ? 1.7 : 0.85
        ..style = PaintingStyle.stroke;

      // Slight quadratic curve bowing gently toward sphere surface
      final mid = Offset(
        (a.screenX + b.screenX) * 0.5,
        (a.screenY + b.screenY) * 0.5,
      );
      final outward = mid - center;
      final ctrl = mid + outward * 0.08;
      final path = Path()
        ..moveTo(a.screenX, a.screenY)
        ..quadraticBezierTo(ctrl.dx, ctrl.dy, b.screenX, b.screenY);
      canvas.drawPath(path, linePaint);
    }

    // Draw stars back-to-front
    for (final p in projected) {
      final isSelected = p.star.node.id == selectedNodeId;
      final isNeighbor = neighbors.contains(p.star.node.id);
      final depthNorm = ((p.rotatedZ + 1.15) / 2.3).clamp(0.18, 1.0);
      final starOpacity = isSelected
          ? 1.0
          : (selectedNodeId != null && !isNeighbor
              ? depthNorm * 0.42
              : depthNorm);

      final pos = Offset(p.screenX, p.screenY);
      final baseColor = p.star.color;

      // Multi-layered soft glow halo
      if (p.rotatedZ > -0.15 || isSelected || isNeighbor) {
        final haloPaint = Paint()
          ..color = alphaColor(
            baseColor,
            (isSelected ? 0.36 : 0.16) * starOpacity,
          );
        canvas.drawCircle(
          pos,
          p.radius * (isSelected ? 3.2 : 2.1),
          haloPaint,
        );
      }

      // Core star dot
      final corePaint = Paint()..color = alphaColor(baseColor, starOpacity);
      canvas.drawCircle(pos, isSelected ? p.radius * 1.35 : p.radius, corePaint);

      // Bright specular center
      final specularPaint = Paint()
        ..color = alphaColor(Colors.white, starOpacity * (isSelected ? 0.92 : 0.55));
      canvas.drawCircle(pos, math.max(1.0, p.radius * 0.36), specularPaint);

      if (isSelected) {
        final ringPaint = Paint()
          ..color = theme.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6;
        canvas.drawCircle(pos, p.radius * 2.0, ringPaint);
      }

      // Draw crisp label for front stars, hubs, or selected neighbors
      final showLabel = isSelected ||
          isNeighbor ||
          (p.rotatedZ > 0.35 && (p.star.degree > 0 || projected.length <= 36));
      if (showLabel) {
        final title = p.star.node.title.length > 14
            ? '${p.star.node.title.substring(0, 14)}…'
            : p.star.node.title;
        final textPainter = TextPainter(
          text: TextSpan(
            text: title,
            style: TextStyle(
              color: alphaColor(theme.ink, isSelected ? 1.0 : starOpacity * 0.9),
              fontSize: isSelected ? 12.0 : 10.5,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              shadows: [
                Shadow(
                  color: alphaColor(theme.bg, 0.9),
                  blurRadius: 4,
                ),
              ],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: 140);
        textPainter.paint(
          canvas,
          Offset(p.screenX - textPainter.width * 0.5, p.screenY + p.radius + 4),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _StarPlanetPainter oldDelegate) => true;
}

class _ModeChip extends StatelessWidget {
  final String label;
  final bool selected;
  final AppThemeSpec theme;
  final VoidCallback onTap;

  const _ModeChip({
    required this.label,
    required this.selected,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? alphaColor(theme.accent, 0.2) : theme.surfaceSub,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? theme.accent : theme.hair,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? theme.accent : theme.muted,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _ZoomButton extends StatelessWidget {
  final IconData icon;
  final AppThemeSpec theme;
  final VoidCallback onTap;

  const _ZoomButton({
    required this.icon,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: alphaColor(theme.card, 0.86),
      shape: CircleBorder(side: BorderSide(color: theme.hair)),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(icon, size: 18, color: theme.ink),
        ),
      ),
    );
  }
}

class _StarPreviewCard extends StatelessWidget {
  final NoteCard note;
  final AppThemeSpec theme;
  final VoidCallback onClose;
  final VoidCallback onOpen;

  const _StarPreviewCard({
    required this.note,
    required this.theme,
    required this.onClose,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final folderColor = AppThemes.folderColor(note.folder);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: alphaColor(theme.card, 0.96),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.hair),
        boxShadow: [
          BoxShadow(
            color: alphaColor(Colors.black, 0.35),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: folderColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      note.folder,
                      style: TextStyle(color: theme.muted, fontSize: 11.5),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${note.links.length} 个双链',
                      style: TextStyle(color: theme.muted, fontSize: 11.5),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  note.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: theme.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (note.excerpt.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    note.excerpt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.muted,
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FilledButton(
                onPressed: onOpen,
                style: FilledButton.styleFrom(
                  backgroundColor: theme.accent,
                  foregroundColor:
                      theme.isDark ? const Color(0xFF111111) : Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  '打开笔记',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton(
                onPressed: onClose,
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: Text(
                  '收起',
                  style: TextStyle(color: theme.muted, fontSize: 11.5),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
