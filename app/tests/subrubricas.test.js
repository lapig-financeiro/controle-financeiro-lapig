import { describe, expect, it } from 'vitest';
import {
  chaveItemPlano, conciliarLivreSubrubricas, execucaoConferida, execucaoDoItem,
  indexarExecucaoRubricas, subrubricasDoPlano,
} from '../src/servicos/subrubricas.js';

// Rubrica sintética no formato de get_previsto_vs_realizado (053).
function rubricaExecucao(extra = {}) {
  return {
    rubrica_code: 'e', previsto: 180, realizado: 125,
    previsto_sem_descricao: 0, realizado_sem_item: 0,
    detalhes: [
      { descricao: 'Material gráfico', previsto: 100, realizado: 125, saldo: -25 },
      { descricao: 'Peças', previsto: 80, realizado: 0, saldo: 80 },
    ],
    contas: [{ item: 'MATERIAL GRAFICO', realizado: 125 }],
    ...extra,
  };
}

const rubricaSaldo = (extra = {}) => ({ rubrica_code: 'e', previsto: 180, realizado: 125, compromissos: 0, ...extra });
const linha = (rotulo, valor) => ({ rotulo, valor });

describe('chaveItemPlano', () => {
  it('reproduz public.norm_item: sem acento, sem caixa e sem pontuação', () => {
    expect(chaveItemPlano('  "Serviços técnicos especializaos "')).toBe('servicos tecnicos especializaos');
    expect(chaveItemPlano('ÇÃO-Ê/Peças')).toBe('cao e pecas');
    expect(chaveItemPlano(null)).toBe('');
  });
});

describe('indexarExecucaoRubricas', () => {
  it('fecha quando contas, itens e valor sem item batem com o total', () => {
    const detalhe = indexarExecucaoRubricas([rubricaExecucao()]).get('e');
    expect(detalhe.fecha).toBe(true);
    expect(detalhe.temSemItem).toBe(false);
    expect(detalhe.itens.get('material grafico').vinculado).toBe(true);
    expect(detalhe.itens.get('pecas').vinculado).toBe(false);
    expect(execucaoConferida(detalhe, rubricaSaldo())).toBe(true);
  });

  it('não fecha quando a soma das contas difere do realizado da rubrica', () => {
    const detalhe = indexarExecucaoRubricas([rubricaExecucao({ realizado: 135 })]).get('e');
    expect(detalhe.fecha).toBe(false);
    expect(execucaoConferida(detalhe, rubricaSaldo({ realizado: 135 }))).toBe(false);
  });

  it('marca valor sem item quando uma conta não casa com nenhum item', () => {
    const detalhe = indexarExecucaoRubricas([rubricaExecucao({
      realizado: 150, realizado_sem_item: 25,
      contas: [{ item: 'Material gráfico', realizado: 125 }, { item: null, realizado: 25 }],
    })]).get('e');
    expect(detalhe.fecha).toBe(true);
    expect(detalhe.temSemItem).toBe(true);
  });

  it('não confere quando o previsto do getSaldoLivre diverge', () => {
    const detalhe = indexarExecucaoRubricas([rubricaExecucao()]).get('e');
    expect(execucaoConferida(detalhe, rubricaSaldo({ previsto: 181 }))).toBe(false);
  });
});

