import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

import 'frame_converter.dart';

/// Una detección con su caja normalizada (0..1) dentro del cuadrado analizado.
class Detection {
  const Detection({
    required this.classId,
    required this.label,
    required this.labelEs,
    required this.confidence,
    required this.fruitConfidence,
    required this.stateConfidence,
    required this.box,
  });

  final int classId;

  /// Etiqueta original del modelo (p. ej. `apple-ripe`).
  final String label;

  /// Etiqueta para mostrar en la interfaz (p. ej. `Manzana · madura`).
  final String labelEs;

  final double confidence;
  final double fruitConfidence;
  final double stateConfidence;

  /// `left`, `top`, `width`, `height` normalizados 0..1.
  final Rect box;
}

/// Carga el TFLite exportado con Ultralytics (LiteRT) y decodifica las cajas.
///
/// El modelo devuelve `[1, 4 + clases, anclas]` con coordenadas normalizadas
/// 0..1 y probabilidades por clase. Aquí se aplica umbral, NMS y se mapean las
/// cajas al cuadrado central del frame.
class Detector {
  Detector._({
    required this.interpreter,
    required this.labels,
    required this.labelsEs,
    required this.inputSize,
    required this.inputChannelsFirst,
    required this.outputChannelsFirst,
    required this.confThreshold,
    required this.iouThreshold,
    required this.maxDetections,
    required this._input,
    required this._output,
    required this._outputChannels,
  });

  final Interpreter interpreter;
  final List<String> labels;
  final List<String> labelsEs;
  final int inputSize;
  final bool inputChannelsFirst;
  final bool outputChannelsFirst;
  final double confThreshold;
  final double iouThreshold;
  final int maxDetections;

  final Float32List _input;
  final Float32List _output;
  final int _outputChannels;

