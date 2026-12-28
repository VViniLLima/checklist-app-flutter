-- Exporta a estrutura das tabelas usadas pelo app, para o passo 2.1 do plano.
-- Somente leitura: consulta o catálogo do Postgres, sem ler listas, usuários
-- ou chaves. Rode no SQL Editor do Supabase e copie a única célula do resultado.
WITH alvo AS (
  SELECT c.oid, c.relname AS tabela, c.relrowsecurity, c.relforcerowsecurity
  FROM pg_class c
  WHERE c.relnamespace = 'public'::regnamespace
    AND c.relkind IN ('r', 'p')
    AND c.relname IN (
      'listas_do_usuario', 'categorias_da_lista', 'itens_da_lista',
      'historico_de_listas', 'default_categories'
    )
)
SELECT jsonb_pretty(jsonb_build_object(
  'versao_postgres', current_setting('server_version'),

  'outras_tabelas_public', (
    SELECT jsonb_agg(c.relname ORDER BY c.relname)
    FROM pg_class c
    WHERE c.relnamespace = 'public'::regnamespace
      AND c.relkind IN ('r', 'p')
      AND c.oid NOT IN (SELECT oid FROM alvo)
  ),

  'tabelas', (
    SELECT jsonb_object_agg(t.tabela, jsonb_build_object(
      'rls_ativa', t.relrowsecurity,
      'rls_forcada', t.relforcerowsecurity,

      'colunas', (
        SELECT jsonb_agg(jsonb_build_object(
          'nome', a.attname,
          'tipo', format_type(a.atttypid, a.atttypmod),
          'obrigatoria', a.attnotnull,
          'padrao', pg_get_expr(d.adbin, d.adrelid),
          'identidade', nullif(a.attidentity::text, ''),
          'gerada', nullif(a.attgenerated::text, '')
        ) ORDER BY a.attnum)
        FROM pg_attribute a
        LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
        WHERE a.attrelid = t.oid AND a.attnum > 0 AND NOT a.attisdropped
      ),

      'restricoes', (
        SELECT jsonb_object_agg(k.conname, pg_get_constraintdef(k.oid))
        FROM pg_constraint k WHERE k.conrelid = t.oid
      ),

      'indices', (
        SELECT jsonb_agg(pg_get_indexdef(i.indexrelid))
        FROM pg_index i WHERE i.indrelid = t.oid
      ),

      'politicas', (
        SELECT jsonb_agg(jsonb_build_object(
          'nome', p.policyname,
          'tipo', p.permissive,
          'comando', p.cmd,
          'papeis', p.roles::text[],
          'using', p.qual,
          'with_check', p.with_check
        ) ORDER BY p.policyname)
        FROM pg_policies p
        WHERE p.schemaname = 'public' AND p.tablename = t.tabela
      ),

      'gatilhos', (
        SELECT jsonb_agg(pg_get_triggerdef(g.oid))
        FROM pg_trigger g WHERE g.tgrelid = t.oid AND NOT g.tgisinternal
      ),

      'permissoes', (
        SELECT jsonb_object_agg(r.rolname, jsonb_build_object(
          'select', has_table_privilege(r.oid, t.oid, 'SELECT'),
          'insert', has_table_privilege(r.oid, t.oid, 'INSERT'),
          'update', has_table_privilege(r.oid, t.oid, 'UPDATE'),
          'delete', has_table_privilege(r.oid, t.oid, 'DELETE')
        ))
        FROM pg_roles r WHERE r.rolname IN ('anon', 'authenticated')
      )
    ))
    FROM alvo t
  ),

  'enums', (
    SELECT jsonb_object_agg(e.nome, e.valores)
    FROM (
      SELECT ty.typname AS nome,
             jsonb_agg(en.enumlabel ORDER BY en.enumsortorder) AS valores
      FROM pg_enum en
      JOIN pg_type ty ON ty.oid = en.enumtypid
      WHERE ty.typnamespace = 'public'::regnamespace
      GROUP BY ty.typname
    ) e
  ),

  -- Só as funções dos gatilhos destas tabelas e as da migração 001
  'funcoes', (
    SELECT jsonb_agg(pg_get_functiondef(f.oid) ORDER BY f.proname)
    FROM pg_proc f
    WHERE f.pronamespace = 'public'::regnamespace
      AND f.prokind = 'f'
      AND (
        f.proname IN (
          'get_or_create_sem_categoria', 'set_default_category_if_null',
          'update_list_sem_categoria'
        )
        OR f.oid IN (
          SELECT g.tgfoid FROM pg_trigger g
          WHERE g.tgrelid IN (SELECT oid FROM alvo) AND NOT g.tgisinternal
        )
      )
  )
)) AS esquema;
