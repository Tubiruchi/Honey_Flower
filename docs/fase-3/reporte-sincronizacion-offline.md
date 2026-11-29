# Reporte de incidencia HF-SYNC-01 — sincronización de ciclos Offline-First

Fecha: 29 de noviembre de 2026. Rama: `avance3-v0.8.0`. Pull request: [#1](https://github.com/Tubiruchi/Honey_Flower/pull/1).

## Resumen y evidencia

SQLite sigue siendo la fuente inmediata de datos. La outbox persiste operaciones y Supabase las valida cuando existe conexión. No se cambia la regla de siete días ni la arquitectura. Abrir un ciclo local no genera una operación remota; el servidor infería su inicio a partir de la confirmación del primer hábito, que podía ocurrir horas después.

Se encontraron una operación de inicio aplicada y dos registros en conflicto `day-closed`, sin eventos canónicos. El ciclo del servidor comenzó el 11 de noviembre (UTC) y venció el 18. El primer registro rechazado se creó el 23 de noviembre a las 03:25 UTC, mientras que su día local comenzó el 22 a las 04:41 UTC. El segundo también tenía un inicio de día anterior a su confirmación. No es un error de conexión: el procesador usaba `committed_at` para abrir un ciclo y luego exigía igualdad exacta de `dayStart`. El conflicto revertía la apertura. Se comprobó que el cuerpo SQL desplegado coincidía con la migración original.

## Solución

- Las nuevas operaciones distintas de `start` incluyen `cycle_starts`: aperturas locales hasta la confirmación, en milisegundos UTC. No se introduce una nueva clase de operación ni se modifica el esquema SQLite.
- El procesador valida el historial bajo el bloqueo de revisión existente. No se permite reescribir ciclos confirmados. Solo añade aperturas posteriores al vencimiento previo, no futuras, y exige que el último ciclo abarque la operación.
- Reutiliza el procesador de apertura y puntuación del servidor, mantiene la regla `day-closed`, la validación de fotografías, horarios, duplicados y permisos. Un historial incompatible devuelve `stale-cycle` y revierte cualquier cambio.
- Los envíos ya encolados mantienen sus bytes originales para preservar idempotencia, incluso tras una actualización. El campo es opcional para clientes anteriores, que conservan su comportamiento anterior.
- El historial permite recuperar varias aperturas sin enviar hábitos intermedios. La limitación de 4096 ciclos por operación evita entradas sin límite.

## Archivos

| Archivo                                                              | Propósito                                                    |
| -------------------------------------------------------------------- | ------------------------------------------------------------ |
| `apps/mobile/src/shared/data/sync/model.ts`                          | Contrato aditivo.                                            |
| `apps/mobile/src/shared/data/sync/outbox.ts`                         | Historial local e identidad de operaciones encoladas.        |
| `apps/mobile/tests/local-sync.test.mjs`                              | Regresión de ciclo nuevo y compatibilidad con cola anterior. |
| `supabase/migrations/20261129194613_align_offline_cycle_history.sql` | Validación de ciclos y regresión transaccional.              |
| `supabase/tests/offline_cycle_history.sql`                           | Caso repetible con fixtures revertidos.                      |

## Verificación

- Primer intento de migración: falló la inicialización de fechas del caso de prueba por desbordamiento de enteros de 32 bits. Corregido usando bigint.
- Migración aplicada en Supabase: `20261129194613`. Su regresión crea un usuario sintético, comprueba dos aperturas sucesivas, un hábito confirmado horas después, su proyección en el ciclo correcto y el rechazo de un historial divergente. Todos los fixtures se revierten; un error de aserción impide aplicar la migración.
- Primera ejecución de CI del commit de corrección: TypeScript y ESLint aprobados; Prettier detectó formato incorrecto en dos archivos. Se ajusta el formato sin cambiar la lógica. La siguiente ejecución, [CI 46303778205](https://github.com/Tubiruchi/Honey_Flower/actions/runs/46303778205), aprobó 215 pruebas de Node, 439 de Storybook y ambas compilaciones.
- El 29 de noviembre se comprobó en Android físico la persistencia de 500 ml sin red y la sincronización al reconectar, además de la recepción de `cycle_starts`. Las diez peticiones Postman devolvieron los cuerpos esperados. Véase [cierre y evidencias](cierre-avance3.md).
- Pendientes: transición después de ausencia prolongada en Android físico, reconciliación multidispositivo y evidencia de todas las aserciones de Postman. No se han recuperado ni reenviado los dos recibos históricos en conflicto. Se conservan como auditoría. Una APK anterior no genera el nuevo campo.
- La prueba SQL no sustituye una prueba de extremo a extremo ni de varios dispositivos físicos.

## Aceptación manual

Con una cuenta de prueba, abrir la app tras vencer el ciclo anterior sin Internet, registrar agua cumpliendo la verificación, cerrar y reabrir, reconectar y comprobar que el ciclo canónico inicia en la fecha local y que el hábito existe una sola vez. Repetir con segundo dispositivo y verificar la reconciliación de un historial incompatible. Guardar evidencias sin credenciales ni datos personales.

## Bitácora

1. Diagnóstico: fechas y recibos del servidor, comparación con GitHub.
2. Corrección: contrato aditivo, protección de operaciones inmutables, validación del historial.
3. Pruebas: regresión SQLite y regresión SQL con reversión de fixtures.
4. Integración: conservar main y el tag original, mantener PR abierto hasta cerrar validaciones.
