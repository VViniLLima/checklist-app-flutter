# Plano de ação: sincronização e facilidade de uso

Criado em 28/12/2026. Os códigos B1 a B13 e F1 a F3 são os mesmos do [README](../README.md).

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
| **2.1** | Banco protegido por usuário e versionado | Dados expostos | M | 🔶 |
| **2.2** | IDs definitivos criados no aparelho | B2, B3, B4 | G | ✅ |
| **2.3** | Fila que não perde alterações | B5 | G | ✅ |
| **2.4** | Envio completo das alterações | B6, B12, B13 e dados só locais | M | ✅ |
| **2.5** | Finalização confiável | B7 | M | ✅ |
| **3.1** | Leitura das listas da nuvem | Outro aparelho vazio | G | ✅ |
| **3.2** | Combinação de alterações entre aparelhos | Conflitos | G | ✅ |
| **3.3** | Listas de visitante levadas para a conta | Listas "somem" no login | M | ✅ |
| **3.4** | Status da sincronização na tela | Falhas invisíveis | P | ✅ |
| **4.1** | Interface sem botões mortos e em português | Telas parciais | P | ✅ |
| **4.2** | Recuperação de senha e cadastro com Google | Login parcial | M | ✅ |
| **4.3** | Ações do item mais fáceis de achar | F3 | P | ✅ |
| **4.4** | Adição rápida de itens | Digitação repetitiva | M | ✅ |
| **4.5** | Ordenar e arrastar itens | F1, F2 | M | ✅ |
| **4.6** | Validação em aparelho e versão de release | B8 | M | ✅ |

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

### 2.1 Conhecer, proteger e versionar o banco

- **Tabelas do app:** protegidas pela migração 003, aplicada em 28/12/2026. Um usuário não vê os dados de outro.
- **Demais tabelas:** as outras 18, inclusive `usuarios` e `pagamentos`, também estavam abertas. Protegidas pela [migração 004](../database/migrations/004_proteger_demais_tabelas.sql), aplicada em 28/12/2026. A [verificação](../database/queries/verificar_acesso.sql) mostrou as 22 tabelas protegidas.
- **Falta conferir no app:** cadastro, login e uma compra completa com as regras novas.
- **Versionado:** as quatro tabelas estão em [000_esquema_base.sql](../database/migrations/000_esquema_base.sql). Faltam `usuarios`, `planos_alimentares` e `listas_geradas_por_llm`, das quais elas dependem.

O que o esquema mostrou:

| Descoberta | Efeito | Passo |
|---|---|---|
| O `id` aceita valor enviado pelo app | O 2.2 pode ser feito sem mudar o banco | 2.2 |
| Item e categoria precisam ser da mesma lista | A fila deve enviar lista, categoria e item nessa ordem | 2.3 |
| **B12:** o banco não exclui categoria que tenha itens, mesmo os já removidos | Excluir uma categoria com itens falha na nuvem | 2.4 |
| **B13:** o banco recalcula o total com `fator_conversao`, que o app não envia | 500 g a R$ 10/kg vira R$ 5.000 na nuvem | 2.4 |
| O banco limpa `completo_em` ao desmarcar | Essa parte do B6 já está resolvida | 2.4 |
| Não há coluna para favoritos | É preciso criá-la | 2.4 |
| O app grava `finalizada_em`, mas não muda `status` para `finalizada` | A proteção de listas finalizadas não funciona | 2.5 |
| O histórico aceita um registro por lista e é imutável | Repetir a finalização não duplica | 2.5 |
| `atualizado_em` é definido pelo servidor | "Mais recente" será a última que chegou, não a última editada | 3.2 |

- **Pronto quando:** a verificação passa, o app funciona com login e as demais tabelas expostas estão protegidas.

### 2.2 Criar IDs definitivos no aparelho (B2, B3, B4)

