/** The training script uses SI/NO in this exact order; softmax scores are not calibrated. */
export const DRINKING_ANALYZER_ID = 'mobilenetv2-drinking-onnx-v1';
export const DRINKING_CONFIDENCE_THRESHOLD = 0.65;
export const DRINKING_MARGIN_THRESHOLD = 0.15;

export type DrinkingDecision = 'approved' | 'rejected' | 'uncertain';

export function decideDrinking(yes: number, no: number): DrinkingDecision {
  if (
    !Number.isFinite(yes) ||
    !Number.isFinite(no) ||
    yes < 0 ||
    no < 0 ||
    yes > 1 ||
    no > 1 ||
    Math.abs(yes + no - 1) > 0.02
  )
    return 'uncertain';

  const confidence = Math.max(yes, no);
  if (confidence < DRINKING_CONFIDENCE_THRESHOLD || Math.abs(yes - no) < DRINKING_MARGIN_THRESHOLD)
    return 'uncertain';

  return yes > no ? 'approved' : 'rejected';
}
