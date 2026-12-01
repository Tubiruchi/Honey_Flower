import test from 'node:test';
import assert from 'node:assert/strict';
import { classifyLiquid, classifyWaterScene } from '../src/features/water/waterScene.ts';
import { cameraPhotoComment } from '../src/features/water/waterCameraCopy.ts';

const water = [0.96, 0.01, 0.02, 0.01];
const hidden = [0.01, 0.96, 0.01, 0.02];
const other = [0.01, 0.01, 0.96, 0.02];
const noContainer = [0.01, 0.01, 0.02, 0.96];

test('la cabeza de líquidos respeta cuatro clases y se abstiene con baja confianza', () => {
  assert.equal(classifyLiquid(water), 'water');
  assert.equal(classifyLiquid(hidden), 'unseen');
  assert.equal(classifyLiquid(other), 'other');
  assert.equal(classifyLiquid(noContainer), 'no-container');
  assert.equal(classifyLiquid([0.4, 0.3, 0.2, 0.1]), 'uncertain');
  assert.equal(classifyLiquid([NaN, 0, 0, 1]), 'uncertain');
  assert.equal(classifyLiquid([1, 0, 0]), 'uncertain');
});

test('identificar un vaso de agua NO implica detectar a alguien bebiendo', () => {
  assert.deepEqual(classifyWaterScene(0.03, 0.97, water), {
    status: 'rejected',
    scene: 'water-without-drinking',
  });
});

test('una persona bebiendo sin líquido visible conserva confirmación personal', () => {
  assert.deepEqual(classifyWaterScene(0.98, 0.02, hidden), {
    status: 'approved',
    scene: 'drinking-unseen',
  });
  assert.deepEqual(classifyWaterScene(0.98, 0.02, other), {
    status: 'uncertain',
    scene: 'drinking-other',
  });
  assert.deepEqual(classifyWaterScene(0.98, 0.02, noContainer), {
    status: 'uncertain',
    scene: 'drinking-no-container',
  });
});

test('el reconocimiento de agua y acción permite aprobar solo con confirmación posterior', () => {
  assert.deepEqual(classifyWaterScene(0.98, 0.02, water), {
    status: 'approved',
    scene: 'drinking-water',
  });
  assert.deepEqual(classifyWaterScene(0.5, 0.5, water), {
    status: 'uncertain',
    scene: 'inconclusive',
  });
});

test('los globos cambian por tono y planta sin alterar el resultado del modelo', () => {
  const analysis = {
    status: 'rejected',
    scene: 'water-without-drinking',
    message: 'Texto de respaldo',
  };
  const gentle = cameraPhotoComment(analysis, 'gentle', 'sprout');
  const intense = cameraPhotoComment(analysis, 'intense', 'sprout');
  const cactus = cameraPhotoComment(analysis, 'intense', 'cactus');
  assert.notEqual(gentle, intense);
  assert.notEqual(intense, cactus);
  assert.match(gentle, /vaso/i);
  assert.match(
    cameraPhotoComment({ status: 'uncertain', message: 'Respaldo' }, 'medium', 'cactus'),
    /Respaldo/,
  );
});
