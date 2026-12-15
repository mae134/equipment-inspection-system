SELECT CASE
  WHEN to_regnamespace('equipment_inspection_init_pending') IS NOT NULL THEN 'interrupted'
  WHEN to_regclass('public.users') IS NOT NULL THEN 'existing'
  WHEN EXISTS (
    SELECT FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE left(n.nspname, 3) <> 'pg_' AND n.nspname <> 'information_schema'
    UNION ALL
    SELECT FROM pg_namespace WHERE left(nspname, 3) <> 'pg_'
      AND nspname NOT IN ('public', 'information_schema')
    UNION ALL
    SELECT FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE left(n.nspname, 3) <> 'pg_' AND n.nspname <> 'information_schema'
    UNION ALL SELECT FROM pg_extension WHERE extname <> 'plpgsql'
    UNION ALL SELECT FROM pg_event_trigger
    UNION ALL
    SELECT FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
    WHERE left(n.nspname, 3) <> 'pg_' AND n.nspname <> 'information_schema'
  ) THEN 'ambiguous'
  ELSE 'empty'
END;
