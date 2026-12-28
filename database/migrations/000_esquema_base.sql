-- Retrato das quatro tabelas usadas pelo app, exportado em 28/12/2026
-- (Postgres 17.6), antes das migrações 002 e 003.
--
-- NÃO rode no banco atual: as tabelas já existem. Serve de referência e para
-- montar um banco de teste. Ainda depende de tabelas não versionadas aqui:
-- usuarios, planos_alimentares e listas_geradas_por_llm.
BEGIN;

CREATE FUNCTION public.set_updated_at() RETURNS trigger
LANGUAGE plpgsql AS $$
begin
  new.atualizado_em := now();
  return new;
end;
$$;

CREATE FUNCTION public.prevent_history_mutation() RETURNS trigger
LANGUAGE plpgsql AS $$
begin
  raise exception 'Historico e imutavel';
end;
$$;

CREATE FUNCTION public.ensure_parent_list_not_finalized() RETURNS trigger
LANGUAGE plpgsql AS $$
declare
  v_lista_id uuid;
  v_status text;
begin
  v_lista_id := coalesce(new.lista_id, old.lista_id);

  select status
    into v_status
  from public.listas_do_usuario
  where id = v_lista_id;

  if v_status = 'finalizada' then
    raise exception 'Nao e permitido alterar categorias ou itens de uma lista finalizada';
  end if;

  return coalesce(new, old);
end;
$$;

CREATE FUNCTION public.calculate_item_total() RETURNS trigger
LANGUAGE plpgsql AS $$
begin
  if new.preco_base_centavos is null then
    new.valor_total_centavos := 0;
  else
    new.valor_total_centavos := round((new.quantidade_compra * new.fator_conversao * new.preco_base_centavos)::numeric)::integer;
  end if;

  if tg_op = 'INSERT' then
    if new.completo = true and new.completo_em is null then
      new.completo_em := now();
    end if;
  else
    if new.completo = true and (old.completo is distinct from true) then
      new.completo_em := now();
    elsif new.completo = false then
      new.completo_em := null;
    end if;
  end if;

  return new;
end;
$$;

CREATE TABLE public.listas_do_usuario (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  usuario_id uuid NOT NULL REFERENCES public.usuarios(id),
  plano_alimentar_id uuid REFERENCES public.planos_alimentares(id),
  llm_geracao_id uuid REFERENCES public.listas_geradas_por_llm(id),
  nome text NOT NULL,
  descricao text,
  origem text NOT NULL DEFAULT 'manual',
  status text NOT NULL DEFAULT 'ativa',
  moeda character(3) NOT NULL DEFAULT 'BRL',
  criado_em timestamptz NOT NULL DEFAULT now(),
  atualizado_em timestamptz NOT NULL DEFAULT now(),
  finalizada_em timestamptz,
  CONSTRAINT listas_do_usuario_check
    CHECK (origem <> 'llm' OR llm_geracao_id IS NOT NULL),
  CONSTRAINT listas_do_usuario_origem_check
    CHECK (origem IN ('manual', 'llm', 'duplicada')),
  CONSTRAINT listas_do_usuario_status_check
    CHECK (status IN ('ativa', 'finalizada', 'arquivada'))
);
CREATE INDEX idx_listas_usuario_status
  ON public.listas_do_usuario (usuario_id, status, criado_em DESC);

CREATE TABLE public.categorias_da_lista (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lista_id uuid NOT NULL
    REFERENCES public.listas_do_usuario(id) ON DELETE CASCADE,
  nome text NOT NULL,
  cor_hex text,
  ordem integer NOT NULL DEFAULT 0,
  colapsada boolean NOT NULL DEFAULT false,
  criado_em timestamptz NOT NULL DEFAULT now(),
  atualizado_em timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT categorias_da_lista_id_lista_id_key UNIQUE (id, lista_id),
  CONSTRAINT categorias_da_lista_lista_id_nome_key UNIQUE (lista_id, nome)
);

