// A mesma tradução de caracteres de public.norm_item (migração 053).
export function chaveItemPlano(descricao) {
  const acentos = 'áàâãäéèêëíìîïóòôõöúùûüç';
  const letras = 'aaaaaeeeeiiiiooooouuuuc';
  return (descricao ?? '').toLowerCase().replace(/[áàâãäéèêëíìîïóòôõöúùûüç]/g,
    (letra) => letras[acentos.indexOf(letra)]
  ).replace(/[^a-z0-9]+/g, ' ').trim();
}

// Tarifa da FUNAPE e o estorno dela: as mesmas contas de conta_e_tarifa (077).
const CONTAS_TARIFA = new Set(['7.1.3.05.01.00054', '7.1.1.08.20.99553']);

// Até esta fração do previsto do centro, a tarifa vira só uma nota.
export const LIMITE_TARIFA_DISCRETA = 0.005;

function centavos(valor) {
  if (typeof valor !== 'number' && (typeof valor !== 'string' || !valor.trim())) return NaN;
  const numero = Number(valor);
  const inteiro = Math.sign(numero) * Math.round(Math.abs(numero) * 100);
  return Number.isSafeInteger(inteiro) ? inteiro : NaN;
}

export function execucaoConferida(detalhe, rubrica) {
  return Boolean(detalhe?.fecha && rubrica &&
    centavos(detalhe.previsto) === centavos(rubrica.previsto) &&
    centavos(detalhe.realizado) === centavos(rubrica.realizado));
}

export function indexarExecucaoRubricas(rubricas) {
  return new Map(rubricas.map((r) => {
    const itens = new Map();
    let somaItens = 0;
    let somaPrevisto = centavos(r.previsto_sem_descricao);
    for (const item of r.detalhes) {
      const chave = chaveItemPlano(item.descricao);
      somaItens += centavos(item.realizado);
      somaPrevisto += centavos(item.previsto);
      if (chave) itens.set(chave, {
        previsto: item.previsto, realizado: item.realizado, saldo: item.saldo, realizadoContas: 0, vinculado: false,
      });
    }
    const realizadoSemItem = Number(r.realizado_sem_item);
    let somaContas = 0;
    let tarifa = 0;
    let tarifaSemItem = 0;
    let temSemItem = false;
    for (const conta of r.contas) {
      const valor = centavos(conta.realizado);
      if (valor === 0) continue;
      somaContas += valor;
      const chave = chaveItemPlano(conta.item);
      const item = itens.get(chave);
      if (CONTAS_TARIFA.has(conta.conta_codigo) && !(item && /(^| )(bancari|tarifa)/.test(chave))) {
        tarifa += valor;
        if (item) {
          item.realizado = (centavos(item.realizado) - valor) / 100;
          item.saldo = (centavos(item.saldo) + valor) / 100;
        } else tarifaSemItem += valor;
      } else if (item) {
        item.vinculado = true;
        item.realizadoContas += valor;
      } else {
        temSemItem = true;
      }
    }
    const semItem = centavos(realizadoSemItem) - tarifaSemItem;
    if (semItem !== 0) temSemItem = true;
    return [r.rubrica_code, {
      itens, temSemItem, tarifaCentavos: tarifa,
      fecha: itens.size === r.detalhes.length && somaPrevisto === centavos(r.previsto) &&
        somaContas === centavos(r.realizado) &&
        somaItens + centavos(realizadoSemItem) === somaContas,
      previsto: r.previsto,
      realizado: r.realizado,
      previstoSemDescricao: Number(r.previsto_sem_descricao),
      realizadoSemItem: semItem / 100,
      realizadoVinculadoCentavos: somaItens - (tarifa - tarifaSemItem),
    }];
  }));
}

