import { decideDrinking } from './drinkingDecision.ts';

export type WaterScene =
  | 'drinking-water'
  | 'drinking-unseen'
  | 'drinking-other'
  | 'drinking-no-container'
  | 'water-without-drinking'
  | 'other-without-drinking'
  | 'not-drinking'
  | 'inconclusive'
  | 'model-unavailable';

export type LiquidClass = 'water' | 'unseen' | 'other' | 'no-container' | 'uncertain';
export type SceneDecision = {
  status: 'approved' | 'rejected' | 'uncertain';
  scene: WaterScene;
};

/** Training order: water, liquid not visible, other liquid, no container. */
const classes: readonly LiquidClass[] = ['water', 'unseen', 'other', 'no-container'];
const LIQUID_THRESHOLD = 0.65;
const LIQUID_MARGIN = 0.15;

export function classifyLiquid(probabilities: readonly number[]): LiquidClass {
  if (
    probabilities.length !== 4 ||
    probabilities.some((value) => !Number.isFinite(value) || value < 0 || value > 1) ||
    Math.abs(probabilities.reduce((sum, value) => sum + value, 0) - 1) > 0.02
  ) return 'uncertain';
  const ranking = probabilities
    .map((value, index) => ({ value, index }))
    .sort((a, b) => b.value - a.value);
  const best = ranking[0];
  const next = ranking[1];
  if (!best || !next ||
    best.value < LIQUID_THRESHOLD ||
    best.value - next.value < LIQUID_MARGIN
  ) return 'uncertain';
  return classes[best.index] ?? 'uncertain';
}

/** Do not infer that someone drank water from a glass that merely appears in a photo. */
export function classifyWaterScene(
  yes: number,
  no: number,
  liquids: readonly number[],
): SceneDecision {
  const action = decideDrinking(yes, no);
  const liquid = classifyLiquid(liquids);

  if (action === 'approved') {
    if (liquid === 'water') return { status: 'approved', scene: 'drinking-water' };
    if (liquid === 'unseen') return { status: 'approved', scene: 'drinking-unseen' };
    if (liquid === 'other') return { status: 'uncertain', scene: 'drinking-other' };
    if (liquid === 'no-container')
      return { status: 'uncertain', scene: 'drinking-no-container' };
    return { status: 'uncertain', scene: 'drinking-unseen' };
  }
  if (action === 'rejected') {
    if (liquid === 'water') return { status: 'rejected', scene: 'water-without-drinking' };
    if (liquid === 'other') return { status: 'rejected', scene: 'other-without-drinking' };
    return { status: 'rejected', scene: 'not-drinking' };
  }
  // A visible water glass with inconclusive drinking action is NOT a confirmed action.
  return { status: 'uncertain', scene: 'inconclusive' };
}
