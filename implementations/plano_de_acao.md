# Plano de ação: sincronização e facilidade de uso

Criado em 28/12/2026. Os códigos B1 a B11 e F1 a F3 são os mesmos do [README](../README.md).

**Objetivo:** o usuário nunca perde dados, encontra suas listas em qualquer aparelho e usa o app sem esbarrar em botões que não funcionam.

**Fora deste plano:** importação do plano alimentar com IA, inventário, compartilhamento, voz, monetização e módulo para nutricionistas.

**Como seguir:** um passo por vez, na ordem, com um commit por passo. Um passo só termina quando o critério de "Pronto quando" é atendido e a suíte de testes passa. Tamanho: P (pequeno), M (médio), G (grande).

## Visão geral

| Passo | Entrega | Resolve | Tamanho | Status |
|---|---|---|---|---|
| **1.1** | Itens visíveis em "Sem categoria" | B1 | P | ✅ |
| **1.2** | Suíte de testes confiável | 27 falhas | P | ✅ |
| **1.3** | Inicialização sem listas repetidas | B10 | M | ✅ |
| **1.4** | Recarga só na troca de usuário | B11 | P | ✅ |
| **2.1** | Esquema do banco conhecido e versionado | Esquema ausente | M | ⬜ |
| **2.2** | IDs definitivos criados no aparelho | B2, B3, B4 | G | ⬜ |
| **2.3** | Fila que não perde alterações | B5 | G | ⬜ |
| **2.4** | Envio completo das alterações | B6 e dados só locais | M | ⬜ |
| **2.5** | Finalização confiável | B7 | M | ⬜ |
| **3.1** | Leitura das listas da nuvem | Outro aparelho vazio | G | ⬜ |
| **3.2** | Combinação de alterações entre aparelhos | Conflitos | G | ⬜ |
| **3.3** | Listas de visitante levadas para a conta | Listas "somem" no login | M | ⬜ |
| **3.4** | Status da sincronização na tela | Falhas invisíveis | P | ⬜ |
| **4.1** | Interface sem botões mortos e em português | Telas parciais | P | ⬜ |
| **4.2** | Recuperação de senha e cadastro com Google | Login parcial | M | ⬜ |
| **4.3** | Ações do item mais fáceis de achar | F3 | P | ⬜ |
| **4.4** | Adição rápida de itens | Digitação repetitiva | M | ⬜ |
| **4.5** | Ordenar e arrastar itens | F1, F2 | M | ⬜ |
| **4.6** | Validação em aparelho e versão de release | B8 | M | ⬜ |

## Fase 1: estabilizar o que já existe

Não depende do Supabase nem de decisões externas.

### 1.1 Corrigir "Sem categoria" (B1)

- **Causa:** as telas enviam o ID `sem-categoria`, mas a listagem procura `categoryId` nulo.
- **Fazer:** adotar nulo como única forma de representar "sem categoria" nos itens. Converter `sem-categoria` para nulo ao adicionar, mover, copiar e restaurar, e também ao carregar itens antigos.
- **Onde:** `shopping_list_controller.dart`, `shopping_repository.dart`.
- **Pronto quando:** itens adicionados, movidos ou copiados para "Sem categoria" aparecem, inclusive os salvos antes da correção, com testes para cada caso.
- **Resultado (28/12/2026):** corrigido, com 6 testes novos. Também convertemos operações antigas da fila, e a busca volta a expandir a seção recolhida. A atualização da nuvem ao mover para "Sem categoria" continua no passo 2.4.

### 1.2 Recuperar a suíte de testes

- **Sincronização (25 falhas):** injetar uma `Connectivity` falsa no `SyncService`, que já aceita esse parâmetro.
- **Reordenação (1 falha):** o teste espera "Sem categoria" em `categories`, mas esse getter a exclui. Atualizar o teste.
- **Aviso (1 falha):** o teste não usa `persist: false`, que a tela real usa. Alinhar o teste à tela.
- **Pronto quando:** `flutter test` termina sem falhas. Se surgirem falhas reais depois da correção, registrá-las neste plano.
- **Resultado (28/12/2026):** os 63 testes passam. Uma falha era real e foi corrigida: o `SyncService` apagava o estado de erro logo após uma falha definitiva. A operação ainda é descartada nesse caso, o que fica para o 2.3.

### 1.3 Corrigir a inicialização (B10)

