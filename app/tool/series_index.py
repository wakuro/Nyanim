"""python3 tool/series_index.py anime-list-mini.json (Fribb/anime-lists)."""
from collections import Counter, defaultdict
import json
from pathlib import Path
import sys


def index(rows):
    counts = Counter(r.get('anilist_id') for r in rows)
    groups = defaultdict(list)
    for row in rows:
        aid = row.get('anilist_id')
        if counts[aid] != 1 or row.get('type') not in ('TV', 'ONA'):
            continue
        ids = row.get('themoviedb_id') or {}
        tmdb, tvdb = ids.get('tv'), row.get('tvdb_id')
        season = (row.get('season') or {}).get('tvdb')
        offset = (row.get('episode_offset') or {}).get('tvdb', 0)
        if ids.get('movie') or not all(type(n) is int and n > 0 for n in (aid, tmdb, tvdb, season)):
            continue
        if type(offset) is int and offset >= 0:
            groups[tvdb, tmdb].append((season, offset, aid))
    for entries in sorted(groups.values(), key=min):
        entries.sort()
        slots = {(s, offset) for s, offset, _ in entries}
        if len(slots) != len(entries) or len(slots) < 2 or (1, 0) not in slots:
            continue
        if any((s, 0) not in slots for s, _, _ in entries):
            continue
        yield entries


if __name__ == '__main__':
    groups = list(index(json.loads(Path(sys.argv[1]).read_text())))
    if not groups:
        raise ValueError('Aucune série reconnue')
    output = Path(__file__).resolve().parents[1] / 'lib/domain/series_data.dart'
    with output.open('w') as f:
        f.write("// Généré par tool/series_index.py depuis https://github.com/Fribb/anime-lists\n")
        f.write("// Chaque ligne contient les paires (saison TVDB, identifiant AniList).\n")
        f.write("part of 'series.dart';\n\n// dart format off\nconst _groups = [\n")
        for entries in groups:
            pairs = ', '.join(f'({s}, {aid})' for s, _, aid in entries)
            f.write(f'  [{pairs}],\n')
        f.write('];\n// dart format on\n')
    print(len(groups), 'séries,', sum(map(len, groups)), 'fiches')