describe('execucaoDoItem', () => {
  const detalhe = () => indexarExecucaoRubricas([rubricaExecucao()]).get('e');

  it('devolve realizado e livre do item quando tudo confere', () => {
    expect(execucaoDoItem(detalhe(), rubricaSaldo(), linha('Material gráfico', 100), true, false))
      .toEqual({ realizado: 125, compromissos: 0, saldo_livre: -25 });
  });

  it('recusa rótulo que aparece duas vezes na rubrica (ambíguo)', () => {
    expect(execucaoDoItem(detalhe(), rubricaSaldo(), linha('Material gráfico', 100), false, false)).toBeNull();
  });

  it('recusa rótulo com CPF mascarado', () => {
    expect(execucaoDoItem(detalhe(), rubricaSaldo(), linha('Material gráfico ***.***.***-**', 100), true, false)).toBeNull();
  });

  it('recusa quando o previsto da linha não é o do item', () => {
    expect(execucaoDoItem(detalhe(), rubricaSaldo(), linha('Material gráfico', 90), true, false)).toBeNull();
  });

  it('não reparte compromissos entre vários itens', () => {
    expect(execucaoDoItem(detalhe(), rubricaSaldo({ compromissos: 40 }), linha('Peças', 80), true, false))
      .toEqual({ realizado: 0, compromissos: null, saldo_livre: null });
  });

  it('item único leva os compromissos da rubrica inteira', () => {
    const unico = indexarExecucaoRubricas([rubricaExecucao({
      previsto: 100,
      detalhes: [{ descricao: 'Material gráfico', previsto: 100, realizado: 125, saldo: -25 }],
    })]).get('e');
    expect(execucaoDoItem(unico, rubricaSaldo({ previsto: 100, compromissos: 10 }), linha('Material gráfico', 100), true, true))
      .toEqual({ realizado: 125, compromissos: 10, saldo_livre: -35 });
  });

  it('esconde o realizado de item sem vínculo quando há valor sem item', () => {
    const comSemItem = indexarExecucaoRubricas([rubricaExecucao({
      realizado: 150, realizado_sem_item: 25,
      contas: [{ item: 'Material gráfico', realizado: 125 }, { item: null, realizado: 25 }],
    })]).get('e');
    const rubrica = rubricaSaldo({ realizado: 150 });
    expect(execucaoDoItem(comSemItem, rubrica, linha('Peças', 80), true, false))
      .toEqual({
        realizado: null, compromissos: 0, saldo_livre: null,
        motivoLivre: 'Há lançamentos sem item atribuído neste código.',
      });
    expect(execucaoDoItem(comSemItem, rubrica, linha('Material gráfico', 100), true, false))
      .toEqual({ realizado: 125, compromissos: 0, saldo_livre: -25 });
  });

  it('preserva a incerteza de um item sem vínculo quando gasto e estorno sem item se anulam', () => {
    const comEstorno = indexarExecucaoRubricas([rubricaExecucao({
      contas: [
        { item: 'Material gráfico', realizado: 125 },
        { item: null, realizado: 25 },
        { item: null, realizado: -25 },
      ],
    })]).get('e');
    expect(comEstorno.fecha).toBe(true);
    expect(execucaoDoItem(comEstorno, rubricaSaldo(), linha('Peças', 80), true, false).saldo_livre).toBeNull();
  });

  it('recusa o item quando o realizado diverge das suas contas mesmo com o total fechado', () => {
    const trocado = indexarExecucaoRubricas([rubricaExecucao({
      contas: [{ item: 'Material gráfico', realizado: 115 }, { item: 'Peças', realizado: 10 }],
    })]).get('e');
    expect(trocado.fecha).toBe(true);
    expect(execucaoDoItem(trocado, rubricaSaldo(), linha('Material gráfico', 100), true, false)).toBeNull();
  });
});

const folhaPlano = (rotulo, valor, id = rotulo) => ({
  rotulo, valor, ref: { alvo_tabela: 'plano_rubricas', campo: 'valor_previsto', alvo_id: id },
});
const grupoServicos = { grupo_code: 'b', grupo_name: 'Serviços' };
const itemServico = (descricao, previsto, realizado) => ({ descricao, previsto, realizado, saldo: previsto - realizado });
const somaLivres = (linhas) => linhas.reduce((s, l) => s + Math.round((l.saldo_livre ?? 0) * 100), 0) / 100;
const livres = (linhas) => linhas.map(({ saldo_livre }) => saldo_livre);

