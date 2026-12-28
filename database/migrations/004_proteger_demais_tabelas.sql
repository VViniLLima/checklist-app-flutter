-- Fecha o acesso público às 18 tabelas que o app ainda não usa.
--
-- Sem políticas, nem usuários autenticados acessam essas tabelas. A exceção é
-- "usuarios", em que cada um lê o próprio registro. Cada funcionalidade futura
-- deve criar as políticas de que precisar.
--
-- O cadastro continua funcionando: sync_auth_user_to_public_usuarios() é
-- SECURITY DEFINER. Integrações com a chave service_role também continuam.
-- Não altera nem apaga dados. Para desfazer: 004_rollback_*.sql.
BEGIN;

REVOKE ALL ON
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
FROM anon;

ALTER TABLE public.usuarios ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pagamentos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.assinaturas_usuario ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.planos_assinatura ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.planos_alimentares ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.listas_geradas_por_llm ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.refeicoes_geradas_llm ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ingredientes_refeicao_llm ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.substituicoes_ingrediente_llm ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.refeicoes_realizadas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.estoque_itens ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.estoque_movimentacoes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.historico_itens_da_lista ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.itens_da_lista_origens ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lista_refeicoes_selecionadas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lista_substituicoes_escolhidas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.compartilhamentos_lista ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.links_compartilhados_lista ENABLE ROW LEVEL SECURITY;

CREATE POLICY usuario_le_o_proprio_registro ON public.usuarios
  FOR SELECT TO authenticated
  USING (id = (SELECT auth.uid()));

COMMIT;
