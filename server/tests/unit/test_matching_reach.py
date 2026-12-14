"""Ce qui empêchait 639 publications de trouver leur œuvre.

Les titres cités ici sont **réels** : ils viennent de la file d'attente de
rapprochement en production. Trois défauts, tous de notre côté, et aucun lié
à la qualité des données du flux.
"""

from __future__ import annotations

from anima.ingestion.normalize import normalize_title
from anima.ingestion.parser import default_parser


def test_l_underscore_est_un_espace() -> None:
    """« masou_gakuen_hxh » et « masou gakuen hxh » sont la même œuvre.

    `\\w` inclut l'underscore : la ponctuation était retirée, lui restait, et
    les deux graphies produisaient deux clés distinctes — donc, à terme, deux
    fiches pour une seule série.
    """
    assert normalize_title("Masou_Gakuen_HxH") == normalize_title("Masou Gakuen HxH")
    assert normalize_title("Turn_A_Gundam_I_ _Chikyuukou") == (
        "turn gundam i chikyuukou"
    )


def test_la_barre_oblique_des_groupes_sinophones_separe_les_titres() -> None:
    """Un tiers de la file venait de là.

    Ces groupes publient « 中文名 / Nom latin — 12 ». Seul « | » était reconnu
    comme séparateur : le titre retenu était donc l'ensemble, qui ne
    correspond à aucune œuvre.
    """
    parsed = default_parser.parse(
        "[LoliHouse] 关于我转生变成史莱姆这档事 转生史莱姆日记 / Tensura Nikki - "
        "Tensei Shitara Slime Datta Ken - 12 [WebRip 1080p HEVC-10bit AAC]"
    )

    # Le titre latin passe devant : c'est sous ce nom que l'œuvre est connue
    # de nos alias et de TMDB.
    assert "tensura nikki" in parsed.normalized_title
    assert "关于我转生变成史莱姆这档事" not in parsed.normalized_title


def test_une_barre_oblique_sans_espaces_ne_coupe_pas_le_titre() -> None:
    """« Fate/stay night » et « Re:Zero » n'ont pas à être coupés en deux.

    C'est l'espace autour de la barre qui distingue un séparateur d'une barre
    qui appartient au nom. Sans cette nuance, la correction en aurait cassé
    plus qu'elle n'en réparait.
    """
    parsed = default_parser.parse(
        "[Group] Fate/stay night Unlimited Blade Works - 07 [1080p]"
    )
    assert "fate" in parsed.normalized_title
    assert "stay night" in parsed.normalized_title


def test_le_titre_latin_passe_devant_le_titre_en_ideogrammes() -> None:
    """Nos alias, nos titres canoniques et TMDB s'écrivent en latin.

    Garder le premier segment « parce que le releaser le met en avant » était
    un bon principe, mais il ne range rien quand ce segment est en
    idéogrammes.
    """
    parsed = default_parser.parse(
        "[百冬练习组&LoliHouse] Re:从零开始的异世界生活 / "
        "Re:Zero kara Hajimeru Isekai Seikatsu - 80 [WebRip 1080p HEVC-10bit]"
    )

    assert parsed.normalized_title.startswith("re zero kara hajimeru")


def test_le_titre_en_ideogrammes_reste_un_synonyme() -> None:
    """Le promouvoir ne veut pas dire jeter l'autre.

    Le nom d'origine reste la meilleure clé pour les publications du même
    groupe, et c'est aussi lui qui correspond au titre natif chez TMDB.
    """
    parsed = default_parser.parse(
        "[桜都字幕组] 无职转生 第三季 / Mushoku Tensei III Isekai Ittara Honki Dasu "
        "[10][1080P][简繁内封]"
    )

    assert "mushoku tensei" in parsed.normalized_title
    assert any("无职转生" in s for s in parsed.synonyms)


