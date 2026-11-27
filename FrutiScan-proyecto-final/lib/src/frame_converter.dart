import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:image/image.dart' as img;

/// Resultado de convertir un frame de cámara al tensor de entrada del modelo.
///
/// El detector YOLO se entrenó con imágenes cuadradas, así que tomamos el
/// cuadrado central del frame (ya rotado) y lo escalamos al tamaño de entrada.
/// Las cajas que devuelve el modelo quedan normalizadas 0..1 dentro de ese
/// cuadrado, lo que permite dibujarlas sobre el preview sin más conversiones.
class PreprocessedFrame {
  const PreprocessedFrame({
    required this.rgb,
    required this.size,
    required this.rotation,
    required this.mirror,
    required this.rotatedWidth,
    required this.rotatedHeight,
    required this.squareSide,
    required this.squareLeft,
    required this.squareTop,
  });

  /// Píxeles RGB24 de `size * size`.
  final Uint8List rgb;
  final int size;
  final int rotation;
  final bool mirror;

  /// Dimensiones del frame después de rotarlo (orientación del preview).
  final int rotatedWidth;
  final int rotatedHeight;

  /// Cuadrado central analizado, en coordenadas del frame rotado.
  final int squareSide;
  final int squareLeft;
  final int squareTop;
}

/// Convierte YUV420 (Android) o BGRA8888 (iOS) a RGB cuadrado.
class FrameConverter {
  const FrameConverter._();

  static PreprocessedFrame toModelInput(
    CameraImage image,
    int targetSize, {
    int rotation = 0,
    bool mirror = false,
  }) {
    if (targetSize <= 0) {
      throw ArgumentError.value(targetSize, 'targetSize', 'Debe ser positivo.');
    }
    if (image.width <= 0 || image.height <= 0) {
      throw ArgumentError('La imagen de cámara no tiene dimensiones válidas.');
    }
    if (![0, 90, 180, 270].contains(rotation)) {
      throw ArgumentError.value(
        rotation,
        'rotation',
        'Debe ser 0, 90, 180 o 270 grados.',
      );
    }

    final quarterTurn = rotation == 90 || rotation == 270;
    final rotatedWidth = quarterTurn ? image.height : image.width;
    final rotatedHeight = quarterTurn ? image.width : image.height;
    final side = math.min(rotatedWidth, rotatedHeight);
    final squareLeft = (rotatedWidth - side) ~/ 2;
    final squareTop = (rotatedHeight - side) ~/ 2;
    final scale = side / targetSize;

    final rgb = Uint8List(targetSize * targetSize * 3)
      ..fillRange(0, targetSize * targetSize * 3, 114);

    // Para cada columna/fila del cuadrado de salida, su coordenada en el frame
    // rotado. Dependiendo de la rotación, x/y del sensor salen de una o de otra.
    final xByColumn = Int32List(targetSize);
    final yByRow = Int32List(targetSize);
    final xByRow = Int32List(targetSize);
    final yByColumn = Int32List(targetSize);

    for (var i = 0; i < targetSize; i++) {
      final rotatedX = (squareLeft + (i + 0.5) * scale).floor();
      final rotatedY = (squareTop + (i + 0.5) * scale).floor();
      final x = rotatedX.clamp(0, rotatedWidth - 1);
      final y = rotatedY.clamp(0, rotatedHeight - 1);

      switch (rotation) {
        case 90:
          xByRow[i] = y; // sx = ry
          yByColumn[i] = (rotatedHeight - 1 - x).clamp(0, rotatedHeight - 1);
        case 180:
          xByColumn[i] = (rotatedWidth - 1 - x).clamp(0, rotatedWidth - 1);
          yByRow[i] = (rotatedHeight - 1 - y).clamp(0, rotatedHeight - 1);
        case 270:
          xByRow[i] = (rotatedWidth - 1 - y).clamp(0, rotatedWidth - 1);
          yByColumn[i] = x;
        default:
          xByColumn[i] = x;
          yByRow[i] = y;
      }
    }

    switch (image.format.group) {
      case ImageFormatGroup.bgra8888:
        if (image.planes.isEmpty) {
          throw StateError('El frame BGRA no contiene ningún plano.');
        }
        _fromBgra(
          image: image,
          output: rgb,
          targetSize: targetSize,
          rotation: rotation,
          mirror: mirror,
          xByColumn: xByColumn,
          yByRow: yByRow,
          xByRow: xByRow,
          yByColumn: yByColumn,
        );
      case ImageFormatGroup.yuv420:
        if (image.planes.length < 3) {
          throw StateError('El frame YUV420 debe contener tres planos.');
        }
        _fromYuv420(
          image: image,
          output: rgb,
          targetSize: targetSize,
          rotation: rotation,
          mirror: mirror,
          xByColumn: xByColumn,
          yByRow: yByRow,
          xByRow: xByRow,
          yByColumn: yByColumn,
        );
      default:
        throw UnsupportedError(
          'Formato de cámara no soportado: ${image.format.group}',
        );
    }

    return PreprocessedFrame(
      rgb: rgb,
      size: targetSize,
      rotation: rotation,
      mirror: mirror,
      rotatedWidth: rotatedWidth,
      rotatedHeight: rotatedHeight,
      squareSide: side,
      squareLeft: squareLeft,
      squareTop: squareTop,
    );
  }