- **Causa comum:** o app cria um ID temporário e o troca depois pelo do banco. A troca é incompleta.
- **Fazer:** gerar um UUID no aparelho para listas, categorias e itens e enviá-lo ao banco, eliminando a troca. Na duplicação, gerar novos IDs, ajustar as referências de categoria e enviar a cópia à nuvem.
- **Dados existentes:** migrar IDs antigos (`list-...`) junto com categorias, itens e operações pendentes, guardando antes uma cópia local. Separar também o conteúdo de `list-1` quando visitante e conta tiverem uma lista com esse mesmo ID, pois hoje os dois compartilham os itens.
- **Onde:** `shopping_list_controller.dart`, `supabase_list_service.dart`, `sync_service.dart`, `shopping_repository.dart`.
- **Pronto quando:** uma lista criada offline, com categorias e itens, chega completa ao banco, e editar uma cópia não altera a original.
- **Resultado (28/12/2026):** feito, com 83 testes passando. Conferido no aparelho com o Supabase real.
  - Ao abrir a versão nova, os IDs antigos são convertidos uma única vez, com cópia dos dados originais em `backup_before_id_migration`. Remover essa cópia quando a versão estiver estável.
  - Listas da conta que nunca chegaram ao banco são enviadas completas. As finalizadas ficam para o 2.5.
  - A fila não perde mais operações gravadas ao mesmo tempo, e repetir uma criação não duplica registros.
  - **Ajuste após o teste:** pendências de outra conta usada no aparelho eram recusadas pela RLS (erro 42501) e travavam a fila. Agora cada operação guarda a conta e espera o login dela.
  - Usuários autenticados não recebem mais a "Lista de compras 1", que seria enviada à conta a cada instalação.
  - Conteúdo que já tinha se perdido pelo B2 ou B3 em listas com ID definitivo não é recuperado. Comparar com a nuvem no 3.1.

### 2.3 Refazer a fila de envio (B5)

- **Fazer:**
  - registrar toda alteração na fila antes de enviar, para preservar a ordem. Hoje, editar um item cuja criação ainda está na fila não altera nada na nuvem e não gera erro;
  - separar falha temporária (rede), que tenta de novo com intervalo crescente, de falha definitiva, que fica guardada e visível;
  - conferir que os envios continuam repetíveis sem duplicar registros (feito para criações no 2.2);
  - ~~guardar o dono de cada operação, para não enviá-la com outra conta~~ (antecipado no 2.2);
  - processar a fila também ao retomar o app (ao abrir e ao entrar na conta, já feito).
- **Onde:** `sync_service.dart`, `sync_queue_repository.dart`, `pending_operation.dart`.
- **Pronto quando:** testes cobrem queda de rede no meio do envio, app fechado com pendências, repetição e troca de conta, sem perda nem duplicação.
- **Resultado (28/12/2026):** feito, com 97 testes passando. Conferido no aparelho com o Supabase real.
  - Toda alteração entra na fila antes do envio. A exceção é a finalização, que fica para o 2.5, mas agora espera a fila esvaziar.
  - Falha temporária: tenta de novo sem limite, de 5 segundos a 5 minutos.
  - Recusa do banco: a operação fica guardada com o motivo, e só o que depende dela espera. Ganha nova chance a cada abertura do app.
  - Excluir uma categoria passou a remover os itens dela na nuvem (parte do B12). A exclusão da categoria em si continua recusada até a mudança no banco do 2.4 e, até lá, aparece como falha.

### 2.4 Enviar todas as alterações (B6)

- **Fazer:** enviar a categoria nula ao mover para "Sem categoria". Permitir no banco a exclusão de categorias que já tiveram itens (B12). Enviar `fator_conversao` e definir o total para unidades incompatíveis (B13). Enviar favoritos e a reordenação automática de categorias. Padronizar a cor em um único formato: hoje o valor inicial tem 6 dígitos e o editado tem 8.
- **Pronto quando:** cada ação da tela tem um teste que confere o que é enviado ao banco.
- **Resultado (28/12/2026):** feito, com 102 testes passando. [Migração 005](../database/migrations/005_completar_sincronizacao.sql) aplicada e resultado conferido no aparelho.
  - A migração também corrige os totais e as cores já gravados errado.
  - Unidades incompatíveis usam `fator_conversao` zero, o que resulta em total zero, como no app.
  - Favoritos, ordem e itens movidos para "Sem categoria" antes desta versão só são enviados na próxima alteração (ver 3.1).

### 2.5 Finalizar com segurança (B7)

