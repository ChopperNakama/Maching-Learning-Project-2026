import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../detector.dart';
import 'camera_widgets.dart';

class DetectionPanel extends StatelessWidget {
  const DetectionPanel({
    super.key,
    required this.detections,
    required this.loading,
    this.photoMode = false,
  });

  final List<Detection> detections;
  final bool loading;
  final bool photoMode;

  @override
  Widget build(BuildContext context) {
    final sorted = [...detections]
      ..sort((a, b) => b.confidence.compareTo(a.confidence));
    // En vivo mostramos solo la detección con mayor confianza: cada fila
    // dibuja 2 barras (tipo de fruta y estado), así que siempre son 2.
    final visible = sorted.take(1).toList();

    if (photoMode && !loading && visible.isNotEmpty) {
      return PhotoResultCard(detection: visible.first);
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: startupLime.withValues(alpha: 0.28)),
            boxShadow: [
              BoxShadow(
                color: startupLime.withValues(alpha: 0.10),
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      loading
                          ? (photoMode ? 'ANALIZANDO FOTO' : 'CARGANDO MODELO')
                          : (photoMode
                                ? 'RESULTADO DE LA FOTO'
                                : 'DETECCIÓN EN VIVO'),
                      style: const TextStyle(
                        color: Color(0xFF68766E),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.4,
                      ),
                    ),
                    const Spacer(),
                    if (!photoMode && !loading && detections.isNotEmpty)
                      Text(
                        '${detections.length} ${detections.length == 1 ? 'objeto' : 'objetos'}',
                        style: const TextStyle(
                          color: startupLime,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (visible.isEmpty)
                  Text(
                    loading
                        ? (photoMode
                              ? 'Analizando la imagen…'
                              : 'Preparando el detector…')
                        : (photoMode
                              ? 'Sin detecciones: centra la fruta en la foto.'
                              : 'Apunta la cámara a una fruta. El cuadrado central es lo que analiza el modelo.'),
                    style: const TextStyle(
                      color: Color(0xFF5F6E63),
                      fontSize: 14,
                    ),
                  )
                else
                  for (final detection in visible)
                    DetectionRow(
                      detection: detection,
                      isTop: detection == visible.first,
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PhotoResultCard extends StatelessWidget {
  const PhotoResultCard({super.key, required this.detection});

  final Detection detection;

  Color get _accent {
    if (detection.label.endsWith('rotten')) return const Color(0xFFFF6B6B);
    if (detection.label.endsWith('overripe')) return const Color(0xFFFF9F43);
    if (detection.label.endsWith('ripe')) return const Color(0xFFFFC857);
    return startupLime;
  }

  @override
  Widget build(BuildContext context) {
    final fruitPercent = (detection.fruitConfidence * 100)
        .clamp(0, 100)
        .toDouble();
    final statePercent = (detection.stateConfidence * 100)
        .clamp(0, 100)
        .toDouble();
    final parts = detection.labelEs.split(' · ');
    final fruit = parts.isNotEmpty ? parts.first : detection.label;
    final state = parts.length > 1 ? parts.last : '';

    return ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                const Color(0xFFF8FCF6),
                const Color(0xFFF0F8EC),
                const Color(0xFFFFFFFF),
              ],
            ),
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: _accent.withValues(alpha: 0.32)),
            boxShadow: [
              BoxShadow(
                color: _accent.withValues(alpha: 0.14),
                blurRadius: 26,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: _accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      Icons.auto_awesome_rounded,
                      color: _accent,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 11),
                  const Expanded(
                    child: Text(
                      'RESULTADO DE LA FOTO',
                      style: TextStyle(
                        color: Color(0xFF68766E),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: Text(
                  detection.labelEs,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: forestInk,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: PhotoScoreTile(
                      title: 'TIPO DE FRUTA',
                      value: fruit,
                      percent: fruitPercent,
                      icon: Icons.eco_rounded,
                      color: startupLime,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: PhotoScoreTile(
                      title: 'ESTADO',
                      value: state,
                      percent: statePercent,
                      icon: Icons.spa_rounded,
                      color: _accent,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PhotoScoreTile extends StatelessWidget {
  const PhotoScoreTile({
    super.key,
    required this.title,
    required this.value,
    required this.percent,
    required this.icon,
    required this.color,
  });

  final String title;
  final String value;
  final double percent;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 11),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF7EB),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: startupLime.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 15),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF758179),
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.7,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: forestInk,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: LinearProgressIndicator(
              value: percent / 100,
              minHeight: 5,
              backgroundColor: const Color(0xFFDCE9D7),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
          const SizedBox(height: 7),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              '${percent.toStringAsFixed(1)}%',
              style: TextStyle(
                color: color,
                fontSize: 13,
                fontWeight: FontWeight.w800,
                fontFeatures: const [ui.FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MiniBar extends StatelessWidget {
  const MiniBar({
    super.key,
    required this.label,
    required this.value,
    required this.percent,
    required this.color,
  });

  final String label;
  final String value;
  final double percent;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              label,
              style: const TextStyle(color: Color(0xFF758179), fontSize: 11),
            ),
            const Spacer(),
            Text(
              '$value  ${percent.toStringAsFixed(1)}%',
              style: const TextStyle(
                color: forestInk,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: percent / 100,
            minHeight: 6,
            backgroundColor: const Color(0xFFDCE9D7),
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}

class DetectionRow extends StatelessWidget {
  const DetectionRow({
    super.key,
    required this.detection,
    required this.isTop,
    this.showConfidence = true,
  });

  final Detection detection;
  final bool isTop;
  final bool showConfidence;

  Color get _color {
    if (detection.label.endsWith('rotten')) return const Color(0xFFFF6B6B);
    if (detection.label.endsWith('overripe')) return const Color(0xFFFF9F43);
    if (detection.label.endsWith('ripe')) return const Color(0xFFFFC857);
    return startupLime;
  }

  @override
  Widget build(BuildContext context) {
    final percent = (detection.confidence * 100).clamp(0, 100).toDouble();
    final fruitPercent = (detection.fruitConfidence * 100)
        .clamp(0, 100)
        .toDouble();
    final statePercent = (detection.stateConfidence * 100)
        .clamp(0, 100)
        .toDouble();
    final parts = detection.labelEs.split(' · ');
    final fruit = parts.isNotEmpty ? parts.first : detection.label;
    final state = parts.length > 1 ? parts.last : '';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  detection.labelEs,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: forestInk,
                    fontSize: isTop ? 17 : 13,
                    fontWeight: isTop ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (showConfidence)
                Text(
                  '${percent.toStringAsFixed(1)}%',
                  style: TextStyle(
                    color: isTop ? _color : const Color(0xFF758179),
                    fontSize: isTop ? 15 : 12,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          MiniBar(
            label: 'Tipo de fruta',
            value: fruit,
            percent: fruitPercent,
            color: _color,
          ),
          const SizedBox(height: 6),
          MiniBar(
            label: 'Estado',
            value: state,
            percent: statePercent,
            color: _color,
          ),
        ],
      ),
    );
  }
}

class ErrorOverlay extends StatelessWidget {
  const ErrorOverlay({super.key, required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFFBFDF9),
      padding: const EdgeInsets.all(24),
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.videocam_off_outlined,
                size: 56,
                color: startupLime,
              ),
              const SizedBox(height: 16),
              const Text(
                'Algo salió mal',
                style: TextStyle(
                  color: forestInk,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              SelectableText(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFF5F6E63),
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
