-- Extensions requises par le schéma.
CREATE EXTENSION IF NOT EXISTS pg_trgm;          -- recherche floue sur les titres
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
CREATE EXTENSION IF NOT EXISTS btree_gin;

-- Compte de lecture seule pour l'exportateur de métriques : il n'a aucune
-- raison de pouvoir écrire.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'pgbouncer_exporter') THEN
    CREATE ROLE pgbouncer_exporter LOGIN PASSWORD 'exporter_readonly';
  END IF;
END
$$;
GRANT pg_monitor TO pgbouncer_exporter;