export function execucaoDoItem(detalhe, rubrica, linha, chaveUnica, linhaUnica) {
  // A máscara protege o rótulo de apresentação, mas muda sua identidade.
  if (linha.rotulo.includes('***.***.***-**')) return null;
  const item = detalhe?.itens.get(chaveItemPlano(linha.rotulo));
  if (!item || !chaveUnica || !execucaoConferida(detalhe, rubrica) ||
      centavos(item.previsto) !== centavos(linha.valor) ||
      centavos(item.realizado) !== item.realizadoContas ||
      centavos(item.saldo) !== centavos(item.previsto) - centavos(item.realizado)) return null;

  const unico = linhaUnica && !detalhe.temSemItem && detalhe.itens.size === 1 && detalhe.previstoSemDescricao === 0 &&
    centavos(item.previsto) === centavos(rubrica.previsto);
  const totalCompromissos = rubrica.compromissos == null || String(rubrica.compromissos).trim() === ''
    ? null : Number(rubrica.compromissos);
  const compromissos = Number.isFinite(totalCompromissos) && (unico || totalCompromissos === 0)
    ? totalCompromissos : null;
  const realizado = item.vinculado || !detalhe.temSemItem ? item.realizado : null;
  const saldoLivre = realizado == null || compromissos == null
    ? null : (centavos(item.saldo) - centavos(compromissos)) / 100;
  return {
    realizado, compromissos, saldo_livre: saldoLivre,
    ...(realizado == null ? { motivoLivre: 'Há lançamentos sem item atribuído neste código.' } : {}),
  };
}

export function subrubricasDoPlano(noGrupo, grupo, rubricas, execucao) {
  const porChave = new Map(rubricas
    .filter((r) => r.grupo_code === grupo.grupo_code)
    .map((r) => [`rubrica:${r.rubrica_code}:previsto`, r]));
  const itens = [];
  for (const no of noGrupo?.partes ?? []) {
    if (!no.chave?.startsWith('rubrica:') || !no.chave.endsWith(':previsto')) continue;
    const rubrica = porChave.get(no.chave);
    const detalhe = execucao.get(rubrica?.rubrica_code);
    const linhas = (no.partes ?? []).filter((linha) =>
      linha.ref?.alvo_tabela === 'plano_rubricas' && linha.ref.campo === 'valor_previsto'
    );
    if (linhas.length) porChave.delete(no.chave);
    const ocorrencias = new Map();
    for (const linha of linhas) {
      const chave = chaveItemPlano(linha.rotulo);
      ocorrencias.set(chave, (ocorrencias.get(chave) ?? 0) + 1);
    }
    for (const linha of linhas) {
      if (!(centavos(linha.valor) > 0)) continue;
      if (no.chave === `rubrica:${grupo.grupo_code}:previsto` && linha.rotulo.trim() === grupo.grupo_name.trim()) continue;
      const linhaCobreCodigo = rubrica?.rubrica_code !== grupo.grupo_code &&
        linhas.length === 1 && centavos(linha.valor) === centavos(rubrica?.previsto) &&
        linha.rotulo.trim() === rubrica.rubrica_name;
      const numeros = detalhe?.itens.size
        ? execucaoDoItem(detalhe, rubrica, linha, ocorrencias.get(chaveItemPlano(linha.rotulo)) === 1, linhas.length === 1)
        : linhaCobreCodigo && (!detalhe || execucaoConferida(detalhe, rubrica)) ? rubrica : null;
      itens.push({
        ...numeros, codigoInteiro: Boolean(rubrica && numeros === rubrica),
        id: linha.ref.alvo_id, rotulo: linha.rotulo, previsto: linha.valor,
        codigo: rubrica?.rubrica_code, livreCodigo: rubrica?.saldo_livre,
      });
    }
  }
  for (const rubrica of porChave.values()) {
    if (rubrica.rubrica_code === grupo.grupo_code || !(centavos(rubrica.previsto) > 0)) continue;
    itens.push({
      ...rubrica, codigoInteiro: true, id: rubrica.rubrica_code, rotulo: rubrica.rubrica_name,
      codigo: rubrica.rubrica_code, livreCodigo: rubrica.saldo_livre,
    });
  }
  return itens;
}

