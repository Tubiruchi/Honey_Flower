# Cierre técnico — HoneyFlower, fase 3

Fecha de verificación: 29 de noviembre de 2026 (America/Cancun). Periodo de la actividad: 11 al 22 de noviembre de 2026. Esta bitácora registra verificaciones posteriores al cierre del periodo; no acredita una entrega puntual.

Código probado: `ab2c5aa8376e324312477922a1e43a02b8e8b6ae`, rama `avance3-v0.8.0`. Versión de aplicación: `0.8.0-avance3`. [PR de integración](https://github.com/Tubiruchi/Honey_Flower/pull/1).

## 1. Matriz de requisitos

- Backend: Supabase Auth y Data API sobre PostgreSQL, nueve tablas públicas con RLS, migraciones y procesamiento transaccional de operaciones. Perfiles, metas, horarios, ciclos, eventos y dispositivos persistidos.
- REST: colección exportada con diez peticiones, GET, POST, PUT y DELETE; autenticación y CRUD de instalación temporal, lectura de operaciones y snapshot canónico. Servicio TypeScript modular en `apps/mobile/src/shared/data/sync/supabaseRest.ts`.
- Asincronía y UX: operaciones con Promises/async/await, componentes de spinner, skeleton y avisos/toast, estados de conexión y errores; cobertura de Storybook. No se registró una evaluación visual exhaustiva en el teléfono.
- Offline-First: SQLite nativo, outbox transaccional, identificadores idempotentes y Capacitor Network. Prueba física de registro, persistencia y reconexión aprobada.
- Entregables: README con variables de entorno, colección JSON sin credenciales y repositorio versionado. Guion de demostración al final. La exposición en vivo no se ha realizado.

## 2. Pruebas automatizadas y APK

[GitHub Actions 46303778205](https://github.com/Tubiruchi/Honey_Flower/actions/runs/46303778205), commit indicado arriba: éxito en instalación, tokens, lint, tipos, formato, pruebas y compilaciones.

- Node: 8 pruebas de onboarding y 207 de lógica local, SQLite, REST y sincronización; 215 aprobadas, cero fallidas. Resultados confirmados también en Windows.
- Storybook/Chromium: 81 archivos, 439 pruebas aprobadas en CI.
- Colección: validación estructural de diez peticiones y credenciales vacías.
- SQL: regresión transaccional de historial de ciclos aplicada con la migración `20261129194613`; fixtures revertidos. Se verificaron aperturas sucesivas y rechazo de historial incompatible.
- Android: Node 24.19.0, npm 11.17.0, JDK 21, SDK 36, Gradle 8.14.3; compilación en 2 min 48 s, 280 tareas ejecutadas. APK de depuración firmada con esquema v2 verificado, un firmante.
- Artefacto local: `artifacts/android/HoneyFlower-0.8.0-avance3-prueba.apk`.
- SHA-256 reportado por el script: `f3f2789fd7093ddcff002cdc64c28c9ab30a7ab7eedc86f24121010e9e97ac15`.

La APK no se adjunta a este commit; el script del README permite reconstruirla. El hash identifica la construcción probada, no necesariamente una reconstrucción posterior.

## 3. Evidencia Android y Supabase

Cuenta de prueba nueva, correo confirmado, dispositivo Android identificado con versión 0.8.0-avance3. Modelo y versión del sistema operativo del teléfono no registrados. Horas locales (UTC-5).

1. 16:04: inicio de ciclo y registros de agua, deshacer y eliminar; nueve operaciones aplicadas, revisión 9, cero conflictos, cero ml activos.
2. Sin conexión: dos registros de 250 ml a las 16:09:26 y 16:09:34. El usuario confirmó 500 ml visibles después de cerrar la app y volver a abrirla sin Internet. Consulta remota previa a reconexión: revisión 9, cero ml activos.
3. Reconexión: preferencias pendientes y los dos registros recibidos a las 16:11:26–27. Revisión 12 en servidor y cursor del dispositivo, doce operaciones aplicadas, dos registros activos por 500 ml, sin conflictos ni duplicados.
4. Una alta adicional y su deshacer se aplicaron a las 16:14; la consulta REST posterior devolvió catorce operaciones aplicadas, revisión 14 y los mismos 500 ml activos.
5. Se recibió el campo `cycle_starts` de la corrección en operaciones reales. La prueba física anterior no reproduce el vencimiento semanal.

Fuente: consultas de solo lectura a Supabase y resultados reportados por el operador del teléfono. Se conserva el resumen sin UUID, correo, contraseña, token ni imágenes personales. No se afirma que existan capturas físicas adjuntas.

## 4. Evidencia Postman

Colección: [JSON exportado](../../postman/HoneyFlower-Avance3.postman_collection.json). Ejecución manual individual el 29 de noviembre; Collection Runner no cargó la colección en el entorno utilizado.

1. GET sin sesión: PostgreSQL `42501`, permiso denegado, sin filas privadas.
2. POST iniciar sesión: respuesta con sesión bearer y usuario confirmado.
3. GET usuario actual: identidad coincidente.
4. POST instalación temporal: fila creada con versión `postman-avance3`, revisión 0.
5. GET instalación: misma fila.
6. PUT instalación: versión `postman-avance3-put`, revisión 1.
7. DELETE instalación: devuelve el identificador de la fila eliminada.
8. GET confirmar limpieza: arreglo vacío.
9. GET operaciones propias: catorce operaciones aplicadas, revisiones 1 a 14 y ningún código de fallo.
10. POST snapshot: versión 1, `unchanged=false`, revisión 14, ciclo activo, preferencias, metas, horarios y siete eventos históricos (cinco eliminados, dos activos de 250 ml).

Diez cuerpos de respuesta conformes; no se capturaron los códigos HTTP de cada respuesta ni el panel completo de aserciones. No se declara un resultado de Runner. La colección contiene los scripts para repetir esas comprobaciones. Usar credenciales locales de prueba y eliminar los valores y tokens al terminar; revocar sesiones y cambiar credenciales expuestas durante el ensayo.

## 5. Limitaciones y seguimiento

- Reproducir en un teléfono el cambio de ciclo tras una ausencia prolongada y probar reconciliación multidispositivo; la regresión automatizada local y SQL ya pasó.
- Capturar estados de carga, error, modo offline, reconexión y resultados de las aserciones de Postman, sin datos personales.
- Doce vulnerabilidades moderadas reportadas por npm (sin clasificación de impacto en producción); analizar en fase 4 sin actualizar dependencias a ciegas.
- Optimizar bundle principal (1965.37 kB minificado, 464.43 kB gzip) e imágenes grandes; revisar advertencias Gradle/SDK. No bloquearon la construcción.
- APK de depuración, no distribución firmada de producción. No se han recuperado recibos conflictivos de cuentas anteriores a la corrección.

## 6. Guion de demostración en vivo (22 minutos)

- 0–3 min: objetivo, arquitectura Ionic/SQLite/outbox/Supabase y versión.
- 3–6 min: modelo SQL, tablas, RLS y permisos; mostrar sin datos personales.
- 6–11 min: Postman, denegación anónima, login, CRUD temporal y snapshot. Ocultar tokens y credenciales.
- 11–14 min: Android conectado, registrar agua y mostrar confirmación remota.
- 14–18 min: modo avión sin Wi-Fi ni datos móviles, registrar dos cantidades, cerrar y reabrir; comprobar persistencia y ausencia de cambios en Supabase.
- 18–21 min: reconectar sin intervención manual, comprobar total y revisión en Supabase, ausencia de duplicados.
- 21–22 min: resultados CI, APK, limitaciones y cierre.

Preparar cuenta confirmada, teléfono cargado, conexión disponible, Postman con variables locales y una consulta de solo lectura de respaldo. No alterar el reloj del dispositivo ni presentar registros simulados como evidencia física.
