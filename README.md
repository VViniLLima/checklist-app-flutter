# CheckListApp

Aplicativo Flutter de lista de compras que transforma planos alimentares em listas organizadas por setor.

> **Estado atual:** MVP em desenvolvimento. A gestão manual de listas funciona localmente. O envio para a nuvem e a importação de plano alimentar existem, mas ainda têm lacunas importantes (veja [Problemas conhecidos](#problemas-conhecidos)).

## Sumário

- [Objetivo](#objetivo)
- [Funcionalidades implementadas](#funcionalidades-implementadas)
- [Funcionalidades parciais](#funcionalidades-parciais)
- [Problemas conhecidos](#problemas-conhecidos)
- [Funcionalidades a implementar](#funcionalidades-a-implementar)
- [Ordem sugerida](#ordem-sugerida)
- [Arquitetura](#arquitetura)
- [Como executar](#como-executar)
- [Testes](#testes)
- [Documentação complementar](#documentação-complementar)

## Objetivo

Quem segue uma dieta prescrita por nutricionista precisa converter o plano alimentar em compras. O app pretende automatizar esse caminho:

1. O usuário envia o plano alimentar em PDF.
2. Uma IA extrai as refeições, suas opções e os ingredientes.
3. O usuário escolhe as opções que pretende seguir.
4. O app monta a lista, separada por setor do mercado.
5. Durante a compra, o usuário marca itens, registra preços e acompanha o total.
6. Ao finalizar, a compra vai para o histórico de gastos.

**Público:** pessoas em dieta, famílias que compram juntas e, numa fase futura, nutricionistas e seus pacientes. O app também funciona como lista de compras comum, sem plano alimentar e sem conta.

## Funcionalidades implementadas

### Listas

- Criar, renomear, duplicar, excluir e favoritar várias listas.
- Progresso e valor estimado por lista.
- Tela inicial com resumo de gastos do mês, últimas listas acessadas e grupos de favoritas, incompletas e completas.

### Categorias (setores)

- Criar, renomear, excluir (com os itens) e recolher/expandir.
- Escolher a cor em uma paleta e reordenar por arrastar.
- Categorias concluídas vão automaticamente para o fim.

### Itens

- Adicionar e editar nome, quantidade, unidade e preço.
- Cálculo do total com conversão entre mg/g/kg e ml/L.
- Marcar pelo checkbox ou arrastando para a direita. Itens marcados vão para o fim.
- Excluir pelo menu ou arrastando para a esquerda, com opção de desfazer.
- Mover ou copiar para outra categoria pelo menu de toque longo.
- Totais "Estimado" e "No carrinho".

### Finalização e histórico

- Finalizar a lista registrando local, data e valor gasto.
- Histórico com total, média e filtros (todos, este mês, últimos 3 meses).
- Detalhe da compra, com PDF para compartilhar ou baixar.

### Busca, conta e aparência

- Busca por listas, categorias e itens, com termos recentes e navegação até o resultado.
- Cadastro e login por e-mail e senha, login com Google, logout e uso sem conta.
- Dados locais separados por usuário ou visitante.
- Edição de nome, senha, idade e localização (idade e localização ficam só no aparelho).
- Temas claro e escuro.

## Funcionalidades parciais

| Área | O que já existe | O que falta |
|---|---|---|
| **Importação do plano alimentar** | Seleção e envio do PDF, escolha das refeições, remoção de itens repetidos e criação da lista com categorias | O serviço de extração não está neste repositório e o endereço é um IP de rede local fixo no código. As quantidades do plano são ignoradas (todo item entra como 1 und), e os itens não são marcados com origem `llm` |
| **Formatos de arquivo** | PDF | A tela inicial anuncia DOC, DOCX e Excel, que não são aceitos |
| **Sincronização** | Envio de listas, categorias e itens ao Supabase, com fila para falhas | Não há leitura da nuvem: em outro aparelho, as listas não aparecem. Favoritos, duplicação e a reordenação automática de categorias ficam só no aparelho |
| **Status da sincronização** | `SyncService` expõe estado, pendências e último erro | Nenhuma tela mostra essas informações |
| **Finalização na nuvem** | Atualiza a lista e grava em `historico_de_listas` | Não é atômica, não entra na fila offline e grava os snapshots de itens e lista vazios |
| **Login** | E-mail/senha e Google (na tela de entrada) | "Esqueceu a senha?", Apple e o botão Google do cadastro mostram "Coming soon" |
| **Configurações** | Perfil, tema e sessão | Pagamento, Notificações, Central de ajuda, Sobre e Privacidade não têm ação |
| **Idioma** | Interface em português | O menu do item ("Edit", "Move", "Copy", "Delete") e alguns avisos estão em inglês |

## Problemas conhecidos

A causa de B2 a B4 foi reproduzida com testes temporários, sem acesso ao Supabase real. Os demais, e os efeitos na nuvem, foram identificados por leitura do código.

| ID | Problema | Impacto |
|---|---|---|
| **B2** | Ao sincronizar uma lista criada offline, o ID muda, mas categorias e itens continuam salvos sob o ID antigo | O conteúdo pode sumir ao recarregar a lista |
| **B3** | Categorias e itens enfileirados com o ID temporário da lista são ignorados e removidos da fila como se tivessem sido enviados | O conteúdo não chega à nuvem, sem aviso |
| **B4** | A lista duplicada reutiliza os IDs dos itens e categorias da original e não é criada no Supabase | Com login, editar a cópia pode alterar a original na nuvem |
| **B5** | Após falhas repetidas, a operação é removida da fila. O `SyncService` registra o erro, mas nenhuma tela o mostra | Perda silenciosa de alterações pendentes |
| **B6** | Atualizações com valor nulo não são enviadas | Desmarcar um item não limpa `completo_em`, e mover para "Sem categoria" não atualiza a nuvem |
| **B7** | A finalização é salva localmente mesmo quando o envio à nuvem falha | O app mostra erro, mas a lista já está no histórico local |
| **B8** | A permissão `INTERNET` só está declarada nos manifestos Android de debug e profile | Verificar o manifesto final antes de publicar: sem ela, o app não acessa a rede em release |
| **B9** | O `.env` é empacotado como asset do app | Qualquer chave nele pode ser extraída do instalador. Só valores públicos devem ficar ali |

## Funcionalidades a implementar

Itens do planejamento inicial que ainda não existem no código.

### Listas e itens

- **F1.** Ordenação dos itens por categoria (A-Z, Z-A, mais novos, mais antigos).
- **F2.** Reordenar itens por arrastar.
- **F3.** Opção "Concluir" no menu do item.
- **F4.** Exibição das categorias lado a lado (estilo kanban), ainda a validar.

### Plano alimentar e IA

- **F5.** Salvar planos processados para criar novas listas sem reenviar o arquivo.
- **F6.** Calcular quantidades pela gramatura do plano e número de dias.
- **F7.** Mostrar alimentos substitutos no item.
- **F8.** Aceitar outros formatos, como imagem (OCR), Word e planilha.
- **F9.** Usar voz para escolher refeições e adicionar itens.

### Inventário

- **F10.** Dar entrada no estoque ao marcar um item como comprado.
- **F11.** Dar baixa ao marcar uma refeição como realizada.
- **F12.** Alertar sobre estoque baixo e sugerir reposição.

### Compartilhamento

- **F13.** Link web para acessar a lista sem instalar o app, com expiração e PIN opcional.
- **F14.** Edição colaborativa em tempo real.

### Negócio

- **F15.** Créditos, plano gratuito e assinatura premium.
- **F16.** Módulo para nutricionistas, com painel de pacientes e envio de planos.
- **F17.** Adequação à LGPD: consentimento, privacidade e exclusão de dados. Planos alimentares podem conter dados pessoais de saúde.

## Ordem sugerida

O foco atual é a sincronização com o Supabase e a facilidade de uso. O passo a passo está no [plano de ação](implementations/plano_de_acao.md).

| Etapa | Foco | Itens |
|---|---|---|
| **1. Estabilizar** | Correções locais e testes | B1, B10 e B11 (corrigidos) |
| **2. Enviar com segurança** | Esquema do banco, IDs, fila e finalização | B2 a B7 |
| **3. Ler da nuvem** | Listas em qualquer aparelho, conflitos e status | Sincronização parcial |
| **4. Facilitar o uso** | Acesso à conta, ações do item, adição rápida e ordenação | B8, F1 a F3, login e configurações parciais |
| **Depois** | Importação com IA, inventário, compartilhamento, publicação e monetização | B9, F4 a F17 |

## Arquitetura

| Camada | Tecnologia |
|---|---|
| App | Flutter e Dart |
| Estado | `provider` (`ChangeNotifier`) |
| Dados locais | `shared_preferences` (JSON) |
| Nuvem e autenticação | Supabase |
| Conectividade | `connectivity_plus` |
| PDF | `pdf`, `printing` |
| Extração do plano | Serviço HTTP externo |

```text
lib/
├── main.dart                # Inicialização
├── app_providers.dart       # Ligação das dependências
├── config/                  # Endereço do serviço de extração
├── core/                    # Sincronização, identidade, tema e utilitários
└── features/
    ├── auth/                # Login e cadastro
    ├── history/             # Geração de PDF
    ├── import_meals/        # Seleção de refeições
    ├── profile/             # Edição de perfil
    ├── shopping_list/       # Listas, itens, busca, histórico e configurações
    └── splash/              # Entrada
database/migrations/         # Scripts SQL
```

### Fluxo de dados

```text
Ação na tela → ShoppingListController → salva localmente → atualiza a tela
                        │
                        └─ com login → Supabase
                                         └─ falha → fila local → SyncService tenta de novo
```

Visitantes usam somente o armazenamento local.

### Tabelas no Supabase

| Tabela | Conteúdo |
|---|---|
| `listas_do_usuario` | Listas |
| `categorias_da_lista` | Categorias |
| `itens_da_lista` | Itens, com exclusão lógica em `removido_em` |
| `historico_de_listas` | Compras finalizadas |

O repositório não contém o script de criação dessas tabelas nem as políticas de acesso (RLS).

### Contrato do serviço de extração

`POST /extract-json`, multipart, com o PDF no campo `file`. O app espera resposta em até 120 segundos:

```json
{
  "meal_options": [
    {
      "meal_name": "Café da manhã - Opção 1",
      "items": [{ "item": "Aveia", "category": "Mercearia" }]
    }
  ]
}
```

Os nomes `N8n*` no código vêm de uma integração anterior com o n8n. O `PdfRestService` também existe, mas não é usado.

## Como executar

**Pré-requisitos:** Flutter 3.38.4 ou superior, Dart 3.10.4 ou superior e um projeto Supabase com as tabelas acima.

1. Instale as dependências:

   ```bash
   flutter pub get
   ```

2. Crie o arquivo `.env` na raiz. Ele não é versionado e é necessário para compilar:

   ```env
   SUPABASE_URL=
   SUPABASE_ANON_KEY=
   ```

   `PDFREST_API_KEY` só é lida pelo serviço não utilizado e pode ser omitida.

3. Para o login com Google, siga [docs/google_oauth_login.md](docs/google_oauth_login.md).

4. Para importar planos, ajuste `kLocalExtractBaseUrl` em [lib/config/n8n_config.dart](lib/config/n8n_config.dart).

5. Execute:

   ```bash
   flutter run
   ```

O projeto tem pastas para Android, iOS, web, Linux, macOS e Windows. O retorno do login com Google está documentado apenas para Android e iOS, e o envio do plano usa `dart:io`, incompatível com a web.

## Testes

```bash
flutter test
```

```bash
flutter analyze
```

Situação em 28/12/2026: **os 72 testes passam**. Os testes de sincronização usam conectividade e Supabase simulados, portanto não validam o banco real.

## Documentação complementar

- [implementations/plano_de_acao.md](implementations/plano_de_acao.md): plano de ação atual.
- [AUTHENTICATION.md](AUTHENTICATION.md): autenticação com Supabase.
- [docs/google_oauth_login.md](docs/google_oauth_login.md): configuração do login com Google.
- [docs/SYNC_UPDATES.md](docs/SYNC_UPDATES.md) e [docs/SYNC_UPDATES_V2.md](docs/SYNC_UPDATES_V2.md): sincronização.
- [CONTEXT.md](CONTEXT.md): descrição do MVP original, desatualizada em relação ao código.
- PDF "Rascunho Inicial do Planejamento", na raiz: visão completa do produto.
