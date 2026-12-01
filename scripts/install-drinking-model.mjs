#!/usr/bin/env node
// From repository root: node scripts/install-drinking-model.mjs /path/to/mobilenet_doble.onnx
import { copyFileSync, mkdirSync, readFileSync, statSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { resolve, dirname } from 'node:path';

const expectedBytes = 8_899_272;
const expectedSha256 = '95e785a98b7278206808a5f180bb549d9c40abdaeaf7e61b838ab7a87f545d27';
const source = process.argv[2];
if (!source) {
  console.error('Uso: node scripts/install-drinking-model.mjs <ruta/mobilenet_doble.onnx>');
  process.exit(2);
}
const input = resolve(source);
const output = resolve('apps/mobile/android/app/src/main/assets/mobilenet_doble.onnx');
const size = statSync(input).size;
const hash = createHash('sha256').update(readFileSync(input)).digest('hex');
if (size !== expectedBytes || hash !== expectedSha256) {
  console.error('El archivo ONNX no coincide con el modelo de la prueba.');
  console.error('Bytes recibidos:', size, 'SHA256:', hash);
  process.exit(1);
}
mkdirSync(dirname(output), { recursive: true });
copyFileSync(input, output);
console.log('Modelo verificado e instalado:', output);
console.log('SHA256:', hash);
