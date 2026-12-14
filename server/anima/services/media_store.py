"""Rapatriement des illustrations choisies à la main.

Pourquoi ne pas tout télécharger
--------------------------------
TMDB publie couramment quarante affiches et autant de bannières par œuvre, en
pleine résolution — deux à quatre mégaoctets pièce. Tout rapatrier ferait
plusieurs dizaines de gigaoctets pour un catalogue de quelques centaines de
titres, dont on n'afficherait jamais que deux images par fiche.

On rapatrie donc **ce qui a été choisi**, et seulement au moment du choix.
Le sélecteur, lui, montre des miniatures servies par TMDB : elles font une
trentaine de kilo-octets, ne sont regardées qu'une fois, et n'ont aucune
raison d'encombrer le disque.

Ce que le téléchargement achète
-------------------------------
Une image corrigée à la main est un choix qu'on ne veut pas voir disparaître
parce que TMDB a retiré le fichier ou changé de chemin. Une fois copiée chez
nous, elle ne dépend plus que de nous.

Le nom du fichier est dérivé du chemin TMDB : deux comptes qui retiennent la
même affiche partagent le même fichier, et re-choisir une image déjà
rapatriée ne coûte rien.
"""

from __future__ import annotations

import asyncio
import hashlib
import logging
from pathlib import Path
from tempfile import NamedTemporaryFile

import httpx

logger = logging.getLogger(__name__)

#: Qualité rapatriée. La même que celle servie jusqu'ici depuis TMDB : une
#: fiche s'affiche sur un écran de bureau, et une affiche en 342 px de large
#: y est visiblement floue.
_QUALITY = "original"

#: Garde-fou : au-delà, ce n'est plus une illustration mais une erreur — un
#: chemin qui pointe ailleurs, une réponse HTML déguisée.
_MAX_BYTES = 16 * 1024 * 1024

_EXTENSIONS = {"image/jpeg": ".jpg", "image/png": ".png", "image/webp": ".webp"}


class MediaStoreError(RuntimeError):
    """Le fichier n'a pas pu être rapatrié."""


class MediaStore:
    """Copie locale des illustrations retenues."""

    def __init__(self, root: Path, *, base_url: str, tmdb_image_url: str) -> None:
        self._root = root
        self._base_url = base_url.rstrip("/")
        self._tmdb = tmdb_image_url.rstrip("/")

    def public_url(self, name: str) -> str:
        return f"{self._base_url}/{name}"

    def source_url(self, path: str, *, quality: str = _QUALITY) -> str:
        """L'URL TMDB d'une variante — miniature du sélecteur comprise."""
        return f"{self._tmdb}/{quality}{path}"

    async def fetch(self, path: str, *, client: httpx.AsyncClient | None = None) -> str:
        """Rapatrie une variante et rend son URL chez nous.

        Rend l'URL sans rien télécharger si le fichier est déjà là : c'est le
        cas dès qu'on repasse sur un choix qu'on avait déjà fait, ou qu'un
        autre compte a retenu la même affiche.
        """
        if not path.startswith("/"):
            raise MediaStoreError("Chemin d'image invalide.")

        empreinte = _empreinte(path)
        existant = self._existing(empreinte)
        if existant is not None:
            return self.public_url(existant)

        ferme = client is None
        client = client or httpx.AsyncClient(timeout=30)
        try:
            extension, contenu = await self._download(client, path)
        except httpx.HTTPError as exc:
            raise MediaStoreError(f"Téléchargement impossible : {exc}") from exc
        finally:
            if ferme:
                await client.aclose()

        nom = f"{empreinte}{extension}"
        await asyncio.to_thread(self._publish, nom, contenu)
        logger.info("media.fetched", extra={"path": path, "bytes": len(contenu)})
        return self.public_url(nom)

    async def _download(self, client: httpx.AsyncClient, path: str) -> tuple[str, bytearray]:
        # HTTPX lirait le corps entier des 3xx avant de suivre la redirection.
        url = httpx.URL(self.source_url(path))
        for _ in range(4):
            async with client.stream(
                "GET", url, headers={"Accept-Encoding": "identity"}, follow_redirects=False
            ) as response:
                if response.next_request is not None:
                    target = response.next_request.url
                    if (target.scheme, target.netloc) != (url.scheme, url.netloc):
                        raise MediaStoreError("Redirection d'image hors du serveur configuré.")
                    url = target
                    continue
                if response.status_code != 200:
                    raise MediaStoreError(
                        f"TMDB a répondu {response.status_code} pour cette image."
                    )
                if (
                    response.headers.get("content-encoding", "identity").strip().lower()
                    != "identity"
                ):
                    raise MediaStoreError("Encodage d'image non pris en charge.")
                extension = _EXTENSIONS.get(
                    response.headers.get("content-type", "").split(";")[0].strip().lower()
                )
                if extension is None:
                    raise MediaStoreError("Ce fichier n'est pas une image.")
                contenu = bytearray()
                async for bloc in response.aiter_bytes(chunk_size=min(65536, _MAX_BYTES + 1)):
                    if len(contenu) + len(bloc) > _MAX_BYTES:
                        raise MediaStoreError("Image anormalement volumineuse.")
                    contenu.extend(bloc)
                if not contenu:
                    raise MediaStoreError("Image vide.")
                return extension, contenu
        raise MediaStoreError("Trop de redirections pour cette image.")

    def _publish(self, name: str, data: bytearray) -> None:
        # Deux workers peuvent rapatrier le même visuel simultanément.
        self._root.mkdir(parents=True, exist_ok=True)
        path = None
        try:
            with NamedTemporaryFile(dir=self._root, suffix=".part", delete=False) as temp:
                path = Path(temp.name)
                temp.write(data)
            path.replace(self._root / name)
        finally:
            if path is not None:
                path.unlink(missing_ok=True)

    @staticmethod
    def is_copy_of(url: str | None, path: str) -> bool:
        """``url`` montre-t-elle la variante TMDB ``path`` ?

        Deux formes à reconnaître : la copie rapatriée, nommée d'après
        l'empreinte du chemin, et l'URL TMDB elle-même — celle du catalogue,
        quelle qu'en soit la qualité demandée. Rien d'autre ne relie une
        image retenue à la vignette qui a servi à la choisir.
        """
        if not url:
            return False
        nom = url.rsplit("/", 1)[-1].split(".", 1)[0]
        return nom == _empreinte(path) or url.endswith(path)

    def tmdb_path(self, url: str | None) -> str | None:
        """Le chemin TMDB d'une URL TMDB — « …/original/abc.jpg » → « /abc.jpg ».

        ``None`` pour tout le reste, copies rapatriées comprises : leur nom
        est une empreinte, dont on ne remonte pas au chemin d'origine.
        """
        prefixe = f"{self._tmdb}/"
        if not url or not url.startswith(prefixe):
            return None
        _, _, chemin = url[len(prefixe) :].partition("/")
        return f"/{chemin}" if chemin else None

    def _existing(self, empreinte: str) -> str | None:
        for extension in _EXTENSIONS.values():
            if (self._root / f"{empreinte}{extension}").exists():
                return f"{empreinte}{extension}"
        return None


def _empreinte(path: str) -> str:
    """Nom de la copie locale d'un chemin TMDB, sans extension."""
    return hashlib.sha256(path.encode()).hexdigest()[:32]
