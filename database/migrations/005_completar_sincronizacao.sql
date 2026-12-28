-- Passo 2.4: permite que a nuvem reflita tudo o que o app mostra.
-- Aplique ANTES de instalar a versão do app que envia favoritos.
--
-- Altera dados existentes: corrige totais e cores gravados errado.
-- Não apaga registros. Tudo ocorre em uma transação: se algo falhar, nada muda.
BEGIN;

-- 1) Excluir uma categoria deixa os itens sem categoria.
--    Antes, a exclusão era recusada se a categoria já tivesse tido itens.
ALTER TABLE public.itens_da_lista
  DROP CONSTRAINT fk_item_categoria_mesma_lista,
  ADD CONSTRAINT fk_item_categoria_mesma_lista
    FOREIGN KEY (categoria_id, lista_id)
    REFERENCES public.categorias_da_lista (id, lista_id)
    ON DELETE SET NULL (categoria_id);

-- 2) Listas favoritas
ALTER TABLE public.listas_do_usuario
  ADD COLUMN IF NOT EXISTS favorita boolean NOT NULL DEFAULT false;

-- 3) Conversão entre a unidade da compra e a do preço.
--    Zero indica unidades incompatíveis (ex.: caixa e kg): total zero, como no
--    app. O tipo maior comporta conversões de kg para mg.
ALTER TABLE public.itens_da_lista
  DROP CONSTRAINT itens_da_lista_fator_conversao_check,
  ALTER COLUMN fator_conversao TYPE numeric(16,6),
  ADD CONSTRAINT itens_da_lista_fator_conversao_check
    CHECK (fator_conversao >= 0);

-- 4) Corrige os itens já gravados. O gatilho existente recalcula o total.
WITH unidades (unidade, familia, base) AS (
  VALUES
    ('mg', 'massa', 1::numeric), ('g', 'massa', 1000), ('kg', 'massa', 1000000),
    ('ml', 'volume', 1), ('L', 'volume', 1000)
),
corretos AS (
  SELECT
    i.id,
    CASE
      WHEN i.unidade_preco IS NULL OR i.unidade_preco = i.unidade_compra THEN 1
      WHEN c.familia = p.familia THEN c.base / p.base
      ELSE 0
    END AS fator
  FROM public.itens_da_lista i
  JOIN public.listas_do_usuario l ON l.id = i.lista_id
  LEFT JOIN unidades c ON c.unidade = i.unidade_compra
  LEFT JOIN unidades p ON p.unidade = i.unidade_preco
  WHERE l.status <> 'finalizada' -- listas finalizadas não aceitam alteração
)
UPDATE public.itens_da_lista i
SET fator_conversao = corretos.fator
FROM corretos
WHERE corretos.id = i.id
  AND i.fator_conversao <> corretos.fator;

-- 5) Padroniza as cores em #RRGGBB (parte era gravada como #AARRGGBB)
UPDATE public.categorias_da_lista c
SET cor_hex = '#' || right(c.cor_hex, 6)
FROM public.listas_do_usuario l
WHERE l.id = c.lista_id
  AND l.status <> 'finalizada'
  AND c.cor_hex ~ '^#[0-9A-Fa-f]{8}$';

COMMIT;

-- Resultado esperado: exclusao_de_categoria e favoritos = true; os demais = 0
SELECT
  (SELECT confdeltype = 'n' FROM pg_constraint
   WHERE conname = 'fk_item_categoria_mesma_lista') AS exclusao_de_categoria,
  EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'listas_do_usuario'
      AND column_name = 'favorita'
  ) AS favoritos,
  (SELECT count(*) FROM public.itens_da_lista
   WHERE preco_base_centavos IS NOT NULL
     AND unidade_preco <> unidade_compra
     AND fator_conversao = 1) AS totais_suspeitos,
  (SELECT count(*) FROM public.categorias_da_lista
   WHERE length(cor_hex) > 7) AS cores_fora_do_padrao;