- **Fazer:** criar uma função no banco que atualize a lista (incluindo `status`) e grave o histórico numa única transação, sem duplicar em caso de repetição. Preencher os snapshots, hoje vazios. Incluir a finalização na fila.
- **Pronto quando:** finalizar offline funciona e, ao reconectar, gera exatamente um registro no histórico, com os itens.
- **Resultado (28/12/2026):** feito, com 107 testes passando. [Migração 006](../database/migrations/006_finalizar_lista.sql) aplicada e resultado conferido no aparelho.
  - A migração também completa o histórico já gravado com os itens que estão na nuvem.
  - Compras antigas que não chegaram ao histórico são enviadas uma única vez por conta.
  - A finalização espera qualquer alteração parada da mesma lista, para o histórico não sair incompleto.
  - A busca abre compras finalizadas nos detalhes do histórico, e não mais na tela de edição.

## Fase 3: suas listas em qualquer aparelho

### 3.1 Ler da nuvem

- **Antes da primeira leitura:** enviar o estado completo das listas de cada conta. Versões anteriores deixaram diferenças na nuvem (favoritos, ordem, itens sem categoria, conteúdo perdido pelo B2 e B3), e ler antes disso apagaria no aparelho o que está certo.
- **Fazer:** baixar listas, categorias, itens e histórico no login, na abertura e ao puxar a tela para atualizar. Continuar mostrando os dados locais enquanto carrega.
- **Pronto quando:** entrar com a conta em uma instalação nova mostra as mesmas listas e o mesmo histórico.
- **Resultado (28/12/2026):** feito, com 120 testes passando. Conferido em 29/12/2026 com dois aparelhos na mesma conta.
  - O APK de release não tinha a permissão de internet, o que impedia o login. Corrigido no manifesto, e falhas na volta do Google agora mostram um aviso.
  - Na primeira vez, o app guarda uma cópia dos dados em `backup_before_cloud_read_<conta>` e corrige a nuvem com o que está no aparelho. Listas que só existem na nuvem são mantidas e aparecem no app.
  - A leitura só substitui os dados do aparelho se nada estiver pendente e nada mudar durante o download.

### 3.2 Combinar alterações

- **Regra proposta:** alterações locais pendentes têm prioridade. Nos demais casos, vale a mais recente, registro por registro. Um registro sem pendência que não existe mais na nuvem foi excluído em outro aparelho.
- **Pronto quando:** testes com dois aparelhos simulados cobrem edição, exclusão e uso offline dos dois lados.
- **Resultado (29/12/2026):** feito, com 131 testes passando. Conferido com dois aparelhos na versão 1.0.1.
  - No primeiro teste, a categoria repetida foi recusada (23505) e o app mostrou "Há alterações sendo enviadas". Esse aviso se repete na versão do passo 3.1, que parava com qualquer recusa; na 3.2 as categorias são unidas.
  - Corrigido na mesma investigação: um aparelho que começou vazio e não concluiu a primeira leitura podia, ao reabrir, excluir da nuvem o que outro aparelho criou.
  - O app aplica as alterações ainda não enviadas sobre o que está na nuvem, campo por campo. No mesmo campo, vale a que chegar por último ao banco.
  - Alterar um item excluído em outro aparelho o traz de volta.
  - Categoria excluída no outro aparelho: os itens ficam sem categoria. Categorias de mesmo nome criadas nos dois viram uma só.
  - Lista excluída ou finalizada no outro aparelho: o que faltava enviar para ela é descartado. O app ainda não avisa quando isso acontece (ver 3.4).

### 3.3 Levar listas de visitante para a conta

- **Fazer:** no primeiro login, perguntar se o usuário quer levar as listas criadas sem conta.
- **Pronto quando:** aceitar envia tudo uma única vez, e recusar mantém as listas no modo visitante.
- **Resultado (29/12/2026):** feito, com 141 testes passando. Conferido no aparelho na versão 1.0.2.
  - Levar move as listas, com itens, categorias e histórico. Elas deixam de aparecer no modo visitante.
  - A "Lista de compras 1" nunca usada é ignorada.
  - "Agora não" vale para aquela conta. Em Configurações, "Levar listas para a conta" aparece enquanto houver listas de visitante.

### 3.4 Mostrar o status

