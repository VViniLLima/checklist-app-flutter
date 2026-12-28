-- Ativa a proteção por usuário (RLS) nas tabelas usadas pelo app.
--
-- Antes: qualquer pessoa com a chave pública do app podia ler, alterar e apagar
-- as listas de todos. Depois: cada usuário autenticado acessa só as próprias.
-- Não altera nem apaga dados. Para desfazer: 003_rollback_*.sql.
--
-- Integrações que usam a chave service_role continuam funcionando. As que usam
-- a chave pública sem login deixam de acessar estas tabelas.
BEGIN;

-- Sem login não há acesso
REVOKE ALL ON
  public.listas_do_usuario,
  public.categorias_da_lista,
  public.itens_da_lista,
  public.historico_de_listas
FROM anon;

ALTER TABLE public.listas_do_usuario   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.categorias_da_lista ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.itens_da_lista      ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.historico_de_listas ENABLE ROW LEVEL SECURITY;

CREATE POLICY listas_do_proprio_usuario ON public.listas_do_usuario
  FOR ALL TO authenticated
  USING (usuario_id = (SELECT auth.uid()))
  WITH CHECK (usuario_id = (SELECT auth.uid()));

CREATE POLICY categorias_das_proprias_listas ON public.categorias_da_lista
  FOR ALL TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.listas_do_usuario l
    WHERE l.id = categorias_da_lista.lista_id
      AND l.usuario_id = (SELECT auth.uid())
  ))
  WITH CHECK (EXISTS (
    SELECT 1 FROM public.listas_do_usuario l
    WHERE l.id = categorias_da_lista.lista_id
      AND l.usuario_id = (SELECT auth.uid())
  ));

CREATE POLICY itens_das_proprias_listas ON public.itens_da_lista
  FOR ALL TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.listas_do_usuario l
    WHERE l.id = itens_da_lista.lista_id
      AND l.usuario_id = (SELECT auth.uid())
  ))
  WITH CHECK (EXISTS (
    SELECT 1 FROM public.listas_do_usuario l
    WHERE l.id = itens_da_lista.lista_id
      AND l.usuario_id = (SELECT auth.uid())
  ));

-- O histórico é imutável: só leitura e inclusão
CREATE POLICY historico_leitura_propria ON public.historico_de_listas
  FOR SELECT TO authenticated
  USING (owner_usuario_id = (SELECT auth.uid()));

CREATE POLICY historico_inclusao_propria ON public.historico_de_listas
  FOR INSERT TO authenticated
  WITH CHECK (
    owner_usuario_id = (SELECT auth.uid())
    AND finalizado_por_usuario_id = (SELECT auth.uid())
    AND EXISTS (
      SELECT 1 FROM public.listas_do_usuario l
      WHERE l.id = historico_de_listas.lista_id
        AND l.usuario_id = (SELECT auth.uid())
    )
  );

COMMIT;