function conciliarServicos({ previsto, realizado, compromissos = 0, itens, linhas, semDescricao = 0, irma }) {
  const rubrica = {
    grupo_code: 'b', rubrica_code: 'b', previsto, realizado, compromissos,
    saldo_livre: previsto - realizado - compromissos,
  };
  const execucao = indexarExecucaoRubricas([{
    rubrica_code: 'b', previsto, realizado, previsto_sem_descricao: semDescricao, realizado_sem_item: 0,
    detalhes: itens, contas: itens.map((item) => ({ item: item.descricao, realizado: item.realizado })),
  }]);
  const exibidos = subrubricasDoPlano(
    { partes: [{ chave: 'rubrica:b:previsto', partes: linhas }] },
    grupoServicos, irma ? [rubrica, irma] : [rubrica], execucao,
  );
  return conciliarLivreSubrubricas(exibidos, rubrica.saldo_livre + (irma?.saldo_livre ?? 0), { temBalancete: true });
}

describe('livre das subrubricas na tabela', () => {
  it('inclui na diferença o remanejamento negativo, a linha genérica e o previsto sem descrição', () => {
    const linhas = conciliarServicos({
      previsto: 205, realizado: 105, semDescricao: 20,
      itens: [
        itemServico('Inscrições', 100, 75), itemServico('Apoio', 80, 20),
        itemServico('Remanejamento', -10, 5), itemServico('Serviços', 15, 5),
      ],
      linhas: [
        folhaPlano('Inscrições', 100), folhaPlano('Apoio', 80),
        folhaPlano('Remanejamento', -10), folhaPlano('Serviços', 15), folhaPlano('Serviços', 20, 'sem-descricao'),
      ],
    });
    expect(linhas.map(({ rotulo }) => rotulo)).toEqual(['Inscrições', 'Apoio', 'Livre sem divisão por item']);
    expect(livres(linhas)).toEqual([25, 60, 15]);
  });

  it('mantém sem atribuição os rótulos que a RPC agregou pela mesma chave', () => {
    const linhas = conciliarServicos({
      previsto: 180, realizado: 80,
      itens: [itemServico('Evento', 100, 60), itemServico('Apoio', 80, 20)],
      linhas: [folhaPlano('Evento', 60), folhaPlano('EVÊNTO!', 40), folhaPlano('Apoio', 80)],
    });
    expect(livres(linhas)).toEqual([null, null, 60, 40]);
  });

  it('recusa a divisão dos itens cujo previsto mudou sem alterar o total', () => {
    const linhas = conciliarServicos({
      previsto: 205, realizado: 115,
      itens: [itemServico('Inscrições', 100, 75), itemServico('Apoio', 80, 20), itemServico('Taxa de evento', 25, 20)],
      linhas: [folhaPlano('Inscrições', 100), folhaPlano('Apoio', 90), folhaPlano('Taxa de evento', 15)],
    });
    expect(livres(linhas)).toEqual([25, null, null, 65]);
  });

  it.each([40, 85])('mantém o compromisso de %s no total quando o código tem dois itens', (compromissos) => {
    const linhas = conciliarServicos({
      previsto: 180, realizado: 95, compromissos,
      itens: [itemServico('Inscrições', 100, 75), itemServico('Apoio', 80, 20)],
      linhas: [folhaPlano('Inscrições', 100), folhaPlano('Apoio', 80)],
    });
    expect(livres(linhas)).toEqual(compromissos === 85 ? [null, null, 0] : [null, null, 45]);
    expect(linhas[0].motivoLivre).toContain('comprometido');
  });

  it('mostra zero de livre quando a única linha cobre toda a taxa a reter', () => {
    const linhas = conciliarServicos({
      previsto: 100, realizado: 75, compromissos: 25,
      itens: [itemServico('Taxa a reter', 100, 75)], linhas: [folhaPlano('Taxa a reter', 100)],
    });
    expect(livres(linhas)).toEqual([0]);
    expect(linhas[0].compromissos).toBe(25);
  });

  it.each([
    { adicional: 30, esperado: [25, null, 30] },
    { adicional: 100, esperado: [null, null, -15] },
    { adicional: -10, esperado: [25, 60, 10] },
  ])('fecha com um código inteiro fora da lista que realizou $adicional', ({ adicional, esperado }) => {
    const linhas = conciliarServicos({
      previsto: 180, realizado: 95,
      itens: [itemServico('Inscrições', 100, 75), itemServico('Apoio', 80, 20)],
      linhas: [folhaPlano('Inscrições', 100), folhaPlano('Apoio', 80)],
      irma: { grupo_code: 'b', rubrica_code: 'b.irma', previsto: 0, realizado: adicional, saldo_livre: -adicional },
    });
    expect(livres(linhas)).toEqual(esperado);
  });

  it('preserva o saldo oficial de um código inteiro mesmo sem a execução por descrição', () => {
    const filho = {
      grupo_code: 'b', rubrica_code: 'b.apoio', rubrica_name: 'Apoio',
      previsto: 80, realizado: 40, compromissos: 5, saldo_livre: 35,
    };
    for (const falhaExecucao of [false, true]) {
      const execucao = falhaExecucao ? new Map() : indexarExecucaoRubricas([
        rubricaExecucao({ rubrica_code: 'b.apoio' }),
      ]);
      const itens = subrubricasDoPlano(null, grupoServicos, [filho], execucao);
      expect(livres(conciliarLivreSubrubricas(itens, 50, { temBalancete: true, falhaExecucao })))
        .toEqual([35, 15]);
    }
  });

  it('preserva o livre quando a única folha representa o código filho e a consulta por item falha', () => {
    const filho = {
      grupo_code: 'b', rubrica_code: 'b.apoio', rubrica_name: 'Apoio',
      previsto: 80, realizado: 40, compromissos: 5, saldo_livre: 35,
    };
    const arvore = { partes: [{ chave: 'rubrica:b.apoio:previsto', partes: [folhaPlano('Apoio', 80)] }] };
    const itens = subrubricasDoPlano(arvore, grupoServicos, [filho], new Map());
    const linhas = conciliarLivreSubrubricas(itens, 50, { temBalancete: true, falhaExecucao: true });
    expect(livres(linhas)).toEqual([35, 15]);
  });

  it('não atribui à linha de um código só com estorno que ficou fora do resumo oficial', () => {
    const noGrupo = { partes: [
      { chave: 'rubrica:b:previsto', partes: [folhaPlano('Inscrições', 100)] },
      { chave: 'rubrica:b.irma:previsto', partes: [folhaPlano('Apoio', 10), folhaPlano('Remanejamento', -10)] },
    ] };
    const rubricas = [{
      grupo_code: 'b', rubrica_code: 'b', previsto: 100, realizado: 75, compromissos: 0, saldo_livre: 25,
    }];
    const execucao = indexarExecucaoRubricas([
      {
        rubrica_code: 'b', previsto: 100, realizado: 75, previsto_sem_descricao: 0, realizado_sem_item: 0,
        detalhes: [itemServico('Inscrições', 100, 75)], contas: [{ item: 'Inscrições', realizado: 75 }],
      },
      {
        rubrica_code: 'b.irma', previsto: 0, realizado: -5, previsto_sem_descricao: 0, realizado_sem_item: 0,
        detalhes: [itemServico('Apoio', 10, -5), itemServico('Remanejamento', -10, 0)],
        contas: [{ item: 'Apoio', realizado: -5 }],
      },
    ]);
    const exibidos = subrubricasDoPlano(noGrupo, grupoServicos, rubricas, execucao);
    const conciliados = conciliarLivreSubrubricas(exibidos, 25, { temBalancete: true });
    expect(livres(conciliados)).toEqual([25, null, 0]);
  });
});