- **Fazer:** indicador discreto de "Sincronizado", "Enviando", "Offline, N pendentes" e "Falha", este com opção de tentar novamente.
- **Pronto quando:** o usuário consegue saber se seus dados já estão na nuvem.
- **Resultado (29/12/2026):** feito, com 153 testes passando. Conferido com dois aparelhos na versão 1.0.4.
  - No primeiro teste, criar uma categoria offline em uma lista já excluída mostrou falha de permissão (42501), em vez do aviso de perda. A RLS responde assim quando a lista não existe mais. Corrigido na 1.0.4.
  - O indicador fica na tela inicial, abaixo do nome, só para quem está na conta. Tocar nele mostra o que falta enviar, o que falhou e o motivo.
  - Uma alteração recusada pode ser reenviada ou descartada, com confirmação. Descartar exige conexão.
  - Recusas causadas por mudanças em outro aparelho, como categoria repetida, fazem o app ler a nuvem e se resolvem sozinhas.
  - Se a lista foi excluída ou finalizada em outro aparelho, um aviso informa quantas alterações se perderam. Ele só some depois de ser visto.
  - Alterar um item ou uma lista que não existe mais na nuvem deixou de passar como sucesso.

## Fase 4: facilidade de uso

### 4.1 Remover becos sem saída

- Ocultar Pagamento, Notificações, Central de ajuda e login com Apple até existirem.
- Criar uma tela simples de "Sobre" e um texto de Privacidade.
- Traduzir "Edit", "Move", "Copy", "Delete" e "Coming soon".
- Ocultar a importação de plano alimentar enquanto a IA estiver adiada, mantendo o código.
- **Pronto quando:** todo botão visível faz algo e todo texto está em português.
- **Resultado (30/12/2026):** feito, com 158 testes passando. Conferido no aparelho na versão 1.0.5.
  - Também corrigidos: "Cadastre-se" no login, que não abria o cadastro; a data da finalização, que estava em mês/dia; e o calendário do sistema, que aparecia em inglês.
  - "Lembrar-me" saiu, porque não tinha efeito: a sessão sempre é mantida. O aceite do cadastro aponta para a tela de Privacidade, já que não há Termos de Uso.
  - "Esqueceu a senha?" e o Google do cadastro ficam ocultos até o 4.2.
  - **Antes de publicar:** acrescentar um contato à tela de Privacidade e permitir excluir a conta.

### 4.2 Completar o acesso à conta

- Implementar "Esqueceu a senha?" com retorno ao app para definir a nova.
- Ligar o botão Google do cadastro ao fluxo que já funciona no login.
- Trocar erros técnicos por mensagens claras.
- **Pronto quando:** cada fluxo foi testado em um aparelho com o Supabase real.
- **Resultado (30/12/2026):** feito, com 168 testes passando. Conferido no aparelho na versão 1.0.7.
  - O link de recuperação abre o app na criação da nova senha, em qualquer tela. Ele só funciona no aparelho que o pediu.
  - Com a confirmação de e-mail ligada, o cadastro avisa para abrir o link em vez de entrar sem conta. Um e-mail já cadastrado também é avisado.
  - Os erros aparecem dentro do painel de login; antes ficavam escondidos atrás dele.
  - **Antes de publicar:** configurar um serviço de envio próprio (SMTP) no Supabase, porque o padrão é só para testes, e traduzir os modelos de e-mail.

### 4.3 Facilitar as ações do item

- Incluir "Concluir" ou "Desmarcar" no menu (F3) e um botão visível para abri-lo, hoje acessível só por toque longo.
- Remover a confirmação ao excluir pelo menu, já que existe "Desfazer".
- **Pronto quando:** todas as ações do item podem ser feitas sem conhecer gestos.
- **Resultado (30/12/2026):** feito, com 173 testes passando. Conferido no aparelho na versão 1.0.8.
  - Tocar no item abre a edição, e o botão de três pontos abre o menu, agora com "Concluir" ou "Desmarcar".
  - Excluir pelo menu não pede mais confirmação e pode ser desfeito.
  - Os valores da lista usam vírgula e separador de milhar.

### 4.4 Agilizar a adição de itens

