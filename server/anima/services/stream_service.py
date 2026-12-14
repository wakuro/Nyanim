"""Préparation d'un flux lisible à partir d'un torrent.

mpv, le moteur du lecteur, ne sait pas résoudre un lien ``magnet:``. La
passerelle (``server/streamer``) rejoint l'essaim et expose le fichier vidéo
en HTTP ; ce service est le trait d'union entre elle et l'API.

Deux choses ne transitent **pas** par ici :

* la vidéo elle-même — le lecteur appelle la passerelle en direct, sinon
  chaque lecture immobiliserait un worker et doublerait la bande passante
  consommée par le NAS ;
* le moindre transcodage — mpv lit nativement le MKV, le H.264 et le HEVC.
"""

from __future__ import annotations

import hashlib
import hmac
import re
import time

import httpx
from pydantic import ValidationError

from anima.core.config import Settings
from anima.schemas.catalog import StreamChoices


class StreamPreparationError(RuntimeError):
    """La passerelle n'a pas pu préparer le torrent."""


class SourcePreparationError(StreamPreparationError):
    """Une autre release est susceptible de fonctionner."""


class FileSelectionRequiredError(StreamPreparationError):
    def __init__(self, choices: StreamChoices) -> None:
        super().__init__("Sélectionnez le fichier de cet épisode.")
        self.files = choices.model_dump()["files"]


class StreamService:
    def __init__(self, settings: Settings) -> None:
        self._settings = settings

    def _hmac(self, payload: str) -> str:
        secret = self._settings.streamer_secret or ""
        return hmac.new(secret.encode(), payload.encode(), hashlib.sha256).hexdigest()

    def _sign(self, info_hash: str, expires_at: int) -> str:
        return self._hmac(f"{info_hash}.{expires_at}")

    def _prepare_signature(self, magnet_uri: str) -> str:
        """Autorisation de la **préparation**, distincte de celle de lecture.

        Signer le seul chemin de lecture ne suffisait pas : c'est
        ``POST /streams`` qui fait rejoindre un essaim à la passerelle et y
        télécharger des gigaoctets. Laissé ouvert — et il l'était, mesuré en
        production — il faisait du NAS un téléchargeur BitTorrent public.

        L'API est le seul appelant légitime de cette route, et la seule à
        authentifier ; elle le prouve par cette signature, valable quelques
        minutes seulement — le temps d'un appel interne, pas d'une session.
        """
        expires_at = int(time.time()) + 300
        return f"{expires_at}.{self._hmac(f'{magnet_uri}.{expires_at}')}"

    async def prepare(
        self,
        magnet_uri: str,
        *,
        position: float | None = None,
        season: int | None = None,
        episode: int | None = None,
        absolute: int | None = None,
        file_index: int | None = None,
    ) -> dict[str, object]:
        """Demande à la passerelle de rejoindre l'essaim, puis signe l'URL.

        L'attente est longue à dessein : récupérer les métadonnées d'un
        magnet suppose de trouver un pair, ce qui prend parfois des dizaines
        de secondes sur un essaim clairsemé. Échouer au bout de cinq
        secondes donnerait un lecteur qui ne démarre jamais sur les œuvres
        les moins suivies.

        ``position`` est une fraction du fichier, entre 0 et 1 : la passerelle
        l'ajoute à son préchauffage pour que l'essaim cherche le point de
        reprise *avant* que mpv ne le réclame. Seules les coordonnées du
        fichier et le magnet sont signés, pas la position de reprise.
        """
        corps: dict[str, object] = {"magnet": magnet_uri}
        target = {
            "season": season,
            "episode": episode,
            "absolute": absolute,
            "fileIndex": file_index,
        }
        corps.update({key: value for key, value in target.items() if value is not None})
        signed = magnet_uri
        if len(corps) > 1:
            signed += "|" + "|".join("" if n is None else str(n) for n in target.values())
        if position is not None:
            corps["position"] = position

        try:
            async with httpx.AsyncClient(timeout=httpx.Timeout(55.0, connect=5.0)) as client:
                response = await client.post(
                    f"{self._settings.streamer_url.rstrip('/')}/streams",
                    json=corps,
                    headers={"X-Anima-Signature": self._prepare_signature(signed)},
                )
        except httpx.HTTPError as exc:  # réseau, DNS, passerelle éteinte
            raise StreamPreparationError("Le service de lecture est injoignable.") from exc

        if response.status_code == 409:
            try:
                choices = StreamChoices.model_validate_json(response.content)
            except ValidationError as exc:
                raise StreamPreparationError("Liste de fichiers invalide.") from exc
            raise FileSelectionRequiredError(choices)
        if response.status_code in (400, 422):
            raise SourcePreparationError("La source est indisponible ou ambiguë.")
        if response.status_code != 200:
            raise StreamPreparationError("Le service de lecture est momentanément indisponible.")

        invalid_response = "Le service de lecture a répondu de façon inattendue."
        try:
            payload = response.json()
        except ValueError as exc:
            raise StreamPreparationError(invalid_response) from exc
        info_hash = None
        if isinstance(payload, dict):
            info_hash = payload.get("info_hash") or payload.get("infoHash")
        if not isinstance(info_hash, str) or re.fullmatch(r"[0-9a-f]{40}", info_hash) is None:
            raise StreamPreparationError(invalid_response)

        expires_at = int(time.time()) + self._settings.streamer_token_ttl_seconds
        path = info_hash
        if signed != magnet_uri:
            index = payload.get("fileIndex")
            if (
                type(index) is not int
                or index < 0
                or (file_index is not None and index != file_index)
            ):
                raise StreamPreparationError(invalid_response)
            path = f"{info_hash}/{index}"
        token = f"{expires_at}.{self._sign(path, expires_at)}"

        base = (self._settings.streamer_public_url or self._settings.streamer_url).rstrip("/")
        return {
            "url": f"{base}/streams/{path}?token={token}",
            "info_hash": info_hash,
            "file_name": payload.get("name"),
            "size_bytes": payload.get("length"),
            "expires_at": expires_at,
        }