def test_un_refus_tardif_du_site_ne_jette_pas_la_moisson() -> None:
    """Cent pages lues, la cent-unième refusée : on garde les cent.

    Nyaa cesse de paginer au-delà d'une centaine de pages et répond 403.
    L'erreur remontait jusqu'à l'appelant, qui y voyait un flux injoignable —
    et perdait les 7 500 publications déjà collectées.
    """
    import asyncio

    from anima.core.exceptions import FeedFetchError
    from anima.integrations.nyaa import FeedItem
    from anima.integrations.nyaa_scrape import NyaaScrapeClient

    class _ClientBride(NyaaScrapeClient):
        """Deux pages pleines, puis un refus."""

        async def _get(self, client, url, etag, last_modified):  # type: ignore[no-untyped-def]
            page = int(url.rsplit("p=", 1)[-1])
            if page > 2:
                raise FeedFetchError("Le site a répondu par une erreur (403).")
            return f"<page>{page}</page>", {}

    client = _ClientBride(request_delay_seconds=0)
    appels = {"n": 0}

    def _faux_listing(html: str) -> list[FeedItem]:
        appels["n"] += 1
        page = html.strip("<page>/")
        return [
            FeedItem(
                title=f"[Groupe] Une Œuvre - {page}{i} [1080p]",
                info_hash=f"{page}{i}" * 8,
                magnet_uri="magnet:?xt=urn:btih:" + f"{page}{i}" * 8,
                torrent_url=None,
                external_id=None,
                size_bytes=1,
                seeders=1,
                leechers=0,
                completed=0,
                category=None,
                is_trusted=False,
                is_remake=False,
                published_at=None,
            )
            for i in range(3)
        ]

    import anima.integrations.nyaa_scrape as module

    original = module.parse_listing
    module.parse_listing = _faux_listing
    try:
        resultat = asyncio.run(
            client.fetch_all("https://nyaa.si/?page=rss&u=Groupe", max_pages=10)
        )
    finally:
        module.parse_listing = original

    assert len(resultat.items) == 6, "les pages lues avant le refus sont perdues"


def test_un_refus_des_la_premiere_page_reste_une_panne() -> None:
    """Là, il n'y a rien à sauver — et le silence ferait passer une source
    cassée pour une source vide."""
    import asyncio

    import pytest

    from anima.core.exceptions import FeedFetchError
    from anima.integrations.nyaa_scrape import NyaaScrapeClient

    class _ClientMuet(NyaaScrapeClient):
        async def _get(self, client, url, etag, last_modified):  # type: ignore[no-untyped-def]
            raise FeedFetchError("Le site a répondu par une erreur (403).")

    with pytest.raises(FeedFetchError):
        asyncio.run(
            _ClientMuet(request_delay_seconds=0).fetch_all(
                "https://nyaa.si/?page=rss&u=Groupe", max_pages=10
            )
        )


def test_une_etiquette_technique_ne_devient_jamais_un_alias() -> None:
    """« 1080p » s'était fait enregistrer comme titre d'une œuvre.

    Le prix est élevé : un alias est unique dans toute la base. La première
    publication qui écrit « 1080p » se l'approprie pour toutes les autres, et
    tout ce qui porte ensuite cette mention se range sous la même fiche.
    """
    from anima.ingestion.matcher import _est_du_bruit_technique

    for bruit in ("1080p", "8bit", "mp4", "bdmv extendable", "html5 compat", "x265 flac"):
        assert _est_du_bruit_technique(bruit), bruit


def test_un_vrai_titre_qui_contient_un_mot_technique_survit() -> None:
    """La règle porte sur la totalité du libellé, jamais sur un mot isolé.

    Sans cette nuance, la garde couperait plus de vrais titres qu'elle
    n'écarterait de bruit.
    """
    from anima.ingestion.matcher import _est_du_bruit_technique

    for titre in ("bit player", "raw hero", "complete moon", "final fantasy"):
        assert not _est_du_bruit_technique(titre), titre


def test_le_sous_titre_est_retire_pour_une_seconde_tentative() -> None:
    """« Série - Sous-titre » ne rend rien chez TMDB ; « Série » rend la série.

    Les groupes accolent volontiers un nom d'arc ou d'OAV au nom de l'œuvre.
    Cherchée entière, la chaîne ne rendait **aucun candidat** — pas un
    mauvais, aucun.
    """
    from anima.ingestion.matcher import _titres_raccourcis

    assert _titres_raccourcis(
        ["Kenichi The Mightiest Disciple - The Attack of Darkness"]
    ) == ["Kenichi The Mightiest Disciple"]
    assert _titres_raccourcis(["Fate/stay night: Unlimited Blade Works"]) == [
        "Fate/stay night"
    ]


