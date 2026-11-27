import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../detector.dart';

const startupLime = Color(0xFF2D843C);
const forestInk = Color(0xFF1D3024);

class CameraPreviewCentered extends StatelessWidget {
  const CameraPreviewCentered({super.key, required this.controller});

  final CameraController controller;

  @override
  Widget build(BuildContext context) {
    final previewSize = controller.value.previewSize;
    if (previewSize == null) return CameraPreview(controller);

    final rotatedWidth = previewSize.height;
    final rotatedHeight = previewSize.width;

    // contain deja el frame completo y lo centra con barras arriba/abajo
    // cuando la cámara es horizontal y la pantalla del teléfono vertical.
    return ClipRect(
      child: Center(
        child: FittedBox(
          fit: BoxFit.contain,
          child: SizedBox(
            width: rotatedWidth,
            height: rotatedHeight,
            child: CameraPreview(controller),
          ),
        ),
      ),
    );
  }
}

class DetectionPainter extends CustomPainter {
  DetectionPainter({
    required this.detections,
    required this.sourceSize,
    this.cover = true,
    this.cropLeft,
    this.cropTop,
    this.cropSide,
    this.coordinateSize,
    this.mirrorX = false,
    this.showLabel = true,
  });

  final List<Detection> detections;
  final Size sourceSize;
  final bool cover;
  final int? cropLeft;
  final int? cropTop;
  final int? cropSide;
  final Size? coordinateSize;
  final bool mirrorX;
  final bool showLabel;

  @override
  void paint(Canvas canvas, Size size) {
    final rotatedWidth = sourceSize.width;
    final rotatedHeight = sourceSize.height;
    if (rotatedWidth <= 0 || rotatedHeight <= 0) return;

    // cover = recorta para llenar (cámara); contain = muestra toda la imagen
    // (foto subida) para que la fruta no se vea "demasiado cerca".
    final scale = cover
        ? math.max(size.width / rotatedWidth, size.height / rotatedHeight)
        : math.min(size.width / rotatedWidth, size.height / rotatedHeight);

    final coordinatesWidth = coordinateSize?.width ?? rotatedWidth;
    final coordinatesHeight = coordinateSize?.height ?? rotatedHeight;
    if (coordinatesWidth <= 0 || coordinatesHeight <= 0) return;
    final side =
        cropSide ?? math.min(coordinatesWidth, coordinatesHeight).round();
    final leftCrop = (cropLeft ?? ((coordinatesWidth - side) / 2).round())
        .toDouble();
    final topCrop = (cropTop ?? ((coordinatesHeight - side) / 2).round())
        .toDouble();
    final scaleX = rotatedWidth / coordinatesWidth * scale;
    final scaleY = rotatedHeight / coordinatesHeight * scale;
    final originX = (size.width - rotatedWidth * scale) / 2;
    final originY = (size.height - rotatedHeight * scale) / 2;
    final screen = Offset.zero & size;

    for (final detection in detections) {
      final boxLeft = mirrorX ? 1 - detection.box.right : detection.box.left;
      final boxRight = mirrorX ? 1 - detection.box.left : detection.box.right;
      final rect = Rect.fromLTRB(
        originX + (leftCrop + boxLeft * side) * scaleX,
        originY + (topCrop + detection.box.top * side) * scaleY,
        originX + (leftCrop + boxRight * side) * scaleX,
        originY + (topCrop + detection.box.bottom * side) * scaleY,
      );
      if (!rect.overlaps(screen)) continue;

      final color = _colorFor(detection);

      final fill = Paint()
        ..style = PaintingStyle.fill
        ..color = color.withValues(alpha: 0.12);
      final border = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = color;

      final rounded = RRect.fromRectAndRadius(rect, const Radius.circular(10));
      canvas.drawRRect(rounded, fill);
      canvas.drawRRect(rounded, border);

      if (showLabel) {
        _paintLabel(canvas, rect, detection, color);
      }
    }
  }

  void _paintLabel(Canvas canvas, Rect box, Detection detection, Color color) {
    final text =
        '${detection.labelEs}  ${(detection.confidence * 100).round()}%';
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          color: Colors.black,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(80, box.width));

    const padding = EdgeInsets.symmetric(horizontal: 8, vertical: 4);
    final chipWidth = painter.width + padding.horizontal;
    final chipHeight = painter.height + padding.vertical;

    var chipLeft = box.left;
    var chipTop = box.top - chipHeight - 4;
    if (chipTop < 0) chipTop = box.top + 4;
    chipLeft = chipLeft.clamp(0.0, math.max(0.0, box.right - chipWidth));

    final chipRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(chipLeft, chipTop, chipWidth, chipHeight),
      const Radius.circular(6),
    );
    canvas.drawRRect(chipRect, Paint()..color = color);
    painter.paint(
      canvas,
      Offset(chipLeft + padding.left, chipTop + padding.top),
    );
  }

  Color _colorFor(Detection detection) {
    if (detection.label.endsWith('rotten')) {
      return const Color(0xFFFF6B6B);
    }
    if (detection.label.endsWith('overripe')) {
      return const Color(0xFFFF9F43);
    }
    if (detection.label.endsWith('ripe')) {
      return const Color(0xFFFFC857);
    }
    return startupLime;
  }

  @override
  bool shouldRepaint(DetectionPainter oldDelegate) {
    return oldDelegate.detections != detections ||
        oldDelegate.sourceSize != sourceSize ||
        oldDelegate.cover != cover ||
        oldDelegate.cropLeft != cropLeft ||
        oldDelegate.cropTop != cropTop ||
        oldDelegate.cropSide != cropSide ||
        oldDelegate.coordinateSize != coordinateSize ||
        oldDelegate.mirrorX != mirrorX;
  }
}

