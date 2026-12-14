"""Mode de collecte « catalogue complet ».

Ajoute la valeur ``nyaa_scrape`` à l'énumération ``feed_kind``.

Pourquoi une migration à part, et pas un ``autogenerate``
---------------------------------------------------------
Alembic ne détecte pas l'ajout d'une valeur à un type énuméré Postgres : la
comparaison des métadonnées porte sur les colonnes, pas sur le contenu des
types. Une valeur oubliée ici passerait donc tous les contrôles et
n'échouerait qu'à la première écriture, en production.

``ADD VALUE IF NOT EXISTS`` rend la migration rejouable. Elle est en revanche
irréversible : Postgres ne sait pas retirer une valeur d'un type énuméré sans
le recréer et réécrire toutes les colonnes qui l'utilisent — ce qui, pour un
retour arrière, coûterait bien plus cher que le problème résolu.

Revision ID: 0002_nyaa_scrape
Revises: 0001_initial
"""

from __future__ import annotations

from alembic import op

revision: str = "0002_nyaa_scrape"
down_revision: str | None = "0001_initial"
branch_labels: str | None = None
depends_on: str | None = None


def upgrade() -> None:
    op.execute("ALTER TYPE feed_kind ADD VALUE IF NOT EXISTS 'nyaa_scrape'")


def downgrade() -> None:
    # Retirer une valeur d'un type énuméré impose de recréer le type et de
    # réécrire chaque colonne qui s'y réfère. Les flux réglés sur ce mode
    # deviendraient invalides au passage. On assume l'irréversibilité.
    pass
