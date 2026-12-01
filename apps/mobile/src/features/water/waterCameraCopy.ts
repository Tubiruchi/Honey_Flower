import type { AlertIntensity } from '@honeyflower/contracts';
import type { WaterAnalysis } from './analysis.ts';
import type { WaterScene } from './waterScene.ts';

export type CameraSpecies = 'sprout' | 'cactus';
type ToneMessages = Record<AlertIntensity, string>;
type SpeciesMessages = Record<CameraSpecies, ToneMessages>;

/** Static, reviewed copy. No RAG/LLM or photos sent to a server. */
const messages: Record<WaterScene, SpeciesMessages> = {
  'drinking-water': {
    sprout: {
      gentle: '¡Bien! Parece que estás bebiendo agua. Confirma cuánto tomaste.',
      medium: 'Mira nada más, ¡agua y todo! Confirma cuánto bebiste.',
      intense: '¡Milagro botánico! Parece agua de verdad. Ahora dime cuánta bebiste.',
    },
    cactus: {
      gentle: '¡Qué alivio! Parece que estás tomando agua. Confirma tu cantidad.',
      medium: '¡Un oasis ante mis ojos! Parece agua; dime cuánto bebiste.',
      intense: '¡El gran acto de la hidratación! Parece agua. Confirma la cantidad.',
    },
  },
  'drinking-unseen': {
    sprout: {
      gentle: 'No distingo qué estás tomando, pero confiaré en ti. Confirma si fue agua.',
      medium: 'No alcanzo a ver qué bebes, pero te creeré... por ahora. ¿Era agua?',
      intense: 'No veo el líquido. Te daré el beneficio de la duda... esta vez. ¿Fue agua?',
    },
    cactus: {
      gentle: 'No distingo el líquido, pero te doy mi confianza. Confirma si fue agua.',
      medium: '¡Qué misterio! No veo qué bebes, pero confiaré en ti... por ahora.',
      intense: '¡Bebida invisible, drama total! Confiaré en ti... por esta ocasión.',
    },
  },
  'drinking-other': {
    sprout: {
      gentle: 'Veo que bebes, pero parece otro líquido. Confirma solo si fue agua.',
      medium: 'Sí, estás bebiendo... pero eso no parece agua. Revisa tu registro.',
      intense: '¡Te vi beber, pero no me vendas otra bebida como agua! Confírmalo.',
    },
    cactus: {
      gentle: 'Parece otra bebida. Si tomaste agua, confírmalo personalmente.',
      medium: '¡Giro inesperado! Estás bebiendo, pero no parece agua. Revísalo.',
      intense: '¡Tragedia en el oasis! Eso parece otra bebida. Confirma si fue agua.',
    },
  },
  'drinking-no-container': {
    sprout: {
      gentle: 'Parece que bebes, pero no distingo el recipiente. Revísalo.',
      medium: '¿Bebiendo sin recipiente visible? Confirma si realmente fue agua.',
      intense: '¡Ese recipiente desapareció! Confirma que sí bebiste agua.',
    },
    cactus: {
      gentle: 'Parece que bebes, aunque no veo el recipiente. Confírmalo.',
      medium: '¡El vaso invisible! Revisa si esa toma fue agua.',
      intense: '¡Misterio sin recipiente! Necesito tu confirmación: ¿fue agua?',
    },
  },
  'water-without-drinking': {
    sprout: {
      gentle: 'Sí, parece un vaso con agua, pero necesito verte beber.',
      medium: 'Efectivamente, parece agua... pero el vaso no se la toma solo.',
      intense: '¡Muy bonito el vaso con agua! Ahora falta lo importante: beberla.',
    },
    cactus: {
      gentle: 'Veo un vaso que parece tener agua, pero aún falta beberla.',
      medium: '¡Un oasis en un vaso! Pero necesito ver que tomes el agua.',
      intense: '¡Agua en escena y protagonista ausente! Necesito verte beber.',
    },
  },
  'other-without-drinking': {
    sprout: {
      gentle: 'No te veo beber y el líquido no parece agua. Intenta otra foto.',
      medium: 'Ni veo que bebas ni parece agua. Probemos otra toma.',
      intense: '¡Doble misterio! Ni bebida de agua ni acción de beber. Repite.',
    },
    cactus: {
      gentle: 'No identifico que bebas agua. Puedes tomar otra foto.',
      medium: '¡Un oasis que no era! No te veo beber agua; vuelve a intentar.',
      intense: '¡Drama doble! No parece agua y tampoco te veo beber. Otra toma.',
    },
  },
  'not-drinking': {
    sprout: {
      gentle: 'No logro identificar que estés bebiendo. Intenta otra foto.',
      medium: 'La foto no me convence: necesito verte beber agua.',
      intense: '¡Un pequeño detalle: falta que bebas! Intenta otra foto.',
    },
    cactus: {
      gentle: 'No te veo beber todavía. Intenta una foto más clara.',
      medium: '¡La escena está incompleta! Necesito ver que bebas.',
      intense: '¡Falta el acto principal! Toma otra foto mientras bebes.',
    },
  },
  inconclusive: {
    sprout: {
      gentle: 'No estoy seguro de lo que ocurre. Revisa tu foto y confirma.',
      medium: 'La foto me dejó con dudas. Revísala antes de confirmar.',
      intense: '¡Un enigma fotográfico! Necesito que revises la toma.',
    },
    cactus: {
      gentle: 'No puedo asegurarlo. Revisa la foto antes de continuar.',
      medium: '¡Qué suspenso! No puedo distinguirlo bien. Revísalo.',
      intense: '¡Un auténtico misterio! Revisa la escena antes de confirmar.',
    },
  },
  'model-unavailable': {
    sprout: {
      gentle: 'No pude analizar la foto. Revísala personalmente.',
      medium: 'Mi ojo digital está descansando. Necesito tu revisión.',
      intense: '¡Se apagó mi visión artificial! Revisa tú la fotografía.',
    },
    cactus: {
      gentle: 'No está disponible el análisis. Necesito tu ayuda.',
      medium: '¡Falló la mirada del oasis! Revisa la foto tú mismo.',
      intense: '¡Drama tecnológico! La visión falló. Necesito tu revisión.',
    },
  },
};

export function cameraPhotoComment(
  analysis: WaterAnalysis,
  tone: AlertIntensity,
  species: CameraSpecies,
): string {
  return analysis.scene ? messages[analysis.scene][species][tone] : analysis.message;
}