CREATE TABLE public.itens_da_lista (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lista_id uuid NOT NULL
    REFERENCES public.listas_do_usuario(id) ON DELETE CASCADE,
  categoria_id uuid NOT NULL,
  nome text NOT NULL,
  descricao text,
  quantidade_compra numeric(12,3) NOT NULL DEFAULT 1,
  unidade_compra text NOT NULL,
  quantidade_plano numeric(12,3),
  unidade_plano text,
  fator_conversao numeric(12,6) NOT NULL DEFAULT 1,
  preco_base_centavos integer,
  unidade_preco text,
  valor_total_centavos integer NOT NULL DEFAULT 0,
  completo boolean NOT NULL DEFAULT false,
  completo_em timestamptz,
  origem text NOT NULL DEFAULT 'manual',
  refeicao_origem_resumo text,
  ordem integer NOT NULL DEFAULT 0,
  criado_em timestamptz NOT NULL DEFAULT now(),
  atualizado_em timestamptz NOT NULL DEFAULT now(),
  removido_em timestamptz,
  CONSTRAINT itens_da_lista_id_lista_id_key UNIQUE (id, lista_id),
  CONSTRAINT fk_item_categoria_mesma_lista
    FOREIGN KEY (categoria_id, lista_id)
    REFERENCES public.categorias_da_lista(id, lista_id),
  CONSTRAINT ck_item_preco_unidade
    CHECK ((preco_base_centavos IS NULL) = (unidade_preco IS NULL)),
  CONSTRAINT ck_item_quantidade_plano_unidade
    CHECK ((quantidade_plano IS NULL) = (unidade_plano IS NULL)),
  CONSTRAINT itens_da_lista_origem_check
    CHECK (origem IN ('manual', 'llm', 'ajuste')),
  CONSTRAINT itens_da_lista_fator_conversao_check CHECK (fator_conversao > 0),
  CONSTRAINT itens_da_lista_quantidade_compra_check
    CHECK (quantidade_compra > 0),
  CONSTRAINT itens_da_lista_preco_base_centavos_check
    CHECK (preco_base_centavos IS NULL OR preco_base_centavos >= 0),
  CONSTRAINT itens_da_lista_valor_total_centavos_check
    CHECK (valor_total_centavos >= 0)
);
CREATE INDEX idx_itens_lista_ativos
  ON public.itens_da_lista (lista_id, completo, ordem)
  WHERE removido_em IS NULL;

CREATE TABLE public.historico_de_listas (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lista_id uuid NOT NULL UNIQUE REFERENCES public.listas_do_usuario(id),
  owner_usuario_id uuid NOT NULL REFERENCES public.usuarios(id),
  finalizado_por_usuario_id uuid NOT NULL REFERENCES public.usuarios(id),
  local_compra text NOT NULL,
  data_compra date NOT NULL DEFAULT CURRENT_DATE,
  valor_total_centavos integer NOT NULL CHECK (valor_total_centavos >= 0),
  snapshot_itens jsonb NOT NULL,
  snapshot_lista jsonb NOT NULL DEFAULT '{}',
  finalizado_em timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_historico_owner_data
  ON public.historico_de_listas
  (owner_usuario_id, data_compra DESC, finalizado_em DESC);

CREATE TRIGGER trg_listas_updated_at BEFORE UPDATE ON public.listas_do_usuario
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER trg_categoria_lista_nao_finalizada
  BEFORE INSERT OR DELETE OR UPDATE ON public.categorias_da_lista
  FOR EACH ROW EXECUTE FUNCTION public.ensure_parent_list_not_finalized();
CREATE TRIGGER trg_categorias_updated_at
  BEFORE UPDATE ON public.categorias_da_lista
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER trg_item_lista_nao_finalizada
  BEFORE INSERT OR DELETE OR UPDATE ON public.itens_da_lista
  FOR EACH ROW EXECUTE FUNCTION public.ensure_parent_list_not_finalized();
CREATE TRIGGER trg_itens_calculate_total
  BEFORE INSERT OR UPDATE ON public.itens_da_lista
  FOR EACH ROW EXECUTE FUNCTION public.calculate_item_total();
CREATE TRIGGER trg_itens_updated_at BEFORE UPDATE ON public.itens_da_lista
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER trg_historico_immutavel
  BEFORE DELETE OR UPDATE ON public.historico_de_listas
  FOR EACH ROW EXECUTE FUNCTION public.prevent_history_mutation();

COMMIT;
