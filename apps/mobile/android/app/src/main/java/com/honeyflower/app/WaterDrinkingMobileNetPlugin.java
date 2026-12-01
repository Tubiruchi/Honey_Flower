package com.honeyflower.app;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.util.Base64;

import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;

import ai.onnxruntime.OnnxTensor;
import ai.onnxruntime.OnnxValue;
import ai.onnxruntime.OrtEnvironment;
import ai.onnxruntime.OrtSession;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.util.Collections;
import java.util.Optional;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Local-only, one-frame MobileNetV2 inference for the SI/NO drinking-action head.
 * No image, path or model score is persisted or uploaded. The second liquid head is unused.
 */
@CapacitorPlugin(name = "WaterDrinkingMobileNet")
public class WaterDrinkingMobileNetPlugin extends Plugin {
    private static final int SIDE = 224;
    private static final int PLANE = SIDE * SIDE;
    private static final int MAX_BASE64_LENGTH = 600_000;
    private static final String MODEL = "mobilenet_doble.onnx";
    private static final String VERSION = "mobilenetv2-drinking-onnx-v1";

    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private OrtEnvironment environment;
    private OrtSession session;

    @PluginMethod
    public void analyze(PluginCall call) {
        String encoded = call.getString("imageBase64");
        if (encoded == null || encoded.length() == 0 || encoded.length() > MAX_BASE64_LENGTH) {
            call.reject("La fotografía procesada no es válida.");
            return;
        }
        worker.execute(() -> {
            Bitmap bitmap = null;
            try {
                byte[] image = Base64.decode(encoded, Base64.NO_WRAP);
                bitmap = BitmapFactory.decodeByteArray(image, 0, image.length);
                if (bitmap == null || bitmap.getWidth() != SIDE || bitmap.getHeight() != SIDE) {
                    call.reject("Se requiere una imagen de 224x224.");
                    return;
                }

                int[] pixels = new int[PLANE];
                bitmap.getPixels(pixels, 0, SIDE, 0, 0, SIDE, SIDE);
                // NCHW, ImageNet means/std and RGB values matching mobilenet_bebiendo.py.
                FloatBuffer input = ByteBuffer.allocateDirect(PLANE * 3 * 4)
                    .order(ByteOrder.nativeOrder()).asFloatBuffer();
                for (int i = 0; i < PLANE; i++) {
                    int argb = pixels[i];
                    input.put(i, (((argb >>> 16) & 255) / 255.0f - 0.485f) / 0.229f);
                    input.put(PLANE + i, (((argb >>> 8) & 255) / 255.0f - 0.456f) / 0.224f);
                    input.put(PLANE * 2 + i, ((argb & 255) / 255.0f - 0.406f) / 0.225f);
                }
                input.position(0);
                OrtSession active = getSession();
                try (OnnxTensor tensor = OnnxTensor.createTensor(
                        environment, input, new long[] {1, 3, SIDE, SIDE});
                     OrtSession.Result result = active.run(
                        Collections.singletonMap("image", tensor),
                        Collections.singleton("accion_logits"))) {
                    Optional<OnnxValue> output = result.get("accion_logits");
                    if (!output.isPresent() || !(output.get() instanceof OnnxTensor)) {
                        throw new IOException("Falta salida accion_logits");
                    }
                    Object value = ((OnnxTensor) output.get()).getValue();
                    if (!(value instanceof float[][])) throw new IOException("Forma inesperada");
                    float[][] logits = (float[][]) value;
                    if (logits.length != 1 || logits[0].length != 2 ||
                            !Float.isFinite(logits[0][0]) || !Float.isFinite(logits[0][1])) {
                        throw new IOException("Logits inválidos");
                    }
                    double max = Math.max(logits[0][0], logits[0][1]);
                    double yesExp = Math.exp(logits[0][0] - max);
                    double noExp = Math.exp(logits[0][1] - max);
                    double total = yesExp + noExp;
                    // Metadata order: accion_logits = [SI, NO]. No liquid classification.
                    call.resolve(new JSObject()
                        .put("yes", yesExp / total)
                        .put("no", noExp / total)
                        .put("model", VERSION));
                }
            } catch (Exception error) {
                // No user photographs or file paths in logs/errors.
                call.reject("No se pudo analizar la fotografía con MobileNet.");
            } finally {
                if (bitmap != null) bitmap.recycle();
            }
        });
    }

    private synchronized OrtSession getSession() throws Exception {
        if (session != null) return session;
        try (InputStream stream = getContext().getAssets().open(MODEL);
             ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            byte[] bytes = new byte[16384];
            int n;
            while ((n = stream.read(bytes)) != -1) output.write(bytes, 0, n);
            environment = OrtEnvironment.getEnvironment();
            try (OrtSession.SessionOptions options = new OrtSession.SessionOptions()) {
                options.setIntraOpNumThreads(2);
                session = environment.createSession(output.toByteArray(), options);
            }
        }
        return session;
    }

    @Override
    protected void handleOnDestroy() {
        worker.shutdownNow();
        synchronized (this) {
            if (session != null) {
                try { session.close(); } catch (Exception ignored) { }
                session = null;
            }
        }
    }
}
