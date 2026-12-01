# Experimento aislado — MobileNetV2 al registrar agua

Rama: experiment/mobilenet-drinking-camera, creada desde main 338b5efd1442d861179f1790e822d539b925bf65.

## Alcance

Se conserva el flujo de cámara actual de Honey Flower y sus registros SQLite/Supabase. En lugar de reconocer un recipiente de agua, la pantalla indica que se fotografíe a una persona mientras bebe. La cámara prefiere la lente frontal (puede elegirse otra según el navegador y hardware). La detección se realiza dentro del teléfono y solo analiza accion_logits [SI, NO] del modelo ONNX dual; NO se utiliza liquidos_logits.

El entrenamiento usa MobileNetV2 ImageNet1K V2 congelado más una cabeza lineal binaria. Entrada ONNX: image (float32 NCHW, 1x3x224x224). El navegador prepara una imagen temporal 224x224, conserva el aspecto sin aumentar la fotografía, y usa fondo RGB (123,116,103). Java aplica normalización ImageNet. Un PNG reducido pasa por el puente local; no se almacena ni envía a Supabase.

Los logits se convierten a softmax. Umbral 0.65 y margen mínimo 0.15. SI claro: approved con analyzer mobilenetv2-drinking-onnx-v1, siempre con confirmación explícita del usuario. NO claro: rejected y opción de repetir. Duda o error: uncertain y revisión personal, nunca aprobación ficticia. El clasificador solo indica una escena visual compatible; no prueba la ingestión.

## Integración del modelo y APK real

El archivo ONNX original ocupa 8 899 272 bytes. La conexión disponible con GitHub no permitió añadir el binario a la rama. El repositorio contiene el código de integración; el ONNX debe incorporarse al clon de la rama para probar inferencia, no se sustituye por un modelo simulado.

1. Descarga el archivo original mobilenet_doble.onnx proporcionado para este experimento.
2. Abre un clon de la rama de pruebas y ejecuta desde la raíz:
   node scripts/install-drinking-model.mjs /ruta/a/mobilenet_doble.onnx
3. El instalador verifica tamaño y SHA-256:
   95e785a98b7278206808a5f180bb549d9c40abdaeaf7e61b838ab7a87f545d27
4. El archivo se instala en apps/mobile/android/app/src/main/assets/mobilenet_doble.onnx.
5. Ejecuta:
   npm ci
   npm run check
   npm test
   npm run build
   npm run android:sync --workspace @honeyflower/mobile
   cd apps/mobile/android
   ./gradlew assembleDebug
6. APK: apps/mobile/android/app/build/outputs/apk/debug/app-debug.apk, sujeto a la configuración de Gradle.
7. La variante debug usa applicationId com.honeyflower.app.mobilenettest: se instala aparte y no comparte la base ni credenciales de com.honeyflower.app. Puedes versionar el archivo ONNX en esta misma rama después de comprobar las licencias y procedencia; nunca lo lleves a main sin QA.

Sin ONNX, la captura y el guardado siguen disponibles, pero el analizador devuelve uncertain e indica que el modelo no está disponible. La compilación de CI verifica el puente nativo sin afirmar inferencia real.

## Validación antes de proponer una integración a main

- Comprobar que ONNX Runtime carga y ejecuta el archivo original en Android; no basta con compilar.
- Comparar predicciones con Python sobre un conjunto de test separado del entrenamiento.
- Probar sí/no/ambiguo, gestos sin beber, recipientes cerca de boca, selfies, iluminación, encuadres y otras bebidas.
- Medir latencia y falsos positivos/negativos en dispositivo físico.
- Comprobar que ninguna imagen pasa a Supabase ni se persiste en SQLite o logs.
- Permisos, cancelación, reintento, segundo plano, día de planta vencido, recuperación y borrado de fotos.
- Verificar que aprobación del modelo nunca registra agua sin el botón de confirmación y que los eventos conservan idempotencia.
- La política que activa la cámara (día anterior incompleto actualmente) NO cambia en este experimento. Decidir por separado la propuesta de dos citas vencidas del mismo hábito/día.

La segunda cabeza de clasificación de líquidos permanece en el ONNX, pero ni Java ni TypeScript consultan esa salida. El archivo .pt contiene solo una cabeza y requiere los pesos de MobileNetV2, por lo que NO se intenta cargar directamente como un modelo Android autónomo.

Fuentes: https://onnxruntime.ai/docs/install/ y https://onnxruntime.ai/docs/tutorials/mobile/.