  static Future<Detector> load({String assetDir = 'assets/models'}) async {
    final interpreter = await Interpreter.fromAsset(
      '$assetDir/model.tflite',
      options: InterpreterOptions()..threads = 4,
    );
    try {
      final labels = _readLines(
        await rootBundle.loadString('$assetDir/labels.txt'),
      );
      if (labels.isEmpty) {
        throw StateError('El archivo labels.txt no contiene clases.');
      }
      if (interpreter.getInputTensors().length != 1 ||
          interpreter.getOutputTensors().length != 1) {
        throw StateError(
          'El detector requiere un tensor de entrada y uno de salida.',
        );
      }

      List<String> labelsEs;
      try {
        labelsEs = _readLines(
          await rootBundle.loadString('$assetDir/labels_es.txt'),
        );
        if (labelsEs.length != labels.length) {
          labelsEs = labels;
        }
      } catch (_) {
        labelsEs = labels;
      }

      int? declaredInputSize;
      var confThreshold = 0.25;
      var iouThreshold = 0.45;
      var maxDetections = 20;
      Map<String, dynamic>? preprocessing;
      String? rawPreprocess;
      try {
        rawPreprocess = await rootBundle.loadString(
          '$assetDir/preprocess.json',
        );
      } on FlutterError {
        // preprocess.json es opcional; se usan los valores por defecto.
      }

      if (rawPreprocess != null) {
        final decoded = jsonDecode(rawPreprocess);
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException(
            'preprocess.json debe contener un objeto JSON.',
          );
        }
        final json = decoded;
        preprocessing = json;
        declaredInputSize = (json['image_size'] as num?)?.toInt();
        confThreshold =
            (json['conf_threshold'] as num?)?.toDouble() ?? confThreshold;
        iouThreshold =
            (json['iou_threshold'] as num?)?.toDouble() ?? iouThreshold;
        maxDetections =
            (json['max_detections'] as num?)?.toInt() ?? maxDetections;
        final metadataLabels = json['classes'];
        if (json.containsKey('classes')) {
          if (metadataLabels is! List ||
              metadataLabels.map((value) => value.toString()).join('\n') !=
                  labels.join('\n')) {
            throw StateError(
              'Las clases de preprocess.json no coinciden con labels.txt.',
            );
          }
        }
        final crop = json['crop'];
        if (crop != null && crop != 'center_square') {
          throw StateError('El modelo requiere un recorte center_square.');
        }
        final colorOrder = json['color_order'];
        if (colorOrder != null && colorOrder != 'RGB') {
          throw StateError('El modelo debe recibir canales RGB.');
        }
        final scale = (json['scale'] as num?)?.toDouble();
        if (scale != null &&
            (!scale.isFinite || (scale - 1 / 255).abs() > 1e-6)) {
          throw StateError(
            'El modelo debe normalizar los canales con escala 1/255.',
          );
        }
      }

      if (!confThreshold.isFinite || confThreshold < 0 || confThreshold > 1) {
        throw StateError('conf_threshold debe estar entre 0 y 1.');
      }
      if (!iouThreshold.isFinite || iouThreshold < 0 || iouThreshold > 1) {
        throw StateError('iou_threshold debe estar entre 0 y 1.');
      }
      if (maxDetections <= 0) {
        throw StateError('max_detections debe ser mayor que cero.');
      }

      final inputTensor = interpreter.getInputTensor(0);
      final inputShape = inputTensor.shape;
      if (inputTensor.type != TensorType.float32) {
        throw StateError(
          'El modelo debe exportarse en float32 (entrada ${inputTensor.type}).',
        );
      }
      if (inputShape.length != 4 || inputShape[0] != 1) {
        throw StateError(
          'Se esperaba una entrada de lote 1 [1, 3, alto, ancho] y llegó $inputShape.',
        );
      }

      final channelsFirst = inputShape[1] == 3;
      final channelsLast = inputShape[3] == 3;
      if (!channelsFirst && !channelsLast) {
        throw StateError('No se reconoce el formato de entrada $inputShape.');
      }
      final inputHeight = channelsFirst ? inputShape[2] : inputShape[1];
      final inputWidth = channelsFirst ? inputShape[3] : inputShape[2];
      if (inputHeight <= 0 || inputHeight != inputWidth) {
        throw StateError(
          'La entrada del modelo debe ser cuadrada y válida: $inputShape.',
        );
      }
      if (declaredInputSize != null && declaredInputSize != inputHeight) {
        throw StateError(
          'preprocess.json declara tamaño $declaredInputSize, pero el modelo usa $inputHeight.',
        );
      }
      final inputLayout = channelsFirst ? 'NCHW' : 'NHWC';
      final declaredInputLayout = preprocessing?['input_layout'];
      if (declaredInputLayout != null && declaredInputLayout != inputLayout) {
        throw StateError(
          'preprocess.json declara entrada $declaredInputLayout, pero el modelo usa $inputLayout.',
        );
      }

      final outputTensor = interpreter.getOutputTensor(0);
      final outputShape = outputTensor.shape;
      if (outputTensor.type != TensorType.float32) {
        throw StateError(
          'El modelo debe exportarse en float32 (salida ${outputTensor.type}).',
        );
      }
      if (outputShape.length != 3 || outputShape[0] != 1) {
        throw StateError(
          'Se esperaba una salida de lote 1 [1, canales, anclas] y llegó $outputShape.',
        );
      }

      final classCount = labels.length;
      final expectedChannels = 4 + classCount;
      final isChannelsFirst = outputShape[1] == expectedChannels;
      final anchors = isChannelsFirst ? outputShape[2] : outputShape[1];
      if ((!isChannelsFirst && outputShape[2] != expectedChannels) ||
          anchors <= 0) {
        throw StateError(
          'Salida inesperada $outputShape para $classCount clases. '
          'Se esperaba [1, $expectedChannels, anclas] o [1, anclas, $expectedChannels].',
        );
      }
      final outputLayout = isChannelsFirst ? 'NCHW' : 'NHWC';
      final declaredOutputLayout = preprocessing?['output_layout'];
      if (declaredOutputLayout != null &&
          declaredOutputLayout != outputLayout) {
        throw StateError(
          'preprocess.json declara salida $declaredOutputLayout, pero el modelo usa $outputLayout.',
        );
      }

      final outputCount = outputShape.reduce((a, b) => a * b);
      final input = Float32List(inputShape.reduce((a, b) => a * b));
      final output = Float32List(outputCount);

      return Detector._(
        interpreter: interpreter,
        labels: labels,
        labelsEs: labelsEs,
        inputSize: inputHeight,
        inputChannelsFirst: channelsFirst,
        outputChannelsFirst: isChannelsFirst,
        confThreshold: confThreshold,
        iouThreshold: iouThreshold,
        maxDetections: maxDetections,
        input: input,
        output: output,
        outputChannels: expectedChannels,
      );
    } catch (_) {
      interpreter.close();
      rethrow;
    }
  }

  static List<String> _readLines(String raw) => raw
      .replaceFirst('\uFEFF', '')
      .split(RegExp(r'\r?\n'))
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();

  /// Ejecuta el detector sobre un frame ya preprocesado.
  List<Detection> detect(PreprocessedFrame frame) {
    if (frame.rgb.length != inputSize * inputSize * 3) {
      throw ArgumentError('El frame no coincide con el tamaño de entrada.');
    }

    final pixels = inputSize * inputSize;
    final rgb = frame.rgb;

    if (inputChannelsFirst) {
      for (var i = 0; i < pixels; i++) {
        final base = i * 3;
        _input[i] = rgb[base] / 255.0;
        _input[pixels + i] = rgb[base + 1] / 255.0;
        _input[2 * pixels + i] = rgb[base + 2] / 255.0;
      }
    } else {
      for (var i = 0; i < pixels; i++) {
        final base = i * 3;
        _input[base] = rgb[base] / 255.0;
        _input[base + 1] = rgb[base + 1] / 255.0;
        _input[base + 2] = rgb[base + 2] / 255.0;
      }
    }

    interpreter.run(_input.buffer.asUint8List(), _output.buffer);

    final anchors = _output.length ~/ _outputChannels;
    final candidates = <_Candidate>[];

    for (var anchor = 0; anchor < anchors; anchor++) {
      var bestScore = -1.0;
      var bestClass = -1;
      for (var classId = 0; classId < labels.length; classId++) {
        final score = _valueAt(anchor, 4 + classId, anchors);
        if (score > bestScore) {
          bestScore = score;
          bestClass = classId;
        }
      }
      if (bestClass < 0 || !bestScore.isFinite || bestScore < confThreshold) {
        continue;
      }

      final cx = _valueAt(anchor, 0, anchors) * inputSize;
      final cy = _valueAt(anchor, 1, anchors) * inputSize;
      final width = _valueAt(anchor, 2, anchors) * inputSize;
      final height = _valueAt(anchor, 3, anchors) * inputSize;
      if (![cx, cy, width, height].every((value) => value.isFinite) ||
          width <= 0 ||
          height <= 0) {
        continue;
      }

      // Agrupa fruta y estado por etiqueta, sin depender del orden de clases.
      final selectedLabel = labels[bestClass];
      final selectedSeparator = selectedLabel.lastIndexOf('-');
      final fruitName = selectedSeparator > 0
          ? selectedLabel.substring(0, selectedSeparator)
          : selectedLabel;
      final stateName = selectedSeparator > 0
          ? selectedLabel.substring(selectedSeparator + 1)
          : selectedLabel;
      var fruitConfidence = 0.0;
      var stateConfidence = 0.0;
      for (var c = 0; c < labels.length; c++) {
        final s = _valueAt(anchor, 4 + c, anchors);
        final label = labels[c];
        final separator = label.lastIndexOf('-');
        final fruit = separator > 0 ? label.substring(0, separator) : label;
        final state = separator > 0 ? label.substring(separator + 1) : label;
        if (fruit == fruitName) fruitConfidence += s;
        if (state == stateName) stateConfidence += s;
      }
      fruitConfidence = fruitConfidence.clamp(0.0, 1.0);
      stateConfidence = stateConfidence.clamp(0.0, 1.0);

      candidates.add(
        _Candidate(
          x1: cx - width / 2,
          y1: cy - height / 2,
          x2: cx + width / 2,
          y2: cy + height / 2,
          score: bestScore,
          classId: bestClass,
          fruitConfidence: fruitConfidence,
          stateConfidence: stateConfidence,
        ),
      );
    }

    if (candidates.isEmpty) return const [];

    candidates.sort((a, b) => b.score.compareTo(a.score));

    final kept = <_Candidate>[];
    for (final candidate in candidates) {
      var keep = true;
      for (final previous in kept) {
        if (candidate.classId == previous.classId &&
            _iou(candidate, previous) > iouThreshold) {
          keep = false;
          break;
        }
      }
      if (keep) {
        kept.add(candidate);
        if (kept.length >= maxDetections) break;
      }
    }

    final detections = <Detection>[];
    for (final candidate in kept) {
      final left = (candidate.x1 / inputSize).clamp(0.0, 1.0);
      final top = (candidate.y1 / inputSize).clamp(0.0, 1.0);
      final right = (candidate.x2 / inputSize).clamp(0.0, 1.0);
      final bottom = (candidate.y2 / inputSize).clamp(0.0, 1.0);
      if (right - left < 0.01 || bottom - top < 0.01) continue;

      detections.add(
        Detection(
          classId: candidate.classId,
          label: labels[candidate.classId],
          labelEs: candidate.classId < labelsEs.length
              ? labelsEs[candidate.classId]
              : labels[candidate.classId],
          confidence: candidate.score.clamp(0.0, 1.0),
          fruitConfidence: candidate.fruitConfidence,
          stateConfidence: candidate.stateConfidence,
          box: Rect.fromLTRB(left, top, right, bottom),
        ),
      );
    }

    return detections;
  }

  double _valueAt(int anchor, int channel, int anchors) {
    if (outputChannelsFirst) {
      return _output[channel * anchors + anchor];
    }
    return _output[anchor * _outputChannels + channel];
  }

  static double _iou(_Candidate a, _Candidate b) {
    final left = math.max(a.x1, b.x1);
    final top = math.max(a.y1, b.y1);
    final right = math.min(a.x2, b.x2);
    final bottom = math.min(a.y2, b.y2);
    final intersection =
        math.max(0.0, right - left) * math.max(0.0, bottom - top);
    if (intersection <= 0) return 0;
    final areaA = (a.x2 - a.x1) * (a.y2 - a.y1);
    final areaB = (b.x2 - b.x1) * (b.y2 - b.y1);
    final union = areaA + areaB - intersection;
    return union <= 0 ? 0 : intersection / union;
  }

  void dispose() => interpreter.close();
}

class _Candidate {
  const _Candidate({
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    required this.score,
    required this.classId,
    required this.fruitConfidence,
    required this.stateConfidence,
  });

  final double x1;
  final double y1;
  final double x2;
  final double y2;
  final double score;
  final int classId;
  final double fruitConfidence;
  final double stateConfidence;
}
