-- Permite itens sem categoria (categoria_id nulo).
--
-- O app representa "Sem categoria" como nulo. Substitui a abordagem da
-- migração 001 (função e gatilho), que não deve ser aplicada.
-- Não altera nem apaga dados existentes.
ALTER TABLE public.itens_da_lista
  ALTER COLUMN categoria_id DROP NOT NULL;
