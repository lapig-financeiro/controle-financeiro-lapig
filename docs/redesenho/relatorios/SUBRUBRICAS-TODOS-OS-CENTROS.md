# Todo gasto numa subrubrica (30/11/2026)

## De onde veio

A tela não dizia quanto havia livre para inscrições no 30.110. A consulta só de leitura (MCP do Buriti) mostrou que o único gasto da rubrica era uma tarifa bancária sem item. Em 9 centros havia gasto em rubricas com itens no plano e sem item no lançamento, por cinco motivos: conta sem regra, plano ativado depois do balancete, conta na letra errada, conta que paga mais de um item e tarifa bancária. O Victor aprovou a classificação conta a conta, menos a medicina no trabalho, que é encargo de CLT.

## O que muda

- **Banco (077, não aplicada):** o item é resolvido na leitura, por `lancamentos_por_item`. A ordem é item gravado que existe no plano, divisão da conta, regra do projeto, item bancário e item único. Se nada servir, continua sem item. `conta_item_divisao` guarda a conta que paga mais de um item, por valor fixo; o excedente volta a ser pergunta.
- **Dados da 077:** 25 regras, a divisão da gráfica do 30.106 (dedução, a confirmar com a FUNAPE) e a troca de letra de duas contas: medicina no trabalho (30.111, b → a.enc) e DAO 00072 (78.215, b → dao). Só essas duas mudam o realizado por rubrica. O total de cada centro não muda.
- **Tarifa bancária (padrão aprovado):** sai dos itens, a não ser que o plano tenha item bancário. Até 0,5% do previsto do centro, vira uma nota abaixo da tabela. Acima disso, vira uma linha. Nenhum item oferece mais que o livre oficial da rubrica; a soma dos itens pode passar dele só pela tarifa, e a nota diz quanto.
- **Divisão completa:** quando todos os itens são conhecidos e fecham com o livre, o item estourado aparece com o valor negativo e uma nota lembra que o limite é o livre da rubrica. Fora disso vale a regra do `DIAGNOSTICO-SUBRUBRICAS.md`.
- **Revisão do balancete (site atual):** conta em rubrica com vários itens e sem item entra em "Precisa de você", com a soma e a opção de salvar a regra.

## Conferência

- `node tools/replica-local/rodar-077-pglite.mjs`: regras, divisão, tarifa, item único, soma por rubrica, trava de item fora do plano, remanejamento, acesso, barreira e idempotência.
- Simulação local com os números de 20 centros lidos em 30/11 (fora do repositório): o gasto sem item caiu a zero, a tarifa ficou à parte, e o realizado por rubrica só mudou nas duas trocas de letra e no ganho econômico do 30.113 (o único centro cujo total muda: +160.000,00 de gasto que não era contado). A simulação supôs comprometido zero.

## Em aberto

- 78.215: a 077 tira do plano "Receita Total" e "Rendimentos Total" (ok do Victor). A vigência nova, 31/03/2027, entra pela tela de termos.
- Quatro contas sem rubrica: são saídas, pelo débito em 7.1.3 e pelo fechamento dos balancetes. A do 30.113 vira ganho econômico (`conta_rubrica_projeto`), a do 30.111 vira pendência (Mariana) e as duas do 30.076 ficam fora, por decisão do Victor.
- O 5º aditivo do 78.215 traz duas leituras para o fim da vigência. Por decisão do Victor, vale 31/03/2027 até esclarecer com a FUNAPE, com pendência aberta. O termo entra por `registrar_termo_contrato_v2`, fora do repositório.
- Antes de aplicar: revisão por outra IA, ensaio no cofre e ok do Victor. Um balancete ou plano novo até lá muda o efeito; a migração para se um item citado sair do plano ativo.