describe('tarifa bancária da FUNAPE', () => {
  const TARIFA = '7.1.3.05.01.00054';
  const execucao = (contas, detalhes, previsto) => {
    const realizado = contas.reduce((s, c) => s + c.realizado, 0);
    const semItem = contas.filter((c) => !c.item).reduce((s, c) => s + c.realizado, 0);
    return indexarExecucaoRubricas([{
      rubrica_code: 'b', previsto, realizado, previsto_sem_descricao: 0, realizado_sem_item: semItem,
      detalhes: detalhes.map(([descricao, valor]) => {
        const gasto = contas.filter((c) => c.item === descricao).reduce((s, c) => s + c.realizado, 0);
        return { descricao, previsto: valor, realizado: gasto, saldo: valor - gasto };
      }),
      contas,
    }]);
  };
  const montar = (contas, detalhes, opcoes = {}) => {
    const previsto = detalhes.reduce((s, [, v]) => s + v, 0);
    const mapa = execucao(contas, detalhes, previsto);
    const realizado = contas.reduce((s, c) => s + c.realizado, 0);
    const rubrica = {
      grupo_code: 'b', rubrica_code: 'b', previsto, realizado, compromissos: 0, saldo_livre: previsto - realizado,
    };
    const itens = subrubricasDoPlano(
      { partes: [{ chave: 'rubrica:b:previsto', partes: detalhes.map(([d, v]) => folhaPlano(d, v)) }] },
      grupoServicos, [rubrica], mapa,
    );
    return {
      detalhe: mapa.get('b'),
      linhas: conciliarLivreSubrubricas(itens, rubrica.saldo_livre, {
        temBalancete: true, tarifas: new Map([['b', mapa.get('b').tarifaCentavos]]), ...opcoes,
      }),
    };
  };

  it('não esconde os itens quando o único gasto é a tarifa', () => {
    const { detalhe, linhas } = montar(
      [{ conta_codigo: TARIFA, item: null, realizado: 7.05 }], [['Publicação', 150], ['Inscrição', 80]]);
    expect(livres(linhas)).toEqual([150, 80]);
    expect(linhas.map((l) => l.realizado)).toEqual([0, 0]);
    expect(detalhe).toMatchObject({ temSemItem: false, tarifaCentavos: 705, realizadoSemItem: 0, fecha: true });
  });

  it('soma a tarifa com o estorno dela', () => {
    const { detalhe, linhas } = montar([
      { conta_codigo: TARIFA, item: null, realizado: 20 },
      { conta_codigo: '7.1.1.08.20.99553', item: null, realizado: -15 },
    ], [['Publicação', 150], ['Inscrição', 80]]);
    expect(detalhe.tarifaCentavos).toBe(500);
    expect(livres(linhas)).toEqual([150, 80]);
  });

  it('tira a tarifa do item único sem oferecer mais que o livre oficial', () => {
    const { linhas } = montar([
      { conta_codigo: TARIFA, item: 'Consultoria', realizado: 5 },
      { conta_codigo: '1', item: 'Consultoria', realizado: 30 },
    ], [['Consultoria', 100]]);
    expect(linhas[0].realizado).toBe(30);
    expect(livres(linhas)).toEqual([65]);
  });

  it('respeita o item bancário do plano', () => {
    const { detalhe, linhas } = montar(
      [{ conta_codigo: TARIFA, item: 'Despesas Bancárias', realizado: 10 }],
      [['Despesas Bancárias', 10], ['Manutenção', 80]]);
    expect(detalhe.tarifaCentavos).toBe(0);
    expect(livres(linhas)).toEqual([0, 80]);
  });

  it('mostra a tarifa numa linha quando ela é destacada, fechando com o livre', () => {
    const { linhas } = montar(
      [{ conta_codigo: TARIFA, item: null, realizado: 7 }], [['Publicação', 150], ['Inscrição', 80]], { tarifaDestacada: true });
    expect(livres(linhas)).toEqual([150, 80, -7]);
    expect(linhas.at(-1).rotulo).toBe('Tarifas bancárias da FUNAPE');
  });

  it('continua avisando o gasto sem item que não é tarifa', () => {
    const { detalhe, linhas } = montar([
      { conta_codigo: TARIFA, item: null, realizado: 7 },
      { conta_codigo: '1', item: null, realizado: 20 },
    ], [['Publicação', 150], ['Inscrição', 80]]);
    expect(detalhe).toMatchObject({ temSemItem: true, realizadoSemItem: 20 });
    expect(livres(linhas)).toEqual([null, null, 210]);
  });

  it('mostra o item estourado quando a divisão é completa', () => {
    const { linhas } = montar([
      { conta_codigo: '1', item: 'Hospedagem', realizado: 72 },
      { conta_codigo: '2', item: 'Transporte', realizado: 10 },
    ], [['Hospedagem', 60], ['Transporte', 20], ['Gráfica', 15]]);
    // Livre da rubrica: 13. A gráfica (15) passa dele, então fica com traço.
    expect(livres(linhas)).toEqual([null, 10, null, 3]);
    const folga = montar([
      { conta_codigo: '1', item: 'Hospedagem', realizado: 72 },
      { conta_codigo: '2', item: 'Transporte', realizado: 10 },
    ], [['Hospedagem', 60], ['Transporte', 20], ['Gráfica', 15], ['Apoio', 9]]).linhas;
    expect(livres(folga)).toEqual([-12, 10, 15, 9]);
    expect(somaLivres(folga)).toBe(22);
  });

  it('nunca soma mais que o livre mais a tarifa, nem oferece num item mais que o livre', () => {
    for (let t = 0; t <= 60; t += 7) {
      for (let a = 0; a <= 120; a += 13) {
        for (let b = 0; b <= 90; b += 11) {
          for (const item of [null, 'Publicação']) {
            const contas = [
              { conta_codigo: TARIFA, item, realizado: t },
              { conta_codigo: '1', item: 'Publicação', realizado: a }, { conta_codigo: '2', item: 'Inscrição', realizado: b },
            ];
            const { linhas } = montar(contas, [['Publicação', 100], ['Inscrição', 80]]);
            const total = 180 - t - a - b;
            expect(somaLivres(linhas)).toBeGreaterThanOrEqual(total);
            expect(somaLivres(linhas)).toBeLessThanOrEqual(total + t);
            for (const linha of linhas) if (linha.saldo_livre > 0 && linha.id !== 'livre-sem-divisao') {
              expect(linha.saldo_livre).toBeLessThanOrEqual(Math.max(0, total));
            }
          }
        }
      }
    }
  });
});