export function conciliarLivreSubrubricas(itens, saldoGrupo, {
  temBalancete, falhaExecucao = false, tarifas = new Map(), tarifaDestacada = false,
}) {
  if (!itens.length) return itens;
  const total = centavos(saldoGrupo);
  const grupoDisponivel = temBalancete && Number.isFinite(total);
  const tarifaTotal = [...tarifas.values()].reduce((soma, valor) => soma + valor, 0);

  // A tarifa não pertence a item nenhum, mas já saiu do total. Um item que só
  // passa do saldo por causa dela mostra o saldo: nenhum item oferece mais que
  // o livre oficial.
  const restaTarifa = new Map(tarifas);
  const candidatos = itens.map((item) => {
    const livre = centavos(item.saldo_livre);
    const codigo = centavos(item.livreCodigo);
    const excesso = livre - Math.min(total, codigo);
    const resta = restaTarifa.get(item.codigo) ?? 0;
    const absorvida = excesso > 0 && excesso <= resta ? excesso : 0;
    if (absorvida) restaTarifa.set(item.codigo, resta - absorvida);
    return { item, codigo, valor: livre - absorvida, absorvida };
  });

  // Divisão completa: todos os itens são conhecidos e a soma é exatamente o
  // livre. Aí o item estourado também aparece, porque nada fica sem dono.
  const porCodigo = new Map();
  for (const { item, valor, absorvida } of candidatos) {
    porCodigo.set(item.codigo, (porCodigo.get(item.codigo) ?? 0) + valor + absorvida);
  }
  const completa = grupoDisponivel && !falhaExecucao &&
    candidatos.every(({ valor, codigo }) => Number.isFinite(valor) && Number.isFinite(codigo) &&
      (valor < 0 || (valor <= total && valor <= codigo))) &&
    candidatos.every(({ item, codigo }) =>
      porCodigo.get(item.codigo) <= codigo + (tarifas.get(item.codigo) ?? 0)) &&
    candidatos.reduce((soma, { valor, absorvida }) => soma + valor + absorvida, 0) === total + tarifaTotal;

  let limite = total + tarifaTotal;
  let somaExibida = 0;
  const usadoPorCodigo = new Map();

  // Fora da divisão completa, os positivos da coluna nunca somam mais que o
  // livre da rubrica (a tarifa à parte). Um déficit exibido cresceria a linha
  // sem divisão no mesmo valor, então fica com traço.
  const linhas = candidatos.map(({ item, codigo, valor, absorvida }) => {
    const usado = usadoPorCodigo.get(item.codigo) ?? 0;
    const tarifaCodigo = tarifas.get(item.codigo) ?? 0;
    let motivoLivre;
    if (!temBalancete) motivoLivre = 'O projeto está sem balancete.';
    else if (!grupoDisponivel) motivoLivre = 'O livre da rubrica está indisponível.';
    else if (falhaExecucao && !item.codigoInteiro) motivoLivre = 'O realizado por item não pôde ser conferido.';
    else if (!Number.isFinite(valor) || !Number.isFinite(codigo)) {
      motivoLivre = item.motivoLivre ?? (item.realizado != null && item.compromissos == null
        ? 'O comprometido está disponível apenas no total da rubrica.'
        : 'Não foi possível confirmar os valores deste item.');
    } else if (completa) {
      motivoLivre = undefined;
    } else if (valor > total || valor > codigo) {
      motivoLivre = 'O livre calculado para o item supera o saldo da rubrica.';
    } else if (valor >= 0 && (valor + absorvida > limite - somaExibida ||
        valor + absorvida > codigo + tarifaCodigo - usado)) {
      motivoLivre = 'A soma com os outros itens supera o saldo da rubrica.';
    } else if (valor < 0 && (total >= 0 || valor + absorvida < limite - somaExibida)) {
      motivoLivre = 'Este item está negativo. O valor já está descontado do livre da rubrica.';
    }

    if (motivoLivre) return { ...item, saldo_livre: null, motivoLivre };
    limite -= absorvida;
    somaExibida += valor;
    if (valor > 0) usadoPorCodigo.set(item.codigo, usado + valor + absorvida);
    return { ...item, saldo_livre: valor / 100 };
  });

  const diferenca = limite - somaExibida;
  if (grupoDisponivel && (diferenca !== 0 || linhas.some((item) => item.saldo_livre === null))) {
    linhas.push({ id: 'livre-sem-divisao', rotulo: 'Livre sem divisão por item', saldo_livre: diferenca / 100 });
  }
  if (grupoDisponivel && tarifaDestacada && tarifaTotal !== 0) {
    linhas.push({
      id: 'tarifa-bancaria', rotulo: 'Tarifas bancárias da FUNAPE',
      realizado: tarifaTotal / 100, saldo_livre: (total - limite) / 100,
    });
  }
  return linhas;
}
