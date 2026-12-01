/**
 * Sineta de mudança de status: "plim-plim" gerado pela Web Audio API (sem arquivo).
 * O navegador só libera som depois de um toque/clique na página; até lá, fica calada.
 * Qualquer falha é engolida: som nunca pode atrapalhar o pedido.
 */
let contexto: AudioContext | null = null;
let armado = false;

function obterContexto(): AudioContext | null {
  if (typeof window === "undefined") {
    return null;
  }

  const Ctor = window.AudioContext ?? (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext;

  if (!Ctor) {
    return null;
  }

  contexto ??= new Ctor();
  return contexto;
}

/** Libera o som no primeiro toque, clique ou tecla do usuário. */
export function armarSineta() {
  if (armado || typeof window === "undefined") {
    return;
  }

  armado = true;
  const liberar = () => {
    try {
      void obterContexto()?.resume();
    } catch {
      /* sem som */
    }
  };

  for (const evento of ["pointerdown", "keydown", "touchstart"]) {
    window.addEventListener(evento, liberar, { passive: true });
  }
}

export function tocarSineta() {
  try {
    const audio = obterContexto();

    if (!audio) {
      return;
    }

    if (audio.state === "suspended") {
      void audio.resume().catch(() => undefined);
    }

    const inicio = audio.currentTime + 0.02;

    // Dois toques de sino: nota alta e depois a quinta abaixo, com decaimento suave.
    [
      { freq: 1318.5, em: 0 },
      { freq: 987.8, em: 0.28 },
    ].forEach(({ freq, em }) => {
      const t = inicio + em;
      const volume = audio.createGain();
      volume.gain.setValueAtTime(0.0001, t);
      volume.gain.exponentialRampToValueAtTime(0.5, t + 0.01);
      volume.gain.exponentialRampToValueAtTime(0.0001, t + 1.2);
      volume.connect(audio.destination);

      for (const [mult, peso] of [
        [1, 1],
        [2.76, 0.25],
      ]) {
        const osc = audio.createOscillator();
        const g = audio.createGain();
        osc.type = "sine";
        osc.frequency.setValueAtTime(freq * mult, t);
        g.gain.value = peso;
        osc.connect(g);
        g.connect(volume);
        osc.start(t);
        osc.stop(t + 1.25);
      }
    });
  } catch {
    /* sem som */
  }
}
