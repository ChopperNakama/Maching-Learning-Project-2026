import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import 'detector.dart';
import 'frame_converter.dart';
import 'widgets/camera_widgets.dart';
import 'widgets/result_widgets.dart';

/// Pantalla principal: cámara en vivo + detección de frutas en el dispositivo.
class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  Detector? _detector;
  CameraLensDirection _lens = CameraLensDirection.back;
  List<Detection> _detections = const [];
  String? _error;
  bool _busy = false;
  bool _startingCamera = false;
  bool _resumeCameraAfterForeground = false;
  int _cameraEpoch = 0;
  Future<void>? _cameraRelease;
  Future<Detector>? _detectorFuture;
  final Stopwatch _inferenceClock = Stopwatch()..start();
  Duration _lastInference = Duration.zero;

  Uint8List? _photoBytes;
  Size? _photoSize;
  bool _pickingImage = false;
  bool _processingPhoto = false;
  bool _cameraInferenceFailed = false;
  bool? _liveMode;
  int? _cropLeft;
  int? _cropTop;
  int? _cropSide;
  Size? _liveFrameSize;
  int? _liveCropLeft;
  int? _liveCropTop;
  int? _liveCropSide;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_resumeCameraAfterForeground && _liveMode == true) {
        unawaited(_resumeLiveCamera());
      }
      return;
    }

    final controller = _controller;
    final wasLive = _liveMode == true;
    if (wasLive) _cameraEpoch++;
    _resumeCameraAfterForeground = wasLive;
    _controller = null;
    if (controller != null) {
      _cameraRelease = _releaseCamera(controller);
      unawaited(_cameraRelease);
    }
  }

  Future<void> _resumeLiveCamera() async {
    while (_startingCamera && mounted) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final release = _cameraRelease;
    if (release != null) {
      await release;
      if (identical(_cameraRelease, release)) _cameraRelease = null;
    }
    if (!mounted || !_resumeCameraAfterForeground || _liveMode != true) return;
    _resumeCameraAfterForeground = false;
    try {
      await _startCamera(_lens);
    } catch (error) {
      if (mounted) setState(() => _error = _describe(error));
    }
  }

  Future<void> _releaseCamera(CameraController controller) async {
    try {
      await controller.stopImageStream();
    } catch (_) {
      // The stream may already have stopped.
    }
    try {
      await controller.dispose();
    } catch (_) {
      // The platform may have released the camera during a lifecycle change.
    }
  }

  Future<void> _init() async {
    if (_detector != null) return;
    final future = _detectorFuture ??= Detector.load();
    try {
      final detector = await future;
      if (!mounted) {
        detector.dispose();
        return;
      }
      if (_detector != null) return;
      setState(() {
        _detector = detector;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = _describe(error));
    } finally {
      if (identical(_detectorFuture, future)) _detectorFuture = null;
    }
  }

  Future<void> _chooseLive() async {
    if (_startingCamera) {
      setState(() {
        _liveMode = true;
        _error = null;
      });
      while (_startingCamera && mounted) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!mounted || _liveMode != true || _controller != null) return;
    }
    if (!mounted) return;
    setState(() {
      _liveMode = true;
      _error = null;
    });
    await _init();
    if (_detector == null || !mounted || _liveMode != true) return;
    try {
      await _startCamera(_lens);
    } catch (error) {
      if (mounted) setState(() => _error = _describe(error));
    }
  }

  Future<void> _chooseUpload() async {
    if (_liveMode != null) return;
    await _init();
    if (_detector == null || !mounted || _liveMode != null) return;
    final bytes = await _pickImageBytes();
    if (bytes == null || !mounted || _liveMode != null) return;
    setState(() {
      _liveMode = false;
      _error = null;
    });
    await _processImageBytes(bytes);
  }

  Future<void> _backToChoice() async {
    _cameraEpoch++;
    _resumeCameraAfterForeground = false;
    final controller = _controller;
    if (mounted) setState(() => _controller = null);
    if (controller != null) await _releaseCamera(controller);
    if (!mounted) return;
    setState(() {
      _controller = null;
      _liveMode = null;
      _photoBytes = null;
      _photoSize = null;
      _processingPhoto = false;
      _cropLeft = null;
      _cropTop = null;
      _cropSide = null;
      _detections = const [];
      _error = null;
    });
  }

  String _describe(Object error) {
    if (error is CameraException) {
      switch (error.code) {
        case 'CameraAccessDenied':
        case 'CameraAccessDeniedWithoutPrompt':
          return 'No hay permiso para usar la cámara. Actívalo en los ajustes del dispositivo.';
        case 'CameraAccessRestricted':
          return 'El dispositivo restringe el acceso a la cámara.';
      }
    }
    final message = error.toString();
    if (message.contains('model.tflite')) {
      return 'No se encontró el modelo en la app.\n\n'
          'Exporta el modelo entrenado y copia los archivos:\n\n'
          'make export\n\n'
          'Deben existir en mobile/assets/models/:\n'
          'model.tflite, labels.txt, labels_es.txt y preprocess.json';
    }
    return message;
  }

  Future<void> _retry() async {
    if (mounted) setState(() => _error = null);
    if (_liveMode == true) {
      await _init();
      if (_detector == null || !mounted) return;
      try {
        await _startCamera(_lens);
      } catch (error) {
        if (mounted) setState(() => _error = _describe(error));
      }
      return;
    }
    await _init();
    final bytes = _photoBytes;
    if (_liveMode == false && _detector != null) {
      if (bytes != null) {
        await _processImageBytes(bytes);
      } else {
        await _pickPhoto();
      }
    }
  }

  Future<void> _startCamera(CameraLensDirection lens) async {
    if (_startingCamera || _liveMode != true) return;
    _startingCamera = true;
    final epoch = ++_cameraEpoch;
    final previous = _controller;
    CameraController? nextController;
    try {
      if (previous != null) {
        if (mounted) setState(() => _controller = null);
        try {
          await previous.stopImageStream();
        } catch (_) {
          // Puede que el stream aún no se haya iniciado.
        }
        await previous.dispose();
      }
      final release = _cameraRelease;
      if (release != null) await release;
      if (!mounted || epoch != _cameraEpoch || _liveMode != true) return;

      final cameras = await availableCameras();
      if (!mounted || epoch != _cameraEpoch || _liveMode != true) return;
      if (cameras.isEmpty) {
        throw StateError('No se encontró ninguna cámara disponible.');
      }

      final description = cameras.firstWhere(
        (camera) => camera.lensDirection == lens,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        description,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: defaultTargetPlatform == TargetPlatform.iOS
            ? ImageFormatGroup.bgra8888
            : ImageFormatGroup.yuv420,
      );
      nextController = controller;

      await controller.initialize();
      await controller.startImageStream(
        (image) => _onFrame(image, controller, description.lensDirection),
      );

      if (!mounted ||
          epoch != _cameraEpoch ||
          _liveMode != true ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        await _releaseCamera(controller);
        return;
      }

      setState(() {
        _controller = controller;
        _lens = description.lensDirection;
        _cameraInferenceFailed = false;
        _detections = const [];
        _error = null;
      });
    } catch (_) {
      if (nextController != null) await _releaseCamera(nextController);
      rethrow;
    } finally {
      _startingCamera = false;
    }
  }

  Future<void> _switchCamera() async {
    if (_startingCamera || _controller == null) return;
    final next = _lens == CameraLensDirection.back
        ? CameraLensDirection.front
        : CameraLensDirection.back;
    try {
      await _startCamera(next);
    } catch (error) {
      if (mounted) setState(() => _error = _describe(error));
    }
  }

  Future<Uint8List?> _pickImageBytes() async {
    if (_pickingImage) return null;
    _pickingImage = true;
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 2560,
        maxHeight: 2560,
        imageQuality: 92,
      );
      if (file == null) return null;
      return await file.readAsBytes();
    } catch (error) {
      if (mounted) setState(() => _error = _describe(error));
      return null;
    } finally {
      _pickingImage = false;
    }
  }

  Future<void> _pickPhoto() async {
    final requestedMode = _liveMode;
    await _init();
    final detector = _detector;
    if (detector == null || !mounted || _liveMode != requestedMode) return;
    final bytes = await _pickImageBytes();
    if (bytes == null || !mounted || _liveMode != requestedMode) return;
    if (_liveMode == true) {
      _cameraEpoch++;
      _resumeCameraAfterForeground = false;
      final controller = _controller;
      _controller = null;
      if (controller != null) await _releaseCamera(controller);
      final release = _cameraRelease;
      if (release != null) await release;
    }
    if (!mounted) return;
    setState(() {
      _liveMode = false;
      _error = null;
    });
    await _processImageBytes(bytes);
  }

  Future<void> _processImageBytes(Uint8List bytes) async {
    final detector = _detector;
    if (detector == null || !mounted) return;
    final requestEpoch = _cameraEpoch;
    setState(() {
      _processingPhoto = true;
      _photoBytes = null;
      _photoSize = null;
      _cropLeft = null;
      _cropTop = null;
      _cropSide = null;
      _detections = const [];
      _error = null;
    });
    try {
      await WidgetsBinding.instance.endOfFrame;
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        if (mounted) {
          setState(() => _error = 'No se pudo leer la imagen seleccionada.');
        }
        return;
      }

      final oriented = img.bakeOrientation(decoded);
      final displayBytes = Uint8List.fromList(
        img.encodeJpg(oriented, quality: 92),
      );
      if (!mounted || requestEpoch != _cameraEpoch) return;
      setState(() {
        _photoBytes = displayBytes;
        _photoSize = Size(
          oriented.width.toDouble(),
          oriented.height.toDouble(),
        );
      });
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || requestEpoch != _cameraEpoch) return;

      var frame = FrameConverter.fromImage(oriented, detector.inputSize);
      var detections = detector.detect(frame);
      debugPrint(
        'Foto: ${oriented.width}x${oriented.height} -> center frame ${frame.size}',
      );

      // Si el cuadrado central no detecta nada, probamos otros encuadres
      // automáticamente para "normalizar" la foto sin que el usuario la edite.
      if (detections.isEmpty) {
        final w = oriented.width;
        final h = oriented.height;
        final side = math.min(w, h);
        final xs = <int>{0, (w - side) ~/ 2, w - side};
        final ys = <int>{0, (h - side) ~/ 2, h - side};
        outer:
        for (final x in xs) {
          for (final y in ys) {
            if (x == frame.squareLeft && y == frame.squareTop) continue;
            final candidateFrame = FrameConverter.fromImage(
              oriented,
              detector.inputSize,
              cropLeft: x,
              cropTop: y,
              cropSide: side,
            );
            final candidateDetections = detector.detect(candidateFrame);
            if (candidateDetections.isNotEmpty) {
              frame = candidateFrame;
              detections = candidateDetections;
              debugPrint('Detección encontrada con encuadre x=$x y=$y');
              break outer;
            }
          }
        }
      }

      debugPrint('Detecciones: ${detections.length}');
      if (!mounted || requestEpoch != _cameraEpoch) return;
      setState(() {
        _cropLeft = frame.squareLeft;
        _cropTop = frame.squareTop;
        _cropSide = frame.squareSide;
        _detections = detections;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = _describe(error));
    } finally {
      if (mounted) setState(() => _processingPhoto = false);
    }
  }

  void _clearPhoto() {
    _cameraEpoch++;
    setState(() {
      _photoBytes = null;
      _photoSize = null;
      _processingPhoto = false;
      _cropLeft = null;
      _cropTop = null;
      _cropSide = null;
      _detections = const [];
      _error = null;
    });
  }

  void _onFrame(
    CameraImage image,
    CameraController sourceController,
    CameraLensDirection sourceLens,
  ) {
    final detector = _detector;
    final controller = _controller;
    if (_cameraInferenceFailed ||
        detector == null ||
        controller == null ||
        !identical(controller, sourceController) ||
        _busy) {
      return;
    }
    if (_photoBytes != null) return;

    final now = _inferenceClock.elapsed;
    if (now - _lastInference < const Duration(milliseconds: 140)) {
      return;
    }
    _lastInference = now;
    _busy = true;

    try {
      final frame = FrameConverter.toModelInput(
        image,
        detector.inputSize,
        rotation: _frameRotationDegrees(controller),
        mirror: sourceLens == CameraLensDirection.front,
      );

      final detections = detector.detect(frame);

      if (!mounted) return;
      setState(() {
        _detections = detections;
        _liveFrameSize = Size(
          frame.rotatedWidth.toDouble(),
          frame.rotatedHeight.toDouble(),
        );
        _liveCropLeft = frame.squareLeft;
        _liveCropTop = frame.squareTop;
        _liveCropSide = frame.squareSide;
      });
    } catch (error) {
      debugPrint('Error de inferencia: $error');
      if (mounted && !_cameraInferenceFailed) {
        _cameraInferenceFailed = true;
        setState(() => _error = _describe(error));
      }
    } finally {
      _busy = false;
    }
  }

  /// Rotación necesaria para que el frame del sensor quede vertical.
  int _frameRotationDegrees(CameraController controller) {
    const orientationDegrees = <DeviceOrientation, int>{
      DeviceOrientation.portraitUp: 0,
      DeviceOrientation.landscapeLeft: 90,
      DeviceOrientation.portraitDown: 180,
      DeviceOrientation.landscapeRight: 270,
    };

    final device = orientationDegrees[controller.value.deviceOrientation] ?? 0;
    final sensor = controller.description.sensorOrientation;

    // CameraX entrega ImageProxy en orientación del sensor. Giramos el frame
    // para dejarlo en la orientación de pantalla antes de inferir. El preview
    // usa la misma orientación de dispositivo, por eso no se debe inferir el
    // giro comparando proporciones: previewSize está expresado en ejes del
    // sensor y esa comparación puede invertir el resultado en modo vertical.
    if (controller.description.lensDirection == CameraLensDirection.front) {
      return (sensor + device) % 360;
    }
    return (sensor - device + 360) % 360;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final controller = _controller;
    if (controller != null) unawaited(_releaseCamera(controller));
    _detector?.dispose();
    super.dispose();
  }

  Widget _buildLightBackdrop() {
    return const CustomPaint(painter: LightWavePainter());
  }

  Widget _buildPhotoLayout() {
    return Stack(
      fit: StackFit.expand,
      children: [
        _buildLightBackdrop(),
        SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 48),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFFF9FCF7),
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: startupLime.withValues(alpha: 0.42),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: startupLime.withValues(alpha: 0.08),
                          blurRadius: 24,
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(21),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(
                            _photoBytes!,
                            alignment: Alignment.center,
                            fit: BoxFit.contain,
                            width: double.infinity,
                            height: double.infinity,
                          ),
                          if (_photoSize != null && _detections.isNotEmpty)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: CustomPaint(
                                  painter: DetectionPainter(
                                    detections: _detections,
                                    sourceSize: _photoSize!,
                                    cover: false,
                                    cropLeft: _cropLeft,
                                    cropTop: _cropTop,
                                    cropSide: _cropSide,
                                    showLabel: false,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    RoundIconButton(
                      icon: Icons.close,
                      tooltip: 'Cerrar y cargar otra',
                      onPressed: _clearPhoto,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                child: DetectionPanel(
                  detections: _detections,
                  loading:
                      _processingPhoto || (_detector == null && _error == null),
                  photoMode: true,
                ),
              ),
            ],
          ),
        ),
        if (_error != null) ErrorOverlay(message: _error!, onRetry: _retry),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_liveMode == null) {
      return Scaffold(
        backgroundColor: const Color(0xFFFBFDF9),
        body: Stack(
          fit: StackFit.expand,
          children: [
            _buildLightBackdrop(),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxHeight < 680;
                  return SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight,
                      ),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          26,
                          compact ? 12 : 22,
                          26,
                          compact ? 14 : 22,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            StartupBrand(compact: compact),
                            SizedBox(height: compact ? 12 : 18),
                            Image.asset(
                              'assets/images/frutiscan_fruits.png',
                              width: compact ? 252 : 292,
                              height: compact ? 164 : 190,
                              fit: BoxFit.contain,
                            ),
                            SizedBox(height: compact ? 12 : 18),
                            Column(
                              children: [
                                SizedBox(
                                  width: double.infinity,
                                  height: compact ? 54 : 58,
                                  child: FilledButton(
                                    onPressed: _chooseLive,
                                    style: FilledButton.styleFrom(
                                      backgroundColor: startupLime,
                                      foregroundColor: Colors.white,
                                      shape: const StadiumBorder(),
                                      elevation: 8,
                                      shadowColor: startupLime.withValues(
                                        alpha: 0.28,
                                      ),
                                    ),
                                    child: const SizedBox.expand(
                                      child: Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.camera_alt_rounded),
                                              SizedBox(width: 10),
                                              Text(
                                                'Detectar en vivo',
                                                style: TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                            ],
                                          ),
                                          Positioned(
                                            right: 4,
                                            child: Icon(
                                              Icons.chevron_right_rounded,
                                              size: 25,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                SizedBox(
                                  width: double.infinity,
                                  height: compact ? 50 : 54,
                                  child: OutlinedButton(
                                    onPressed: _chooseUpload,
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: startupLime,
                                      backgroundColor: Colors.white,
                                      side: const BorderSide(
                                        color: Color(0xFF3D8B48),
                                      ),
                                      shape: const StadiumBorder(),
                                    ),
                                    child: const SizedBox.expand(
                                      child: Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.image_outlined),
                                              SizedBox(width: 10),
                                              Text(
                                                'Subir imagen',
                                                style: TextStyle(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                          Positioned(
                                            right: 4,
                                            child: Icon(
                                              Icons.chevron_right_rounded,
                                              size: 25,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                if (_error != null) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    _error!,
                                    style: const TextStyle(
                                      color: Colors.redAccent,
                                      fontSize: 12,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                  TextButton.icon(
                                    onPressed: _retry,
                                    icon: const Icon(Icons.refresh_rounded),
                                    label: const Text('Reintentar'),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );
    }

    final controller = _controller;
    final initialized = controller != null && controller.value.isInitialized;
    final previewSize = controller?.value.previewSize;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _backToChoice();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFFBFDF9),
        body: _photoBytes != null
            ? _buildPhotoLayout()
            : Stack(
                fit: StackFit.expand,
                children: [
                  if (_liveMode == false) ...[
                    _buildLightBackdrop(),
                    if (_processingPhoto)
                      const PhotoProcessingPlaceholder()
                    else
                      UploadPlaceholder(onTap: _pickPhoto),
                  ] else if (initialized)
                    CameraPreviewCentered(controller: controller)
                  else
                    const CameraPlaceholder(),
                  if (_photoBytes == null &&
                      initialized &&
                      previewSize != null &&
                      _detections.isNotEmpty)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: DetectionPainter(
                            detections: _detections,
                            // El preview usa contain centrado, así que las
                            // cajas deben usar la misma escala centrada.
                            cover: false,
                            // Las cajas del detector están en el frame
                            // rotado real. Dibujarlas sobre ese mismo tamaño
                            // evita estirar X e Y cuando Preview e ImageAnalysis
                            // reciben resoluciones con proporciones distintas.
                            sourceSize:
                                _liveFrameSize ??
                                Size(previewSize.height, previewSize.width),
                            coordinateSize: _liveFrameSize,
                            cropLeft: _liveCropLeft,
                            cropTop: _liveCropTop,
                            cropSide: _liveCropSide,
                            mirrorX: _lens == CameraLensDirection.front,
                          ),
                        ),
                      ),
                    ),
                  if (_photoBytes != null &&
                      _photoSize != null &&
                      _detections.isNotEmpty)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: DetectionPainter(
                            detections: _detections,
                            sourceSize: _photoSize!,
                            cover: false,
                            cropLeft: _cropLeft,
                            cropTop: _cropTop,
                            cropSide: _cropSide,
                            showLabel: false,
                          ),
                        ),
                      ),
                    ),
                  if (_liveMode != false)
                    IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              const Color(0x3307180D),
                              Colors.transparent,
                              const Color(0x6607180D),
                            ],
                            stops: const [0, 0.4, 1],
                          ),
                        ),
                      ),
                    ),
                  if (_photoBytes == null && initialized && _liveMode == true)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 12,
                      child: SafeArea(
                        top: false,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.sizeOf(context).height * 0.34,
                          ),
                          child: DetectionPanel(
                            detections: _detections,
                            loading:
                                _processingPhoto ||
                                (_detector == null && _error == null),
                          ),
                        ),
                      ),
                    ),
                  if (_liveMode == false && _photoBytes == null)
                    Positioned(
                      left: 16,
                      top: 8,
                      child: SafeArea(
                        child: RoundIconButton(
                          icon: Icons.arrow_back_rounded,
                          tooltip: 'Volver al inicio',
                          onPressed: _backToChoice,
                        ),
                      ),
                    ),
                  if (_liveMode != false || _photoBytes != null)
                    SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Row(
                          children: [
                            const Spacer(),
                            if (_photoBytes == null) ...[
                              RoundIconButton(
                                icon: Icons.photo_library_outlined,
                                tooltip: 'Subir foto',
                                onPressed: _pickPhoto,
                              ),
                              const SizedBox(width: 8),
                              RoundIconButton(
                                icon: Icons.cameraswitch_outlined,
                                tooltip: 'Cambiar cámara',
                                onPressed: _switchCamera,
                              ),
                            ] else ...[
                              RoundIconButton(
                                icon: Icons.close,
                                tooltip: 'Cerrar y cargar otra',
                                onPressed: _clearPhoto,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  if (_photoBytes != null)
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 16,
                      child: SafeArea(
                        top: false,
                        child: DetectionPanel(
                          detections: _detections,
                          loading:
                              _processingPhoto ||
                              (_detector == null && _error == null),
                          photoMode: _photoBytes != null,
                        ),
                      ),
                    ),
                  if (_error != null)
                    ErrorOverlay(message: _error!, onRetry: _retry),
                ],
              ),
      ), // Scaffold
    ); // BackButtonListener
  }
}

/// Muestra el preview completo centrado (BoxFit.contain); el overlay de
/// detecciones usa la misma escala para que las cajas queden alineadas.
