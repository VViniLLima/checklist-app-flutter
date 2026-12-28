-- Rode depois das migrações 003 e 004, e sempre que criar uma tabela.
-- Não altera dados.
-- 1) Falha com mensagem se um usuário qualquer enxergar listas de outros.
-- 2) Lista a situação de cada tabela, sem mostrar o conteúdo.
DO $$
DECLARE
  visiveis bigint;
BEGIN
  -- Simula um usuário autenticado que não é dono de nenhuma lista
  PERFORM set_config(
    'request.jwt.claims',
    json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text,
    true
  );
  EXECUTE 'SET LOCAL ROLE authenticated';
  SELECT (SELECT count(*) FROM public.listas_do_usuario)
       + (SELECT count(*) FROM public.categorias_da_lista)
       + (SELECT count(*) FROM public.itens_da_lista)
       + (SELECT count(*) FROM public.historico_de_listas)
       + (SELECT count(*) FROM public.usuarios)
    INTO visiveis;
  EXECUTE 'RESET ROLE';

  IF visiveis > 0 THEN
    RAISE EXCEPTION 'FALHOU: outro usuario enxerga % registros', visiveis;
  END IF;
  IF has_table_privilege('anon', 'public.listas_do_usuario', 'SELECT')
     OR has_table_privilege('anon', 'public.categorias_da_lista', 'SELECT')
     OR has_table_privilege('anon', 'public.itens_da_lista', 'SELECT')
     OR has_table_privilege('anon', 'public.historico_de_listas', 'SELECT') THEN
    RAISE EXCEPTION 'FALHOU: acesso sem login ainda permitido';
  END IF;
END $$;

-- Nenhuma linha com "EXPOSTA" deve aparecer
SELECT
  c.relname AS tabela,
  CASE
    WHEN c.relrowsecurity
      AND NOT has_table_privilege('anon', c.oid, 'SELECT')
      AND NOT has_table_privilege('anon', c.oid, 'INSERT')
      AND NOT has_table_privilege('anon', c.oid, 'UPDATE')
      AND NOT has_table_privilege('anon', c.oid, 'DELETE')
    THEN 'protegida'
    ELSE 'EXPOSTA'
  END AS situacao,
  (
    SELECT count(*) FROM pg_policies p
    WHERE p.schemaname = 'public' AND p.tablename = c.relname
  ) AS politicas
FROM pg_class c
WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
ORDER BY situacao, tabela;
