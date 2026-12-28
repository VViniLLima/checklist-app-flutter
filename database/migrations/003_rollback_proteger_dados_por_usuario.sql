-- Desfaz a migração 003. ATENÇÃO: volta a expor os dados de todos os usuários.
-- Use só se o app parar de funcionar, e reaplique a 003 corrigida em seguida.
BEGIN;

DROP POLICY IF EXISTS listas_do_proprio_usuario ON public.listas_do_usuario;
DROP POLICY IF EXISTS categorias_das_proprias_listas ON public.categorias_da_lista;
DROP POLICY IF EXISTS itens_das_proprias_listas ON public.itens_da_lista;
DROP POLICY IF EXISTS historico_leitura_propria ON public.historico_de_listas;
DROP POLICY IF EXISTS historico_inclusao_propria ON public.historico_de_listas;

ALTER TABLE public.listas_do_usuario   DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.categorias_da_lista DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.itens_da_lista      DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.historico_de_listas DISABLE ROW LEVEL SECURITY;

GRANT ALL ON
  public.listas_do_usuario,
  public.categorias_da_lista,
  public.itens_da_lista,
  public.historico_de_listas
TO anon;

COMMIT;
