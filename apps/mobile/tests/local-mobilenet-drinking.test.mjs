import test from 'node:test';
import assert from 'node:assert/strict';
import { decideDrinking, DRINKING_ANALYZER_ID } from '../src/features/water/drinkingDecision.ts';

test('el clasificador binario usa SI en índice 0 y NO en índice 1', () => {
  assert.equal(decideDrinking(0.94, 0.06), 'approved');
  assert.equal(decideDrinking(0.04, 0.96), 'rejected');
  assert.match(DRINKING_ANALYZER_ID, /mobilenetv2-drinking/);
});

test('la abstención del entrenamiento requiere confianza y margen conservadores', () => {
  assert.equal(decideDrinking(0.64, 0.36), 'uncertain');
  assert.equal(decideDrinking(0.51, 0.49), 'uncertain');
  assert.equal(decideDrinking(0.65, 0.35), 'approved');
  assert.equal(decideDrinking(0.35, 0.65), 'rejected');
});

test('nunca aprueba un resultado inválido o un tensor malformado', () => {
  for (const [yes, no] of [
    [NaN, 1],
    [Infinity, 0],
    [-0.1, 1.1],
    [1.2, -0.2],
    [0.9, 0.9],
    [0, 0],
  ])
    assert.equal(decideDrinking(yes, no), 'uncertain');
});
