# Archivos del modelo

La app carga desde esta carpeta:

| Archivo | Contenido |
|---|---|
| `model.tflite` | Detector YOLO exportado con `vision.export` (LiteRT) |
| `labels.txt` | Una clase por línea, en el orden de los `class id` del modelo |
| `labels_es.txt` | Los mismos nombres traducidos para la interfaz |
| `preprocess.json` | `image_size`, layout de entrada/salida, umbrales y recorte |
| `model_card.json` | Metadatos de la exportación (checkpoint, fecha, formas) |

`model.tflite` **no** se versiona (está en `.gitignore`). Genéralo con:

```bash
source .venv/bin/activate
pip install -r requirements-export.txt
python -m vision.export --checkpoint runs/fruit-yolo11n/weights/best.pt --imgsz 320
```

El script sobrescribe los cinco archivos con los valores del checkpoint. La
app espera un modelo **float32** con entrada `[1, 3, 320, 320]` (NCHW) y salida
`[1, 4 + clases, anclas]`; también acepta NHWC si algún día cambia la exportación.

Mientras no exista `model.tflite`, la app arranca pero muestra un error con las
instrucciones.
