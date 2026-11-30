// Base descartável em memória. Nenhuma conexão com produção.
// node tools/replica-local/rodar-077-pglite.mjs
import { readFile } from 'node:fs/promises';
import { PGlite } from '../../.cache/pglite-064/node_modules/@electric-sql/pglite/dist/index.js';
import { carregarArquivo, conferirRegrasCofre, montarBase064 } from './rodar-064-pglite.mjs';

const migracao = 'database/077_subrubricas_completas.sql';
const roteiro = 'tests/sql/test_077_subrubricas_completas.sql';
const texto = (await readFile(new URL('../../' + migracao, import.meta.url), 'utf8')).replace(/\r\n/g, '\n');
conferirRegrasCofre(texto);

// Um centro por código da migração, com os itens que ela cita e valores fictícios.
const regras = [...texto.matchAll(/^ {4}\('([\d.]+)', '([^']+)', '(\w+)', '([^']+)'/gm)]
  .map(([, code, conta, rubrica, item]) => ({ code, conta, rubrica, item }));
const extras = [
  { code: '30.110', rubrica: 'b', item: 'Inscrição em eventos' },
  { code: '30.110', rubrica: 'b', item: 'Publicação em revistas científicas' },
  { code: '30.106', rubrica: 'b', item: 'Impressão do Livro 2' },
  { code: '30.114', rubrica: 'dao', item: 'DAO único' },
];
const lancamentos = [
  ...regras.filter((r) => r.code !== '30.106').map((r) => ({ ...r, valor: 100 })),
  { code: '30.106', conta: '7.1.3.05.01.00035', rubrica: 'b', valor: 25190 },
  { code: '30.110', conta: '7.1.3.05.01.00054', rubrica: 'b', valor: 7 },
  { code: '30.111', conta: '7.1.3.05.01.92194', rubrica: 'b', valor: 40 },
  { code: '78.215', conta: '7.1.3.05.01.00072', rubrica: 'b', valor: 50 },
  { code: '30.114', conta: '7.1.3.05.01.00051', rubrica: 'dao', valor: 25 },
  { code: '30.113', conta: '7.1.3.50.02.09999', rubrica: null, valor: 60 },
];

async function semear(db) {
  for (const code of new Set([...regras, ...extras].map((r) => r.code))) {
    const { rows: [p] } = await db.query(
      'insert into public.projects (name, code) values ($1, $2) returning id', [`Fictício ${code}`, code]);
    const { rows: [pl] } = await db.query(
      "insert into public.planos_trabalho (project_id, ativo, versao, tipo) values ($1, true, 1, 'remanejamento') returning id", [p.id]);
    const itens = new Map([...regras, ...extras].filter((r) => r.code === code).map((r) => [r.rubrica + r.item, r]));
    for (const { rubrica, item } of itens.values()) {
      await db.query(
        'insert into public.plano_rubricas (plano_id, rubrica_code, valor_previsto, descricao_livre) values ($1, $2, 1000, $3)',
        [pl.id, rubrica, item]);
    }
    if (code === '78.215') {
      // As duas linhas de receita que a migração tira; o resto fecha com o total.
      await db.query('update public.planos_trabalho set valor_total_plano = $2 where id = $1', [pl.id, itens.size * 1000]);
      await db.query(
        "insert into public.plano_rubricas (plano_id, rubrica_code, valor_previsto, descricao_livre) values ($1, 'b', 345200, '1- Receita Total'), ($1, 'b', 36398.71, 'Rendimentos Total')",
        [pl.id]);
    }
    const { rows: [b] } = await db.query(
      "insert into public.balancetes (project_id, data_referencia) values ($1, '2026-11-03') returning id", [p.id]);
    for (const l of lancamentos.filter((x) => x.code === code)) {
      const { rows: [n] } = await db.query(
        'insert into public.balancete_lancamentos (balancete_id, conta_codigo, conta_descricao, saldo_atual, rubrica_code) values ($1, $2, $2, $3, $4) returning id',
        [b.id, l.conta, l.valor, l.rubrica]);
      // O estado a corrigir: linha gravada sem item.
      await db.query('update public.balancete_lancamentos set item_descricao = null, rubrica_code = $2 where id = $1', [n.id, l.rubrica]);
    }
  }
}

const db = new PGlite();
try {
  await montarBase064(db, { quiet: true });
  for (const arquivo of [
    'database/064_rastreabilidade.sql', 'tools/replica-local/sintetico/stub-064.sql',
    'database/065_rastreabilidade_ajustes.sql', 'database/066_taxas_comprometidas.sql', 'database/067_termos_contrato.sql',
  ]) await carregarArquivo(db, arquivo, { quiet: true });
  await semear(db);
  await carregarArquivo(db, migracao, { quiet: true });
  await carregarArquivo(db, roteiro);
  // Divisão de outro centro não atrapalha a reaplicação.
  await db.exec(`insert into public.conta_item_divisao (project_id, conta_codigo, rubrica_code, item_descricao, valor)
    select id, '9.9', 'b', 'Outro', 1 from public.projects where code = '30.110'`);
  await carregarArquivo(db, migracao, { quiet: true });
  await db.exec("delete from public.conta_item_divisao where conta_codigo = '9.9'");
  await carregarArquivo(db, roteiro, { quiet: true });

  // Plano do 78.215 que não fecha: não apaga nada.
  await db.exec(`insert into public.plano_rubricas (plano_id, rubrica_code, valor_previsto, descricao_livre)
    select pt.id, 'b', 345200, '1- Receita Total' from public.planos_trabalho pt
      join public.projects p on p.id = pt.project_id where p.code = '78.215'`);
  let recusou = false;
  try {
    await carregarArquivo(db, migracao, { quiet: true });
  } catch (e) {
    recusou = /plano do 78\.215 diferente/.test(e.message);
    if (!recusou) throw e;
    await db.exec('rollback');
  }
  if (!recusou) throw new Error('A migração deveria recusar o plano do 78.215 alterado.');
  await db.exec("delete from public.plano_rubricas where descricao_livre = '1- Receita Total'");

  // Item que sumiu do plano: a migração inteira para.
  await db.exec("update public.plano_rubricas set descricao_livre = 'Outro' where descricao_livre = 'Despesas Bancárias'");
  let parou = false;
  try {
    await carregarArquivo(db, migracao, { quiet: true });
  } catch (e) {
    parou = /077: "Despesas Bancárias"/.test(e.message);
    if (!parou) throw e;
    await db.exec('rollback');
  }
  if (!parou) throw new Error('A migração deveria parar com item fora do plano.');

  const teste051 = await readFile(new URL('../../tests/sql/test_051_buriti_propostas.sql', import.meta.url), 'utf8');
  await db.exec(teste051.slice(teste051.indexOf('do $$'), teste051.indexOf('-- BLOCO 2')), {
    onNotice: (a) => console.log(a.message),
  });
  console.log('077 OK: regras, divisão, tarifa, item único, soma por rubrica, trava, acesso, barreira e idempotência.');
} finally {
  await db.close();
}
