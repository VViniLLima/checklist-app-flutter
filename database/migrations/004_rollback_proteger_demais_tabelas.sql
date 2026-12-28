-- Desfaz a migração 004. ATENÇÃO: volta a expor estas tabelas, inclusive os
-- e-mails em "usuarios". Use só em emergência.
BEGIN;

DROP POLICY IF EXISTS usuario_le_o_proprio_registro ON public.usuarios;

ALTER TABLE public.usuarios DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.pagamentos DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.assinaturas_usuario DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.planos_assinatura DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.planos_alimentares DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.listas_geradas_por_llm DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.refeicoes_geradas_llm DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.ingredientes_refeicao_llm DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.substituicoes_ingrediente_llm DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.refeicoes_realizadas DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.estoque_itens DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.estoque_movimentacoes DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.historico_itens_da_lista DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.itens_da_lista_origens DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.lista_refeicoes_selecionadas DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.lista_substituicoes_escolhidas DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.compartilhamentos_lista DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.links_compartilhados_lista DISABLE ROW LEVEL SECURITY;

GRANT ALL ON
  public.usuarios,
  public.pagamentos,
  public.assinaturas_usuario,
  public.planos_assinatura,
  public.planos_alimentares,
  public.listas_geradas_por_llm,
  public.refeicoes_geradas_llm,
  public.ingredientes_refeicao_llm,
  public.substituicoes_ingrediente_llm,
  public.refeicoes_realizadas,
  public.estoque_itens,
  public.estoque_movimentacoes,
  public.historico_itens_da_lista,
  public.itens_da_lista_origens,
  public.lista_refeicoes_selecionadas,
  public.lista_substituicoes_escolhidas,
  public.compartilhamentos_lista,
  public.links_compartilhados_lista
TO anon;

COMMIT;
