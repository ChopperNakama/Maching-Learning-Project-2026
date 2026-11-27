# App móvil (Flutter)

Detector de fruta y madurez en tiempo real con el `model.tflite` exportado
desde el proyecto de Python. **No envía imágenes a ningún servidor.**

## 1. Requisitos

- Flutter 3.47 o superior (`brew install --cask flutter` en macOS).
- Un teléfono Android con depuración USB, o un iPhone.
- Para iPhone: Xcode, CocoaPods y una cuenta de Apple (aunque sea gratuita).

En macOS, instala CocoaPods si todavía no está disponible:

```bash
brew install cocoapods
```

Verifica el entorno:

```bash
flutter doctor
```

## 2. Generar las carpetas nativas

Desde la raíz del proyecto:

```bash
bash scripts/setup_mobile.sh
```

El script ejecuta `flutter create`, restaura `lib/` y `pubspec.yaml`, añade
los permisos de cámara y galería en iOS y corre `flutter pub get`.

## 3. Exportar y copiar el modelo

```bash
# desde la raíz
make export
```

Debe dejar en `mobile/assets/models/`:

```
model.tflite
labels.txt
labels_es.txt
preprocess.json
```

## 4. Ejecutar en el teléfono

Android:

1. Ajustes → Información del teléfono → toca 7 veces "Número de compilación".
2. Opciones de desarrollador → activa "Depuración USB".
3. Conecta el teléfono y acepta el aviso de la computadora.

iPhone:

1. Conecta el teléfono y confía en la computadora.
2. `open ios/Runner.xcworkspace` y en *Signing & Capabilities* elige tu equipo.
3. La primera vez, en el teléfono ve a Ajustes → General → VPN y gestión de
   dispositivos y autoriza la app.

Después:

```bash
cd mobile
flutter devices
flutter run
```

## Cómo funciona

| Archivo | Responsabilidad |
|---|---|
| `lib/src/detector.dart` | Carga el TFLite, decodifica cajas, NMS y umbrales |
| `lib/src/frame_converter.dart` | YUV420/BGRA → RGB del cuadrado central, con rotación y espejo |
| `lib/src/camera_screen.dart` | Coordina cámara, galería, inferencia y estados de pantalla |
| `lib/src/widgets/camera_widgets.dart` | Vista de cámara, overlay y componentes de inicio/captura |
| `lib/src/widgets/result_widgets.dart` | Paneles y tarjetas de detección |
| `lib/main.dart` | Arranque, tema y bloqueo en retrato |

Detalles importantes:

- El frame se analiza como máximo cada ~140 ms; si la inferencia tarda más, se
  saltan frames (no se acumulan).
- La rotación se corrige con `sensorOrientation` y la orientación del teléfono,
  con la misma convención que usa el plugin para rotar el preview.
- Se toma el **cuadrado central** del frame rotado porque el modelo se entrenó
  con imágenes cuadradas object-centric. El overlay aplica la misma escala y
  centrado que `BoxFit.cover`.
- `preprocess.json` aporta el tamaño de entrada y los umbrales; el layout
  (NCHW/NHWC) y el número de clases se leen del propio tensor.
- Funciona con modelos float32; si algún día exportas cuantizado, el decodificado
  sigue siendo el mismo mientras la entrada/salida sigan siendo float32.

## Rendimiento

- `ResolutionPreset.medium` (480p) es el ajuste actual para reducir la carga
  en emuladores y dispositivos modestos.
- El panel muestra solo la detección con mayor confianza (2 barras: tipo y
  estado), aunque el detector haya encontrado varias cajas.
- `InterpreterOptions()..threads = 4` ya está configurado.
- Para ir más rápido: exporta a 256 px o usa pesos int8 (`--quantize w8a32`).

## Problemas comunes

| Síntoma | Causa probable |
|---|---|
| "No se encontró el modelo" | Falta `model.tflite` en `assets/models/`; ejecuta `make export` |
| "Salida inesperada..." | El `.tflite` no es de detección o `labels.txt` no coincide |
| Pantalla negra | Permiso de cámara denegado o la cámara está en uso por otra app |
| Las cajas están desalineadas | El teléfono no está en retrato o el modelo no es el exportado a 320 |
| Siempre detecta lo mismo | Dataset desbalanceado o normalización distinta |
| Va lento | Baja la resolución, exporta a 256 px o cuantiza |
