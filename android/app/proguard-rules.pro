# Reglas de ProGuard/R8 para el build de release.
# Las reglas base ya vienen de proguard-android-optimize.txt.

# Si usas WebView con JS, descomenta y pon tu clase de interfaz JS:
#-keepclassmembers class fqcn.of.javascript.interface.for.webview {
#   public *;
#}

# Conserva los números de línea para leer mejor los stack traces ofuscados.
-keepattributes SourceFile,LineNumberTable

# Oculta el nombre real del archivo fuente en los stack traces.
-renamesourcefileattribute SourceFile
