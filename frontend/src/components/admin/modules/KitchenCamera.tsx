"use client";

import { useEffect, useRef, useState } from "react";
import type { AdminHttp } from "@/lib/admin-api";
import { useLoad } from "./shared";

interface CameraSettings {
  isEnabled: boolean;
  teamInformed: boolean;
}

/** One image every few seconds: light enough for any internet, and nothing is recorded. */
const EVERY_MS = 3000;
const WIDTH = 640;

/** The description shown before anyone turns the camera on. */
const REQUIREMENT =
  "Só funciona se a loja tiver um aparelho de vídeo que dê para conectar: celular, tablet ou notebook com câmera, ou uma webcam USB ligada num computador. Câmera de segurança (DVR ou IP) não conecta direto.";

export function KitchenCamera({ canManage, establishmentId, http }: { canManage: boolean; establishmentId: string; http: AdminHttp }) {
  const base = `/establishments/${establishmentId}/kitchen-camera`;
  const current = useLoad(() => http.get<CameraSettings>(base), [base]);
  const [agreed, setAgreed] = useState(false);
  const [live, setLive] = useState(false);
  const [devices, setDevices] = useState<MediaDeviceInfo[]>([]);
  const [deviceId, setDeviceId] = useState("");
  const [error, setError] = useState<string | null>(null);
  const video = useRef<HTMLVideoElement>(null);
  const client = useRef(http);
  client.current = http;
  const enabled = current.data?.isEnabled ?? false;

  useEffect(() => {
    if (!live || !enabled) return;
    let stopped = false;
    let stream: MediaStream | null = null;
    let timer = 0;
    const canvas = document.createElement("canvas");

    async function send() {
      const source = video.current;

      if (source && source.videoWidth > 0) {
        canvas.width = WIDTH;
        canvas.height = Math.round((source.videoHeight / source.videoWidth) * WIDTH);
        canvas.getContext("2d")?.drawImage(source, 0, 0, canvas.width, canvas.height);
        const image = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, "image/jpeg", 0.6));

        if (image && !stopped) {
          try {
            await client.current.upload(`${base}/frame`, image);
            setError(null);
          } catch (reason) {
            setError(reason instanceof Error ? reason.message : "A imagem não chegou ao servidor.");
          }
        }
      }

      if (!stopped) timer = window.setTimeout(send, EVERY_MS);
    }

    async function start() {
      try {
        if (!navigator.mediaDevices?.getUserMedia) throw new Error("sem câmera");
        stream = await navigator.mediaDevices.getUserMedia({
          audio: false,
          video: deviceId ? { deviceId: { exact: deviceId } } : { facingMode: "environment" },
        });

        if (stopped) {
          stream.getTracks().forEach((track) => track.stop());
          return;
        }

        if (video.current) {
          video.current.srcObject = stream;
          await video.current.play().catch(() => undefined);
        }

        setDevices((await navigator.mediaDevices.enumerateDevices()).filter((device) => device.kind === "videoinput"));
        void send();
      } catch {
        setError("Não consegui abrir a câmera. Conecte o aparelho e permita o uso da câmera no navegador.");
        setLive(false);
      }
    }

    void start();

    return () => {
      stopped = true;
      window.clearTimeout(timer);
      stream?.getTracks().forEach((track) => track.stop());
    };
  }, [live, enabled, deviceId, base]);

  if (!current.data) return null;

  async function save(isEnabled: boolean) {
    setError(null);

    try {
      await http.put(base, { isEnabled, teamInformed: agreed });
      if (!isEnabled) setLive(false);
      await current.reload();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : "Não foi possível salvar.");
    }
  }

  if (!enabled && !canManage) return null;

  return (
    <details className="card kitchen-camera" open={live || undefined}>
      <summary>
        📹 Câmera da cozinha para o cliente (opcional) · {live ? "transmitindo" : enabled ? "ativada, câmera parada" : "desativada"}
      </summary>
      <p>
        O cliente vê imagens da cozinha, atualizadas a cada poucos segundos, somente enquanto o pedido dele está <strong>em preparo</strong>.
        Sem som e sem gravação.
      </p>
      <p><strong>Requisito:</strong> {REQUIREMENT}</p>
      {error ? <p className="form-error">{error}</p> : null}
      {!enabled ? (
        <>
          {!current.data.teamInformed ? (
            <label className="kitchen-camera-agree">
              <input checked={agreed} onChange={(event) => setAgreed(event.target.checked)} type="checkbox" />
              Avisei a equipe da cozinha sobre a câmera e vou deixar um aviso visível no local.
            </label>
          ) : null}
          <button className="primary-button" disabled={!current.data.teamInformed && !agreed} onClick={() => void save(true)} type="button">
            Tenho o aparelho, ativar
          </button>
        </>
      ) : (
        <>
          <div className="kitchen-camera-tools">
            <button className="primary-button" onClick={() => setLive((value) => !value)} type="button">
              {live ? "Parar câmera" : "Ligar a câmera deste aparelho"}
            </button>
            {devices.length > 1 ? (
              <select aria-label="Qual câmera" onChange={(event) => setDeviceId(event.target.value)} value={deviceId}>
                <option value="">Câmera principal</option>
                {devices.map((device, index) => <option key={device.deviceId} value={device.deviceId}>{device.label || `Câmera ${index + 1}`}</option>)}
              </select>
            ) : null}
            {canManage ? <button className="secondary-button" onClick={() => void save(false)} type="button">Desativar na loja</button> : null}
          </div>
          <p className="muted">A transmissão continua enquanto a tela Cozinha estiver aberta e visível neste aparelho.</p>
        </>
      )}
      {live ? <video autoPlay className="kitchen-camera-preview" muted playsInline ref={video} /> : null}
    </details>
  );
}
