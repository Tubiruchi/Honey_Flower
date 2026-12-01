/**
 * The camera requests a selfie-facing sensor. If the browser does not expose
 * facingMode, prefer a selfie-style mirror; never mirror a known rear sensor.
 * This affects display only, not the photograph passed to MobileNet.
 */
export function shouldMirrorWaterPreview(facingMode?: string): boolean {
  return facingMode !== 'environment';
}