def test_un_tiret_sans_espaces_appartient_au_nom() -> None:
    """« Yoroi-Shinden » ne se raccourcit pas en « Yoroi »."""
    from anima.ingestion.matcher import _titres_raccourcis

    assert _titres_raccourcis(["Yoroi-Shinden Samurai Troopers"]) == []
    assert _titres_raccourcis(["Re:Zero kara Hajimeru Isekai Seikatsu"]) == []


def test_rien_a_raccourcir_ne_coute_aucun_appel() -> None:
    """Le rattrapage ne doit peser que sur les cas qui échouaient déjà."""
    from anima.ingestion.matcher import _titres_raccourcis

    assert _titres_raccourcis(["Ginga e Kickoff", "One Piece"]) == []


def test_une_plateforme_n_est_ni_un_synonyme_ni_une_requete() -> None:
    """« (CR) » disait d'où vient le fichier, pas comment s'appelle l'œuvre.

    Il finissait pourtant envoyé à TMDB comme terme de recherche — et « CR »
    y rend Sailor Moon Crystal.
    """
    parsed = default_parser.parse(
        "Shin no Nakama S01 VOSTFR 1080p WEB x264 AAC -Tsundere-Raws (CR)"
    )

    assert "CR" not in parsed.synonyms
    assert all(t.strip().lower() != "cr" for t in parsed.tmdb_query_titles)


def test_un_desaccord_de_format_departage_mais_ne_refuse_pas() -> None:
    """Une déduction ne doit pas annuler une observation.

    « Mieruko chan (2025) » n'a pas de marqueur d'épisode : le parseur en
    déduit un film. Face à « Mieruko-chan », série, le titre correspond
    pourtant **mot pour mot** — et le malus de format faisait tomber cette
    égalité de 1,0 à 0,8, sous un seuil fixé à 0,86.
    """
    from anima.core.config import Settings
    from anima.ingestion.matcher import AnimeMatcher
    from anima.integrations.tmdb import TmdbMedia

    reglages = Settings(
        database_url="postgresql+asyncpg://x/y",
        database_direct_url="postgresql+asyncpg://x/y",
        redis_url="redis://x",
    )
    matcher = AnimeMatcher.__new__(AnimeMatcher)
    matcher._settings = reglages  # type: ignore[attr-defined]

    parsed = default_parser.parse(
        "Mieruko chan (2025) 1080p WEB H.264 E-AC-3 -Tsundere-Raws (AMZN)"
    )
    def _fiche(tmdb_id: int, format_: str) -> TmdbMedia:
        return TmdbMedia(
            tmdb_id=tmdb_id,
            media_type="tv",
            mal_id=None,
            title_romaji="Mieruko-chan",
            title_english="Mieruko-chan",
            title_native="見える子ちゃん",
            format=format_,
            genres=["Animation"],
        )

    serie = _fiche(121078, "TV")

    note = matcher._similarity(parsed, serie)
    assert note >= reglages.tmdb_match_threshold, note

    # Le malus continue pourtant de classer : à titre égal, la fiche du bon
    # format passe devant.
    film = _fiche(999, "MOVIE")
    assert matcher._similarity(parsed, film) > note


def test_une_release_qui_annonce_ses_episodes_ne_devient_pas_un_film() -> None:
    """« Followers S01 » s'était rangé sous un film homonyme.

    C'est le revers de l'adoucissement précédent : appliqué sans distinction,
    il laissait passer une vraie contradiction. Une release qui écrit « S01 »
    **affirme** avoir des épisodes ; la rapprocher d'un film n'est pas une
    hésitation de format, c'est une erreur.
    """
    from anima.core.config import Settings
    from anima.ingestion.matcher import AnimeMatcher
    from anima.integrations.tmdb import TmdbMedia

    reglages = Settings(
        database_url="postgresql+asyncpg://x/y",
        database_direct_url="postgresql+asyncpg://x/y",
        redis_url="redis://x",
    )
    matcher = AnimeMatcher.__new__(AnimeMatcher)
    matcher._settings = reglages  # type: ignore[attr-defined]

    parsed = default_parser.parse(
        "Followers S01 MULTi 1080p NF WEB-DL DDP5.1 x264-Tsundere-Raws (VF)"
    )
    film = TmdbMedia(
        tmdb_id=737525,
        media_type="tv",
        mal_id=None,
        title_romaji="Followers",
        title_english="Followers",
        title_native="Followers",
        format="MOVIE",
        genres=["Animation"],
    )

    assert matcher._similarity(parsed, film) < reglages.tmdb_match_threshold