- Adicionar só pelo nome, com quantidade e preço opcionais.
- Manter o campo aberto para vários itens em sequência.
- Sugerir itens já usados, com a última categoria e unidade.
- Destacar o botão "+" da categoria, hoje quase invisível no tema claro.
- **Pronto quando:** é possível adicionar cinco itens sem fechar e reabrir o formulário.
- **Resultado (30/12/2026):** feito, com 182 testes passando. Conferido no aparelho na versão 1.0.9, exceto a correção abaixo, da 1.0.10.
  - As sugestões vêm das outras listas, com a última quantidade e unidade, mas não o preço. Itens que já estão na lista atual não são sugeridos (decisão confirmada em 30/12/2026).
  - Na 1.0.9, o teclado da Samsung devolvia ao campo o nome recém-adicionado, e o app dizia que o item já existia. A 1.0.10 ignora esse texto. A contagem "(2 no total)" parecia indicar itens repetidos e foi reescrita; sai na próxima versão.
  - Em "Sem categoria", a sugestão vai para a categoria da última vez, se houver uma com o mesmo nome na lista.
  - Quantidades decimais são aceitas. Antes, editar um item com 1,5 kg gravava 1. O limite passou de 999 para 99.999.

### 4.5 Ordenar itens (F1, F2)

- Oferecer A-Z, Z-A, mais novos, mais antigos e ordem manual por arrastar, mantendo os marcados no fim.
- Salvar e sincronizar a escolha.
- **Pronto quando:** a ordem se mantém ao reabrir o app e em outro aparelho.
- **Resultado (30/12/2026):** feito, com 189 testes passando. A [migração 007](../database/migrations/007_ordenacao_dos_itens.sql) foi aplicada, e a sincronização foi conferida na versão 1.0.11.
  - A escolha vale por lista e acompanha a cópia dela. Os marcados ficam sempre no fim.
  - A ordem manual é recuperada depois de usar outra. Para isso, as posições dela começam em 100000 na coluna `ordem`.
  - O menu do item tem "Subir" e "Descer" na ordem manual, sem depender de arrastar.
  - Limite: ao arrastar em uma categoria maior que a tela, ela não rola sozinha.

### 4.6 Validar em uso real (B8)

- ~~Declarar a permissão `INTERNET` no manifesto principal e gerar uma versão de release.~~ Feito no passo 3.1.
- Fazer uma compra completa no aparelho, incluindo perda de sinal no mercado.
- Conferir textos grandes, tema escuro e leitor de tela.
- **Pronto quando:** o roteiro completo passa na versão de release.
- **Resultado (30/12/2026):** revisão de acessibilidade feita, com 250 testes passando, e versão 1.0.12 conferida em uso pelo usuário.
  - Vinte telas são testadas com texto normal e no dobro do tamanho, nos temas claro e escuro. O teste falha se algo estourar, se um botão tiver menos de 48 px ou se não tiver nome para o leitor de tela.
  - Tema escuro: o cartão principal voltou a ser azul, e os nomes das listas ficaram legíveis.
  - O valor da finalização usa a mesma digitação do preço. Antes, "12.50" virava R$ 1.250,00.
  - Não coberto: tela de entrada e uso com o TalkBack ligado.

## Decisões necessárias

Se não houver objeção, seguimos com a recomendação.

| Decisão | Necessária antes de | Recomendação |
|---|---|---|
| Como guardar "Sem categoria" no banco | 2.1 | Usar `categoria_id` nulo, sem a migração 001. O trigger cria uma categoria real que o app teria de reconhecer ao ler |
| Conflito entre aparelhos | 3.2 | Vale a alteração mais recente, por registro |
| Listas de visitante no login | 3.3 | Perguntar ao usuário |
| Importação com IA enquanto adiada | 4.1 | Ocultar o acesso e manter o código |

## Próximo passo

A fase 3 está concluída e conferida com dois aparelhos. As quatro fases estão concluídas. Falta decidir o que vem depois:

- **Publicar na Play Store:** assinatura e identificador próprios, exclusão de conta, contato na tela de Privacidade, envio de e-mails (SMTP) e revogação da chave do pdfRest.
- **Retomar a importação do plano alimentar com IA**, que depende de hospedar o serviço de extração.
