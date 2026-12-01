import test from 'node:test';
import assert from 'node:assert/strict';
import { shouldMirrorWaterPreview } from '../src/shared/native/waterCameraPresentation.ts';

test('la cámara frontal se presenta como espejo, sin invertir la imagen de inferencia', () => {
  assert.equal(shouldMirrorWaterPreview('user'), true);
  assert.equal(shouldMirrorWaterPreview(undefined), true);
});

test('la cámara trasera conserva la orientación original', () => {
  assert.equal(shouldMirrorWaterPreview('environment'), false);
});