- **Causa:** `controller.initialize()` roda antes de o ID do visitante carregar. Sem dono, o app não encontra listas e cria outra "Lista de compras 1", sempre com o ID `list-1`.
- **Fazer:** aguardar a identidade antes de carregar as listas. Consolidar as repetições já salvas, que compartilham o mesmo conteúdo. Deixar de usar o ID fixo `list-1`.
- **Onde:** `main.dart`, `user_identity_service.dart`, `shopping_list_controller.dart`.
- **Pronto quando:** abrir o app várias vezes mantém a quantidade de listas, e quem já tem repetições fica com uma só, sem perder itens.
- **Resultado (28/12/2026):** corrigido junto com o 1.4, por estarem na mesma ligação. As dependências foram para `lib/app_providers.dart`, usado pelo app e pelos testes. Entre listas repetidas, fica a primeira, que recebia as alterações.

### 1.4 Recarregar só na troca de usuário (B11)

- **Causa:** o `ShoppingListController` depende do `SyncService` no provider, e cada aviso de sincronização chama `reloadForOwner()`.
- **Fazer:** recarregar somente quando o ID do dono mudar.
- **Onde:** `main.dart`, `shopping_list_controller.dart`.
- **Pronto quando:** enfileirar ou enviar operações não recarrega as listas; login e logout continuam recarregando.
- **Resultado (28/12/2026):** corrigido junto com o 1.3.

### Ajustes após a conferência no aparelho

- **Erro ao salvar item (28/12/2026):** o editor descartava os campos antes do fim da animação de saída, o que quebrava a tela em qualquer categoria. Já existia antes da fase 1. Corrigido, com testes em `item_editor_test.dart`.

## Fase 2: envio confiável para o Supabase

### 2.1 Conhecer e versionar o banco

- **Fazer:** exportar o esquema atual das quatro tabelas para `database/migrations/`, com chaves, colunas obrigatórias, exclusões em cascata e políticas RLS.
- **Verificar:**
  - RLS ativa em todas as tabelas, permitindo a cada usuário apenas os próprios dados;
  - se o `id` aceita um valor enviado pelo app;
  - se `categoria_id` aceita nulo (resolvido pela migração 002, já aplicada);
  - quais tabelas têm `atualizado_em`;
  - se a migração 001 já foi aplicada (o erro de 28/12/2026 indica que o gatilho não existe).
- **Depende de você:** rodar [exportar_esquema.sql](../database/queries/exportar_esquema.sql) no SQL Editor do Supabase e enviar o resultado. A consulta só lê a estrutura, sem dados nem chaves.
- **Pronto quando:** é possível recriar o banco do zero em um projeto de teste e um usuário não consegue ler os dados de outro.

### 2.2 Criar IDs definitivos no aparelho (B2, B3, B4)

- **Causa comum:** o app cria um ID temporário e o troca depois pelo do banco. A troca é incompleta.
- **Fazer:** gerar um UUID no aparelho para listas, categorias e itens e enviá-lo ao banco, eliminando a troca. Na duplicação, gerar novos IDs, ajustar as referências de categoria e enviar a cópia à nuvem.
- **Dados existentes:** migrar IDs antigos (`list-...`) junto com categorias, itens e operações pendentes, guardando antes uma cópia local. Separar também o conteúdo de `list-1` quando visitante e conta tiverem uma lista com esse mesmo ID, pois hoje os dois compartilham os itens.
- **Onde:** `shopping_list_controller.dart`, `supabase_list_service.dart`, `sync_service.dart`, `shopping_repository.dart`.
- **Pronto quando:** uma lista criada offline, com categorias e itens, chega completa ao banco, e editar uma cópia não altera a original.

### 2.3 Refazer a fila de envio (B5)

- **Fazer:**
  - registrar toda alteração na fila antes de enviar, para preservar a ordem;
  - separar falha temporária (rede), que tenta de novo com intervalo crescente, de falha definitiva, que fica guardada e visível;
  - tornar os envios repetíveis sem duplicar registros;
  - guardar o dono de cada operação, para não enviá-la com outra conta;
  - processar a fila também ao abrir e ao retomar o app.
- **Onde:** `sync_service.dart`, `sync_queue_repository.dart`, `pending_operation.dart`.
- **Pronto quando:** testes cobrem queda de rede no meio do envio, app fechado com pendências, repetição e troca de conta, sem perda nem duplicação.

### 2.4 Enviar todas as alterações (B6)

- **Fazer:** permitir limpar campos (`completo_em` ao desmarcar, categoria ao mover para "Sem categoria"). Enviar favoritos e a reordenação automática de categorias. Padronizar a cor em um único formato: hoje o valor inicial tem 6 dígitos e o editado tem 8.
- **Pronto quando:** cada ação da tela tem um teste que confere o que é enviado ao banco.

### 2.5 Finalizar com segurança (B7)