  static void _fromYuv420({
    required CameraImage image,
    required Uint8List output,
    required int targetSize,
    required int rotation,
    required bool mirror,
    required Int32List xByColumn,
    required Int32List yByRow,
    required Int32List xByRow,
    required Int32List yByColumn,
  }) {
    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];
    final yRowStride = yPlane.bytesPerRow;
    final yPixelStride = yPlane.bytesPerPixel ?? 1;
    final uRowStride = uPlane.bytesPerRow;
    final uPixelStride = uPlane.bytesPerPixel ?? 1;
    final vRowStride = vPlane.bytesPerRow;
    final vPixelStride = vPlane.bytesPerPixel ?? 1;
    final maxYIndex = yPlane.bytes.length - 1;
    final maxUIndex = uPlane.bytes.length - 1;
    final maxVIndex = vPlane.bytes.length - 1;
    final quarterTurn = rotation == 90 || rotation == 270;

    var index = 0;
    for (var row = 0; row < targetSize; row++) {
      for (var column = 0; column < targetSize; column++) {
        // El espejo de la cámara frontal se aplica en el frame ya rotado, así
        // que basta con recorrer las columnas en orden inverso.
        final sourceColumn = mirror ? targetSize - 1 - column : column;
        final sx = quarterTurn ? xByRow[row] : xByColumn[sourceColumn];
        final sy = quarterTurn ? yByColumn[sourceColumn] : yByRow[row];
        if (sx < 0 || sy < 0 || sx >= image.width || sy >= image.height) {
          index += 3;
          continue;
        }

        final yIndex = sy * yRowStride + sx * yPixelStride;
        final uIndex = (sy >> 1) * uRowStride + (sx >> 1) * uPixelStride;
        final vIndex = (sy >> 1) * vRowStride + (sx >> 1) * vPixelStride;
        if (yIndex < 0 ||
            yIndex > maxYIndex ||
            uIndex < 0 ||
            uIndex > maxUIndex ||
            vIndex < 0 ||
            vIndex > maxVIndex) {
          index += 3;
          continue;
        }

        final yValue = yPlane.bytes[yIndex];
        final u = uPlane.bytes[uIndex] - 128;
        final v = vPlane.bytes[vIndex] - 128;

        output[index++] = (yValue + 1.402 * v).clamp(0, 255).toInt();
        output[index++] = (yValue - 0.344136 * u - 0.714136 * v)
            .clamp(0, 255)
            .toInt();
        output[index++] = (yValue + 1.772 * u).clamp(0, 255).toInt();
      }
    }
  }

  static void _fromBgra({
    required CameraImage image,
    required Uint8List output,
    required int targetSize,
    required int rotation,
    required bool mirror,
    required Int32List xByColumn,
    required Int32List yByRow,
    required Int32List xByRow,
    required Int32List yByColumn,
  }) {
    final plane = image.planes.first;
    final bytes = plane.bytes;
    final rowStride = plane.bytesPerRow;
    final maxOffset = bytes.length - 4;
    final quarterTurn = rotation == 90 || rotation == 270;

    var index = 0;
    for (var row = 0; row < targetSize; row++) {
      for (var column = 0; column < targetSize; column++) {
        final sourceColumn = mirror ? targetSize - 1 - column : column;
        final sx = quarterTurn ? xByRow[row] : xByColumn[sourceColumn];
        final sy = quarterTurn ? yByColumn[sourceColumn] : yByRow[row];
        if (sx < 0 || sy < 0 || sx >= image.width || sy >= image.height) {
          index += 3;
          continue;
        }

        final offset = sy * rowStride + sx * 4;
        if (offset < 0 || offset > maxOffset) {
          index += 3;
          continue;
        }

        output[index++] = bytes[offset + 2]; // R
        output[index++] = bytes[offset + 1]; // G
        output[index++] = bytes[offset]; // B
      }
    }
  }

  /// Convierte una imagen estática (ya decodificada) al mismo formato de
  /// entrada que usa el detector, tomando el cuadrado central.
  static PreprocessedFrame fromImage(
    img.Image source,
    int targetSize, {
    int? cropLeft,
    int? cropTop,
    int? cropSide,
  }) {
    if (targetSize <= 0) {
      throw ArgumentError.value(targetSize, 'targetSize', 'Debe ser positivo.');
    }
    if (source.width <= 0 || source.height <= 0) {
      throw ArgumentError('La imagen no tiene dimensiones válidas.');
    }
    final side = cropSide ?? math.min(source.width, source.height);
    if (side <= 0 || side > source.width || side > source.height) {
      throw ArgumentError.value(
        side,
        'cropSide',
        'El recorte debe caber dentro de la imagen y ser positivo.',
      );
    }
    final left = (cropLeft ?? (source.width - side) ~/ 2).clamp(
      0,
      source.width - side,
    );
    final top = (cropTop ?? (source.height - side) ~/ 2).clamp(
      0,
      source.height - side,
    );

    final cropped = img.copyCrop(
      source,
      x: left,
      y: top,
      width: side,
      height: side,
    );
    final resized = img.copyResize(
      cropped,
      width: targetSize,
      height: targetSize,
      interpolation: img.Interpolation.linear,
    );

    final rgb = Uint8List(targetSize * targetSize * 3);
    var index = 0;
    for (var y = 0; y < targetSize; y++) {
      for (var x = 0; x < targetSize; x++) {
        final pixel = resized.getPixel(x, y);
        rgb[index++] = pixel.r.toInt().clamp(0, 255);
        rgb[index++] = pixel.g.toInt().clamp(0, 255);
        rgb[index++] = pixel.b.toInt().clamp(0, 255);
      }
    }

    return PreprocessedFrame(
      rgb: rgb,
      size: targetSize,
      rotation: 0,
      mirror: false,
      rotatedWidth: targetSize,
      rotatedHeight: targetSize,
      squareSide: side,
      squareLeft: left,
      squareTop: top,
    );
  }
}
