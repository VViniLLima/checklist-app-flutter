-- Passo 2.5: finaliza uma lista em uma única operação.
-- Aplique ANTES de instalar a versão do app que usa finalizar_lista().
--
-- Altera dados existentes: completa o histórico já gravado, que não guardava os
-- itens, e marca essas listas como finalizadas. Não apaga registros. Tudo ocorre
-- em uma transação: se algo falhar, nada muda.
BEGIN;

-- 1) Cópia dos itens de uma lista, para o histórico.
--    Roda com as permissões de quem chama: a RLS continua valendo.
CREATE OR REPLACE FUNCTION public.snapshot_itens_da_lista(p_lista_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', i.id,
        'nome', i.nome,
        'categoria', c.nome,
        'cor_hex', c.cor_hex,
        'quantidade_compra', i.quantidade_compra,
        'unidade_compra', i.unidade_compra,
        'preco_base_centavos', i.preco_base_centavos,
        'unidade_preco', i.unidade_preco,
        'valor_total_centavos', i.valor_total_centavos,
        'completo', i.completo
      )
      ORDER BY c.ordem NULLS FIRST, i.ordem, i.criado_em
    ),
    '[]'::jsonb
  )
  FROM public.itens_da_lista i
  LEFT JOIN public.categorias_da_lista c ON c.id = i.categoria_id
  WHERE i.lista_id = p_lista_id
    AND i.removido_em IS NULL;
$$;

-- 2) Grava o histórico e marca a lista como finalizada: tudo ou nada.
--    Repetir a chamada não duplica nem altera o registro.
CREATE OR REPLACE FUNCTION public.finalizar_lista(
  p_lista_id uuid,
  p_local_compra text,
  p_data_compra date,
  p_valor_total_centavos integer,
  p_finalizado_em timestamptz DEFAULT now()
)
RETURNS void
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE
  v_usuario uuid := (SELECT auth.uid());
  v_lista public.listas_do_usuario%ROWTYPE;
BEGIN
  SELECT * INTO v_lista
  FROM public.listas_do_usuario
  WHERE id = p_lista_id AND usuario_id = v_usuario
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Lista % inexistente para este usuario', p_lista_id;
  END IF;

  INSERT INTO public.historico_de_listas (
    lista_id, owner_usuario_id, finalizado_por_usuario_id, local_compra,
    data_compra, valor_total_centavos, snapshot_itens, snapshot_lista,
    finalizado_em
  )
  VALUES (
    p_lista_id, v_usuario, v_usuario, coalesce(p_local_compra, ''),
    p_data_compra, p_valor_total_centavos,
    public.snapshot_itens_da_lista(p_lista_id),
    jsonb_build_object(
      'nome', v_lista.nome,
      'moeda', v_lista.moeda,
      'criado_em', v_lista.criado_em
    ),
    p_finalizado_em
  )
  ON CONFLICT (lista_id) DO NOTHING;

  UPDATE public.listas_do_usuario
  SET status = 'finalizada',
      finalizada_em = coalesce(finalizada_em, p_finalizado_em)
  WHERE id = p_lista_id AND status <> 'finalizada';
END;
$$;

REVOKE ALL ON FUNCTION public.snapshot_itens_da_lista(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION
  public.finalizar_lista(uuid, text, date, integer, timestamptz)
FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.snapshot_itens_da_lista(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION
  public.finalizar_lista(uuid, text, date, integer, timestamptz)
TO authenticated;

-- 3) Completa o histórico já gravado. O registro é imutável por gatilho, que
--    fica desligado só durante esta correção.
ALTER TABLE public.historico_de_listas DISABLE TRIGGER trg_historico_immutavel;

UPDATE public.historico_de_listas h
SET snapshot_itens = public.snapshot_itens_da_lista(h.lista_id),
    snapshot_lista = jsonb_build_object(
      'nome', l.nome, 'moeda', l.moeda, 'criado_em', l.criado_em
    )
FROM public.listas_do_usuario l
WHERE l.id = h.lista_id
  AND h.snapshot_itens = '[]'::jsonb;

ALTER TABLE public.historico_de_listas ENABLE TRIGGER trg_historico_immutavel;

-- 4) Marca como finalizadas as listas que já estão no histórico
UPDATE public.listas_do_usuario l
SET status = 'finalizada',
    finalizada_em = coalesce(l.finalizada_em, h.finalizado_em)
FROM public.historico_de_listas h
WHERE h.lista_id = l.id
  AND l.status <> 'finalizada';

COMMIT;

-- Resultado esperado: historico_protegido = true; os demais = 0
SELECT
  (SELECT tgenabled = 'O' FROM pg_trigger
   WHERE tgname = 'trg_historico_immutavel') AS historico_protegido,
  (SELECT count(*) FROM public.historico_de_listas h
   JOIN public.listas_do_usuario l ON l.id = h.lista_id
   WHERE l.status <> 'finalizada') AS sem_status,
  (SELECT count(*) FROM public.historico_de_listas h
   WHERE h.snapshot_itens = '[]'::jsonb
     AND EXISTS (
       SELECT 1 FROM public.itens_da_lista i
       WHERE i.lista_id = h.lista_id AND i.removido_em IS NULL
     )) AS historico_sem_itens;