describe('conciliação em centavos', () => {
  const linhaLivre = (saldo_livre, livreCodigo = 100, codigo = 'a') => ({ saldo_livre, livreCodigo, codigo });
  const conciliar = (itens, total) => conciliarLivreSubrubricas(itens, total, { temBalancete: true });
  const somaCentavos = (linhas) => linhas.reduce((soma, l) => soma + Math.round((l.saldo_livre ?? 0) * 100), 0);

  it('acomoda erro de ponto flutuante e diferenças de um centavo', () => {
    const itens = [linhaLivre(0.10), linhaLivre(0.20)];
    expect(livres(conciliar(itens, '0.30'))).toEqual([0.10, 0.20]);
    expect(livres(conciliar(itens, 0.29))).toEqual([0.10, null, 0.19]);
    expect(livres(conciliar(itens, 0.31))).toEqual([0.10, 0.20, 0.01]);
  });

  it('limita a soma de um código sem consumir o limite dos demais', () => {
    const itens = [linhaLivre(30, 50), linhaLivre(30, 50), linhaLivre(15, 20, 'b')];
    const linhas = conciliar(itens, 80);
    expect(livres(linhas)).toEqual([30, null, 15, 35]);
    expect(linhas[1].motivoLivre).toContain('A soma com os outros itens');
  });

  it('limita a soma da rubrica mesmo com itens de códigos diferentes', () => {
    const itens = [linhaLivre(30, 30), linhaLivre(30, 30, 'b')];
    expect(livres(conciliar(itens, 50))).toEqual([30, null, 20]);
  });

  it('não transforma um item negativo em saldo sem divisão', () => {
    const negativo = linhaLivre(-25, 55);
    const linhas = conciliar([negativo, linhaLivre(null, 55)], 55);
    expect(livres(linhas)).toEqual([null, null, 55]);
    expect(linhas[0].motivoLivre).toContain('já está descontado');
    expect(livres(conciliar([negativo, linhaLivre(80, 55)], 55))).toEqual([null, null, 55]);
  });

  it('não soma o déficit de um item à linha sem divisão quando outro item aparece', () => {
    const itens = [linhaLivre(-25, 55), linhaLivre(30, 55), linhaLivre(40, 55)];
    expect(livres(conciliar(itens, 55))).toEqual([null, 30, null, 25]);
  });

  it.each([
    { total: 130, codigoSegundo: 'a', saldoSegundo: 90, restante: 45 },
    { total: 100, codigoSegundo: 'b', saldoSegundo: 55, restante: 15 },
  ])('preserva os tetos positivos depois de um déficit com total $total', ({
    total, codigoSegundo, saldoSegundo, restante,
  }) => {
    const itens = [
      linhaLivre(70, 90), linhaLivre(-30, 90),
      linhaLivre(40, saldoSegundo, codigoSegundo), linhaLivre(15, 55, 'b'),
    ];
    expect(livres(conciliar(itens, total))).toEqual([70, null, null, 15, restante]);
  });

  it('mantém o sinal do saldo deficitário', () => {
    expect(livres(conciliar([linhaLivre(-25, -25)], -25))).toEqual([-25]);
    expect(livres(conciliar([linhaLivre(-35, -35)], -25))).toEqual([null, -25]);
  });

  it('omite o saldo quando falta balancete ou o total e preserva grupos sem itens', () => {
    for (const total of [null, undefined, '', NaN, Infinity]) {
      const linhas = conciliar([linhaLivre(0.10)], total);
      expect(livres(linhas)).toEqual([null]);
      expect(linhas[0].motivoLivre).toContain('rubrica está indisponível');
    }
    const semBalancete = conciliarLivreSubrubricas([linhaLivre(0.10)], 0, { temBalancete: false });
    expect(livres(semBalancete)).toEqual([null]);
    expect(semBalancete[0].motivoLivre).toContain('sem balancete');
    expect(conciliar([], 42)).toEqual([]);
  });

  it.each(['a', 'b'])('fecha ao centavo e respeita os limites com o segundo item no código %s', (codigoSegundo) => {
    const valores = [-103.21, -0.01, 0, 0.01, 0.10, 0.20, 35.99, 200.02];
    const limitesSegundoCodigo = codigoSegundo === 'a' ? valores : [...valores].reverse();
    for (const total of valores) {
      for (const [indice, limite] of valores.entries()) {
        const limiteSegundo = limitesSegundoCodigo[indice];
        for (const primeiro of [...valores, null]) {
          for (const segundo of [...valores, null]) {
            const linhas = conciliar([
              linhaLivre(primeiro, limite), linhaLivre(segundo, limiteSegundo, codigoSegundo),
            ], total);
            const itens = linhas.slice(0, 2).filter((item) => item.saldo_livre !== null);
            const positivos = itens.filter((item) => item.saldo_livre > 0);
            const totalCentavos = Math.round(total * 100);
            const restante = somaCentavos(linhas.slice(2));
            expect(somaCentavos(linhas)).toBe(totalCentavos);
            expect(somaCentavos(linhas.filter((l) => l.saldo_livre > 0)))
              .toBeLessThanOrEqual(Math.max(0, totalCentavos));
            expect(restante).toBeGreaterThanOrEqual(Math.min(0, totalCentavos));
            expect(restante).toBeLessThanOrEqual(Math.max(0, totalCentavos));
            if (itens.length || total >= 0) expect(somaCentavos(itens)).toBeLessThanOrEqual(totalCentavos);
            for (const codigo of new Set(['a', codigoSegundo])) {
              const limiteCentavos = Math.round((codigo === 'a' ? limite : limiteSegundo) * 100);
              const doCodigo = itens.filter((item) => item.codigo === codigo);
              const positivosDoCodigo = positivos.filter((item) => item.codigo === codigo);
              expect(somaCentavos(positivosDoCodigo)).toBeLessThanOrEqual(Math.max(0, limiteCentavos));
              if (doCodigo.length) expect(somaCentavos(doCodigo)).toBeLessThanOrEqual(limiteCentavos);
            }
            for (const item of itens) {
              expect(item.saldo_livre).toBeLessThanOrEqual(Math.min(total, item.livreCodigo));
            }
          }
        }
      }
    }
  });
});
