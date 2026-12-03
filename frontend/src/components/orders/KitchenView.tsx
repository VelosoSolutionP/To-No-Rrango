"use client";

import { useEffect, useState } from "react";
import { api } from "@/lib/api";

/** Live images of the kitchen while the order is being made. Shows nothing if the store's camera is not sending. */
export function KitchenView({ code }: { code: string }) {
  const [image, setImage] = useState<string | null>(null);

  useEffect(() => {
    let stopped = false;
    let timer = 0;
    let shown: string | null = null;

    async function load() {
      if (document.visibilityState === "visible") {
        try {
          const response = await fetch(api.kitchenCameraUrl(code), { cache: "no-store" });

          if (response.status === 200) {
            const next = URL.createObjectURL(await response.blob());

            if (stopped) {
              URL.revokeObjectURL(next);
              return;
            }

            if (shown) URL.revokeObjectURL(shown);
            shown = next;
            setImage(next);
          } else if (response.status === 204) {
            setImage(null);
          }
        } catch {
          // Sem rede por um instante: tenta de novo no próximo ciclo.
        }
      }

      if (!stopped) timer = window.setTimeout(load, 3000);
    }

    void load();

    return () => {
      stopped = true;
      window.clearTimeout(timer);
      if (shown) URL.revokeObjectURL(shown);
    };
  }, [code]);

  if (!image) return null;

  return (
    <section className="tracking-card kitchen-view">
      <h2>📹 Cozinha agora</h2>
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img alt="Imagem ao vivo da cozinha" src={image} />
      <p className="muted">Imagem atualizada a cada poucos segundos, enquanto seu pedido está em preparo. Sem som e sem gravação.</p>
    </section>
  );
}
