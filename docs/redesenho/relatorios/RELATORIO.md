# B3 — Livre por subrubrica, rodada 2

> Superado em 30/11/2026 por [SUBRUBRICAS-TODOS-OS-CENTROS.md](SUBRUBRICAS-TODOS-OS-CENTROS.md): a causa no 30.110 era tarifa bancária, e os valores do cenário de exemplo abaixo mudaram.

O acordeão da aba **Dinheiro** passou a limitar a soma dos valores exibidos ao livre do código e da rubrica. Os valores positivos são conferidos na ordem da tabela. Quando um item inteiro não cabe, ele fica com traço e a ajuda informa o motivo. Um item negativo, numa rubrica com saldo, fica com traço: o valor já está descontado do livre. Com isso, os itens positivos e a linha **Livre sem divisão por item** somados nunca passam do total oficial.

No caso fictício de `d7b4975`, os itens calculados dão R$ 25 e R$ 60, e uma despesa fora da lista reduz o livre da rubrica a R$ 65. A tela mostra R$ 25, um traço e R$ 40 sem divisão. Quando há R$ 55 na rubrica, um item deficitário de −R$ 25 e outro sem dado, os dois ficam com traço e a linha sem divisão mostra os R$ 55 oficiais.

O [diagnóstico](DIAGNOSTICO-SUBRUBRICAS.md) registra as fontes, as regras e os casos fictícios. A atribuição de lançamentos sem vínculo ou de compromissos conhecidos apenas no total depende de informação na origem.

## Como conferir à mão

1. Rode `npm run dev --prefix app -- --mode exemplo`.
2. Abra **Bacia do Cerrado Norte · 30.901**, vá a **Dinheiro** e expanda **Serviços de terceiros (PJ)**. No endereço local do Vite, a rota é `/controle-financeiro-lapig/v2/#/projeto/00000000-0000-4000-8000-000000030901/dinheiro`.
3. Confira R$ 5.649,25 em **Inscrições em eventos**, traço em **Consultoria técnica** e R$ 8.450,75 em **Livre sem divisão por item**. Os valores visíveis somam R$ 14.100,00, o livre da rubrica.
4. Abra a ajuda do traço da consultoria por clique, toque ou teclado. O livre calculado da consultoria é R$ 10.000,00. Ele cabe sozinho na rubrica, mas faria a soma chegar a R$ 15.649,25. A nota abaixo da tabela indica R$ 1.549,25 de realizado vinculado a uma linha fora da lista.

## O que conferir no 30.110 na segunda-feira

Em **Dinheiro**, abra a rubrica de serviços e selecione **Ver origem dos valores**. Compare o rótulo e o previsto de **Inscrições** no remanejamento ativo com os lançamentos correspondentes no balancete vigente. Procure primeiro despesas classificadas só na rubrica ou vinculadas a uma descrição de plano anterior. Depois, confira se há gasto em linha zerada ou genérica e se ele reduz o saldo da rubrica abaixo da soma dos itens. Se houver lançamentos sem vínculo, confirme se algum pertence a inscrições antes de usar o livre individual. A causa no 30.110 segue pendente de conferência.

## Validação local

- Lint da raiz aprovado. Na suíte da raiz, 922 testes passaram e 19 foram pulados.
- Os 436 testes do app passaram com `npm.cmd test --prefix app -- --configLoader runner --maxWorkers 1`. Na execução simultânea com a suíte da raiz, falharam um teste de filtros de Bolsistas por tempo limite e um teste da aba Documentos por não encontrar os botões esperados. Ambos passaram na execução isolada.
- O teste de propriedade verifica 10.368 combinações em centavos, com itens no mesmo código e em códigos com limites distintos. Confere a soma exata, os dois limites acumulados e a faixa da linha sem divisão. Os testes com quatro itens também verificam que um déficit não aumenta o teto para os demais valores e que o próximo item ainda é avaliado após um traço.
- O build e as verificações de estilo e de ausência de dados de exemplo no bundle passaram. O esbuild recebeu acesso negado ao carregar a configuração padrão dos testes e do build neste ambiente. No build, o contorno foi a API do Vite com `configLoader: 'runner'` e `envFile: false`. O Vite emitiu um aviso de tamanho de bundle.
- Em 30/11/2026, uma revisão achou que um déficit exibido ainda inflava a linha sem divisão (−25, 30 e 50 numa rubrica de R$ 55). O caso foi corrigido e entrou no teste de propriedade.
- A conferência visual no navegador, em modo exemplo, foi feita em 30/11/2026. Os commits são locais, no ramo `rodada/subrubricas`, sem push.