- **Fazer:** criar uma função no banco que atualize a lista e grave o histórico numa única transação, sem duplicar em caso de repetição. Preencher os snapshots, hoje vazios. Incluir a finalização na fila.
- **Pronto quando:** finalizar offline funciona e, ao reconectar, gera exatamente um registro no histórico, com os itens.

## Fase 3: suas listas em qualquer aparelho

### 3.1 Ler da nuvem

- **Fazer:** baixar listas, categorias, itens e histórico no login, na abertura e ao puxar a tela para atualizar. Continuar mostrando os dados locais enquanto carrega.
- **Pronto quando:** entrar com a conta em uma instalação nova mostra as mesmas listas e o mesmo histórico.

### 3.2 Combinar alterações

- **Regra proposta:** alterações locais pendentes têm prioridade. Nos demais casos, vale a mais recente, registro por registro. Um registro sem pendência que não existe mais na nuvem foi excluído em outro aparelho.
- **Pronto quando:** testes com dois aparelhos simulados cobrem edição, exclusão e uso offline dos dois lados.

### 3.3 Levar listas de visitante para a conta

- **Fazer:** no primeiro login, perguntar se o usuário quer levar as listas criadas sem conta.
- **Pronto quando:** aceitar envia tudo uma única vez, e recusar mantém as listas no modo visitante.

### 3.4 Mostrar o status

- **Fazer:** indicador discreto de "Sincronizado", "Enviando", "Offline, N pendentes" e "Falha", este com opção de tentar novamente.
- **Pronto quando:** o usuário consegue saber se seus dados já estão na nuvem.

## Fase 4: facilidade de uso

### 4.1 Remover becos sem saída

- Ocultar Pagamento, Notificações, Central de ajuda e login com Apple até existirem.
- Criar uma tela simples de "Sobre" e um texto de Privacidade.
- Traduzir "Edit", "Move", "Copy", "Delete" e "Coming soon".
- Ocultar a importação de plano alimentar enquanto a IA estiver adiada, mantendo o código.
- **Pronto quando:** todo botão visível faz algo e todo texto está em português.

### 4.2 Completar o acesso à conta

- Implementar "Esqueceu a senha?" com retorno ao app para definir a nova.
- Ligar o botão Google do cadastro ao fluxo que já funciona no login.
- Trocar erros técnicos por mensagens claras.
- **Pronto quando:** cada fluxo foi testado em um aparelho com o Supabase real.

### 4.3 Facilitar as ações do item

- Incluir "Concluir" ou "Desmarcar" no menu (F3) e um botão visível para abri-lo, hoje acessível só por toque longo.
- Remover a confirmação ao excluir pelo menu, já que existe "Desfazer".
- **Pronto quando:** todas as ações do item podem ser feitas sem conhecer gestos.

### 4.4 Agilizar a adição de itens

- Adicionar só pelo nome, com quantidade e preço opcionais.
- Manter o campo aberto para vários itens em sequência.
- Sugerir itens já usados, com a última categoria e unidade.
- **Pronto quando:** é possível adicionar cinco itens sem fechar e reabrir o formulário.

### 4.5 Ordenar itens (F1, F2)

- Oferecer A-Z, Z-A, mais novos, mais antigos e ordem manual por arrastar, mantendo os marcados no fim.
- Salvar e sincronizar a escolha.
- **Pronto quando:** a ordem se mantém ao reabrir o app e em outro aparelho.

### 4.6 Validar em uso real (B8)

- Declarar a permissão `INTERNET` no manifesto principal e gerar uma versão de release.
- Fazer uma compra completa no aparelho, incluindo perda de sinal no mercado.
- Conferir textos grandes, tema escuro e leitor de tela.
- **Pronto quando:** o roteiro completo passa na versão de release.

## Decisões necessárias

Se não houver objeção, seguimos com a recomendação.

| Decisão | Necessária antes de | Recomendação |
|---|---|---|
| Como guardar "Sem categoria" no banco | 2.1 | Usar `categoria_id` nulo, sem a migração 001. O trigger cria uma categoria real que o app teria de reconhecer ao ler |
| Conflito entre aparelhos | 3.2 | Vale a alteração mais recente, por registro |
| Listas de visitante no login | 3.3 | Perguntar ao usuário |
| Importação com IA enquanto adiada | 4.1 | Ocultar o acesso e manter o código |

## Próximo passo

A fase 1 está concluída e conferida no aparelho em 28/12/2026, com a [migração 002](../database/migrations/002_permitir_item_sem_categoria.sql) aplicada no Supabase. Seguir para o **2.1**, que depende do resultado de [exportar_esquema.sql](../database/queries/exportar_esquema.sql).