class UploadPlaceholder extends StatelessWidget {
  const UploadPlaceholder({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(22, 28, 22, 24),
          decoration: BoxDecoration(
            color: const Color(0xF7FFFFFF),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: startupLime.withValues(alpha: 0.3)),
            boxShadow: [
              BoxShadow(
                color: startupLime.withValues(alpha: 0.12),
                blurRadius: 26,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F4E3),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: startupLime.withValues(alpha: 0.3)),
                ),
                child: const Icon(
                  Icons.add_photo_alternate_rounded,
                  size: 38,
                  color: startupLime,
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Sube una imagen',
                style: TextStyle(
                  color: forestInk,
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Analiza el tipo de fruta y su madurez',
                textAlign: TextAlign.center,
                style: TextStyle(color: const Color(0xFF6D7B72), fontSize: 13),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: FilledButton.icon(
                  onPressed: onTap,
                  style: FilledButton.styleFrom(
                    backgroundColor: startupLime,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Elegir de la galería'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class StartupBrand extends StatelessWidget {
  const StartupBrand({super.key, required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Image.asset(
          'assets/images/frutiscan_mark.png',
          width: compact ? 76 : 88,
          height: compact ? 76 : 88,
        ),
        SizedBox(height: compact ? 9 : 12),
        RichText(
          textAlign: TextAlign.center,
          text: TextSpan(
            style: TextStyle(
              fontSize: compact ? 38 : 44,
              height: 1,
              fontWeight: FontWeight.w900,
              letterSpacing: -1.8,
            ),
            children: const [
              TextSpan(
                text: 'Fruti',
                style: TextStyle(color: Color(0xFF26323B)),
              ),
              TextSpan(
                text: 'Scan',
                style: TextStyle(color: startupLime),
              ),
            ],
          ),
        ),
        const SizedBox(height: 7),
        SizedBox(
          width: double.infinity,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              'Detector inteligente de frutas y madurez',
              style: TextStyle(
                color: const Color(0xFF75818A),
                fontSize: compact ? 11 : 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Container(
          width: 34,
          height: 3,
          decoration: BoxDecoration(
            color: startupLime,
            borderRadius: BorderRadius.circular(4),
            boxShadow: const [
              BoxShadow(color: Color(0x553D8B48), blurRadius: 8),
            ],
          ),
        ),
      ],
    );
  }
}

class LightWavePainter extends CustomPainter {
  const LightWavePainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(const Color(0xFFFBFDF9), BlendMode.src);
    final paint = Paint()..style = PaintingStyle.fill;

    final topPale = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * 0.43, 0)
      ..cubicTo(
        size.width * 0.35,
        size.height * 0.08,
        size.width * 0.16,
        size.height * 0.11,
        0,
        size.height * 0.22,
      )
      ..close();
    paint.color = const Color(0xFFE6F3E0);
    canvas.drawPath(topPale, paint);

    final topGreen = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * 0.29, 0)
      ..cubicTo(
        size.width * 0.23,
        size.height * 0.06,
        size.width * 0.10,
        size.height * 0.08,
        0,
        size.height * 0.15,
      )
      ..close();
    paint.color = const Color(0xFFCFE9C8);
    canvas.drawPath(topGreen, paint);

    final bottomLeft = Path()
      ..moveTo(0, size.height * 0.96)
      ..cubicTo(
        size.width * 0.22,
        size.height * 0.88,
        size.width * 0.39,
        size.height * 0.97,
        size.width * 0.56,
        size.height,
      )
      ..lineTo(0, size.height)
      ..close();
    paint.color = const Color(0xFFD9EFD2);
    canvas.drawPath(bottomLeft, paint);

    final bottomRight = Path()
      ..moveTo(size.width, size.height * 0.82)
      ..lineTo(size.width, size.height)
      ..lineTo(size.width * 0.43, size.height)
      ..cubicTo(
        size.width * 0.68,
        size.height * 0.96,
        size.width * 0.82,
        size.height * 0.89,
        size.width,
        size.height * 0.82,
      )
      ..close();
    paint.color = const Color(0xFFE6F3E0);
    canvas.drawPath(bottomRight, paint);
  }

  @override
  bool shouldRepaint(LightWavePainter oldDelegate) => false;
}

class CameraPlaceholder extends StatelessWidget {
  const CameraPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: startupLime),
          SizedBox(height: 16),
          Text('Iniciando cámara…', style: TextStyle(color: Color(0xFF5F6E63))),
        ],
      ),
    );
  }
}

class PhotoProcessingPlaceholder extends StatelessWidget {
  const PhotoProcessingPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: startupLime),
          SizedBox(height: 16),
          Text(
            'Analizando la foto…',
            style: TextStyle(color: Color(0xFF5F6E63)),
          ),
        ],
      ),
    );
  }
}

class RoundIconButton extends StatelessWidget {
  const RoundIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.94),
      shape: CircleBorder(
        side: BorderSide(color: startupLime.withValues(alpha: 0.32)),
      ),
      child: IconButton(
        icon: Icon(icon, color: forestInk),
        tooltip: tooltip,
        onPressed: onPressed,
      ),
    );
  }
}
