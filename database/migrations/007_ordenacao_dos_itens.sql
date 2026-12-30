-- Passo 4.5: guarda a ordem escolhida para os itens de cada lista.
-- Aplique ANTES de instalar a versão do app que ordena os itens.
--
-- Só acrescenta uma coluna. As listas existentes ficam em "mais antigos", que é
-- a ordem atual. Não altera nem apaga registros.
BEGIN;

ALTER TABLE public.listas_do_usuario
  ADD COLUMN IF NOT EXISTS ordenacao text NOT NULL DEFAULT 'mais_antigos';

ALTER TABLE public.listas_do_usuario
  DROP CONSTRAINT IF EXISTS listas_do_usuario_ordenacao_check,
  ADD CONSTRAINT listas_do_usuario_ordenacao_check CHECK (
    ordenacao IN ('mais_antigos', 'mais_novos', 'a_z', 'z_a', 'manual')
  );

COMMIT;

-- Avisa a API do Supabase para reconhecer a coluna nova imediatamente
NOTIFY pgrst, 'reload schema';

-- Resultado esperado: uma linha, com ordenacao = mais_antigos e o total de listas
SELECT ordenacao, count(*) AS listas
FROM public.listas_do_usuario
GROUP BY ordenacao;
