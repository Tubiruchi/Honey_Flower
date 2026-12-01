import { Capacitor, registerPlugin } from '@capacitor/core';
import type { CapturedWaterPhoto } from '../../shared/native/waterCamera.ts';
import { personalWaterReview } from './analysis.ts';
import type { WaterAnalyzer, WaterAnalysis } from './analysis.ts';
import { DRINKING_ANALYZER_ID } from './drinkingDecision.ts';
import { classifyWaterScene } from './waterScene.ts';

interface DrinkingNativeInput {
  imageBase64: string;
}
interface DrinkingNativeResult {
  yes: number;
  no: number;
  liquids: number[];
  model: string;
}
interface DrinkingNativePlugin {
  analyze(options: DrinkingNativeInput): Promise<DrinkingNativeResult>;
}

const mobileNet = registerPlugin<DrinkingNativePlugin>('WaterDrinkingMobileNet');

/**
 * Prepare the same 224x224 letterbox used by mobilenet_bebiendo.py.
 * The browser decodes EXIF orientation before drawing; the Android bridge receives
 * only a tiny ephemeral PNG, never the original photograph or a filesystem path.
 */
export async function prepareDrinkingInput(photo: CapturedWaterPhoto): Promise<string> {
  const image = new Image();
  image.decoding = 'async';
  image.src = photo.url;
  await image.decode();
  const width = image.naturalWidth,
    height = image.naturalHeight;
  if (!width || !height) throw new Error('La foto está vacía.');
  const scale = Math.min(1, 224 / Math.max(width, height));
  const resizedWidth = Math.max(1, Math.round(width * scale));
  const resizedHeight = Math.max(1, Math.round(height * scale));
  const canvas = document.createElement('canvas');
  canvas.width = 224;
  canvas.height = 224;
  const context = canvas.getContext('2d', { willReadFrequently: false });
  if (!context) throw new Error('No se pudo procesar la foto.');
  context.fillStyle = 'rgb(123, 116, 103)';
  context.fillRect(0, 0, 224, 224);
  context.imageSmoothingEnabled = true;
  context.imageSmoothingQuality = 'medium';
  context.drawImage(
    image,
    Math.floor((224 - resizedWidth) / 2),
    Math.floor((224 - resizedHeight) / 2),
    resizedWidth,
    resizedHeight,
  );
  // PNG avoids an additional lossy JPEG encoding; Java handles ImageNet CHW normalization.
  const url = canvas.toDataURL('image/png');
  const separator = url.indexOf(',');
  if (!url.startsWith('data:image/png;base64,') || separator < 0)
    throw new Error('No se pudo preparar la imagen.');
  return url.slice(separator + 1);
}

export const mobileNetDrinkingAnalyzer: WaterAnalyzer = {
  analyze: async (photo): Promise<WaterAnalysis> => {
    // Storybook/web use the existing honest fallback; no fake approved classification.
    if (Capacitor.getPlatform() !== 'android') return personalWaterReview.analyze(photo);
    try {
      const imageBase64 = await prepareDrinkingInput(photo);
      const result = await mobileNet.analyze({ imageBase64 });
      if (result.model !== DRINKING_ANALYZER_ID) throw new Error('Modelo inesperado.');
      const decision = classifyWaterScene(result.yes, result.no, result.liquids);
      if (decision.status === 'approved')
        return {
          status: 'approved',
          analyzer: DRINKING_ANALYZER_ID,
          scene: decision.scene,
          message:
            'La foto parece mostrar a una persona bebiendo. Confirma personalmente que fue agua y la cantidad.',
        };
      return {
        status: decision.status,
        scene: decision.scene,
        message:
          decision.status === 'rejected'
            ? 'No se identificó la acción de beber agua. Toma otra fotografía.'
            : 'El resultado necesita revisión personal. Confirma solo si bebiste agua.',
      };
    } catch {
      // A missing asset, an unsupported Android device or an ONNX error must not
      // fabricate a positive detection or discard the already captured photo.
      return {
        status: 'uncertain',
        scene: 'model-unavailable',
        message:
          'El modelo MobileNet no está disponible. Revisa personalmente la foto y confirma la cantidad.',
      };
    }
  },
};
