import type { CapturedWaterPhoto } from '../../shared/native/waterCamera.ts';
import type { WaterScene } from './waterScene.ts';
export type WaterAnalysis =
  | { status: 'approved'; analyzer: string; message: string; scene?: WaterScene }
  | { status: 'rejected' | 'uncertain'; message: string; scene?: WaterScene };
export interface WaterAnalyzer {
  analyze: (photo: CapturedWaterPhoto) => Promise<WaterAnalysis>;
}
/** When native inference is unavailable, the photo is reviewed by the user; never invent a positive classification. */
export const personalWaterReview: WaterAnalyzer = {
  analyze: async () => ({
    status: 'uncertain',
    message:
      'Revisión personal: la identificación automática no está disponible. Confirma tu foto y la cantidad que bebiste.',
  }),
};
