-- ============================================================
-- Roteiro da migração 077 (todo gasto numa subrubrica).
-- Autoconferido: cada bloco aborta se a garantia não se sustentar.
-- Roda em tools/replica-local/rodar-077-pglite.mjs, sobre o seed fictício
-- dele (valores inventados; códigos e nomes de item são os da migração).
-- ============================================================

-- BLOCO 1 — o que a migração gravou
do $$
begin
  if (select count(*) from public.conta_item_divisao) <> 2 then
    raise exception 'BLOCO 1 FALHOU: divisões'; end if;
  if public.resolve_rubrica_for_conta('7.1.3.05.01.92194') is distinct from 'a.enc'
     or public.resolve_rubrica_for_conta('7.1.3.05.01.00072') is distinct from 'dao' then
    raise exception 'BLOCO 1 FALHOU: mapa global'; end if;
  if exists (select 1 from public.balancete_lancamentos
              where conta_codigo in ('7.1.3.05.01.92194', '7.1.3.05.01.00072') and rubrica_code = 'b') then
    raise exception 'BLOCO 1 FALHOU: conta continua em b'; end if;
  raise notice 'BLOCO 1 ok: divisões, mapa e troca de letra';
end $$;

-- BLOCO 2 — a soma por rubrica não muda; toda conta aprovada tem item
do $$
declare r record;
begin
  for r in
    select b.id, x.rubrica_code, x.bruto, y.resolvido
      from public.balancetes b
      cross join lateral (select rubrica_code, sum(saldo_atual) as bruto from public.balancete_lancamentos
                           where balancete_id = b.id and rubrica_code is not null group by 1) x
      left join lateral (select sum(saldo_atual) as resolvido from public.lancamentos_por_item(b.id) l
                          where l.rubrica_code = x.rubrica_code) y on true
  loop
    if r.bruto is distinct from r.resolvido then
      raise exception 'BLOCO 2 FALHOU: % em %: % x %', r.id, r.rubrica_code, r.bruto, r.resolvido; end if;
  end loop;
  for r in
    select p.code, l.conta_codigo
      from public.conta_item_map m
      join public.projects p on p.id = m.project_id
      join public.balancetes b on b.project_id = p.id
      cross join lateral public.lancamentos_por_item(b.id) l
     where l.conta_codigo = m.conta_prefix and m.criado_em = '2026-11-30 12:00:00-03'
       and l.item_descricao is null
  loop
    raise exception 'BLOCO 2 FALHOU: % % sem item', r.code, r.conta_codigo;
  end loop;
  raise notice 'BLOCO 2 ok: soma por rubrica preservada e contas aprovadas com item';
end $$;

-- BLOCO 3 — tarifa, item bancário e item único
do $$
declare v text;
begin
  select l.item_descricao into v from public.balancetes b
    join public.projects p on p.id = b.project_id and p.code = '30.110'
   cross join lateral public.lancamentos_por_item(b.id) l where l.conta_codigo = '7.1.3.05.01.00054';
  if v is not null then raise exception 'BLOCO 3 FALHOU: tarifa ganhou item %', v; end if;
  select l.item_descricao into v from public.balancetes b
    join public.projects p on p.id = b.project_id and p.code = '30.117'
   cross join lateral public.lancamentos_por_item(b.id) l where l.conta_codigo = '7.1.3.05.01.00054';
  if v is distinct from 'Despesas Bancárias' then raise exception 'BLOCO 3 FALHOU: tarifa do 30.117 em %', v; end if;
  -- gravado sem item, com item único no plano
  select l.item_descricao into v from public.balancetes b
    join public.projects p on p.id = b.project_id and p.code = '30.114'
   cross join lateral public.lancamentos_por_item(b.id) l where l.rubrica_code = 'dao';
  if v is distinct from 'DAO único' then raise exception 'BLOCO 3 FALHOU: item único %', v; end if;
  raise notice 'BLOCO 3 ok: tarifa, item bancário e item único';
end $$;

-- BLOCO 4 — divisão: exata, excedente, saldo menor e resposta explícita
do $$
declare v_bal uuid; v_lanc uuid; a numeric; b numeric; s numeric;
begin
  select ba.id into v_bal from public.balancetes ba join public.projects p on p.id = ba.project_id and p.code = '30.106';
  select id into v_lanc from public.balancete_lancamentos where balancete_id = v_bal and conta_codigo = '7.1.3.05.01.00035';

  select sum(saldo_atual) filter (where item_descricao = 'Impressão do Livro 1'),
         sum(saldo_atual) filter (where item_descricao = 'Impressão de banners'),
         coalesce(sum(saldo_atual) filter (where item_descricao is null), 0)
    into a, b, s from public.lancamentos_por_item(v_bal) where conta_codigo = '7.1.3.05.01.00035';
  if a is distinct from 24740 or b is distinct from 450 or s <> 0 then
    raise exception 'BLOCO 4 FALHOU: % % %', a, b, s; end if;

  update public.balancete_lancamentos set saldo_atual = 30000 where id = v_lanc;
  select coalesce(sum(saldo_atual) filter (where item_descricao is null), 0) into s
    from public.lancamentos_por_item(v_bal) where conta_codigo = '7.1.3.05.01.00035';
  if s <> 4810 then raise exception 'BLOCO 4 FALHOU: excedente %', s; end if;

  update public.balancete_lancamentos set saldo_atual = 1000 where id = v_lanc;
  select coalesce(sum(saldo_atual) filter (where item_descricao is null), 0) into s
    from public.lancamentos_por_item(v_bal) where conta_codigo = '7.1.3.05.01.00035';
  if s <> 1000 then raise exception 'BLOCO 4 FALHOU: saldo menor %', s; end if;

  update public.balancete_lancamentos set saldo_atual = 25190, item_descricao = 'Impressão do Livro 2' where id = v_lanc;
  select sum(saldo_atual) into s from public.lancamentos_por_item(v_bal)
   where conta_codigo = '7.1.3.05.01.00035' and item_descricao = 'Impressão do Livro 1';
  if s is distinct from 24740 then raise exception 'BLOCO 4 FALHOU: item gravado desfez a divisão (%)', s; end if;
  update public.balancete_lancamentos set item_descricao = null where id = v_lanc;
  raise notice 'BLOCO 4 ok: divisão exata, excedente e saldo menor sem chute, item gravado não a desfaz';
end $$;

-- BLOCO 5 — remanejamento que troca o nome do item reabre só o afetado
do $$
declare v_proj uuid := (select id from public.projects where code = '30.113'); v_bal uuid; n integer;
begin
  select id into v_bal from public.balancetes where project_id = v_proj;
  update public.plano_rubricas pr set descricao_livre = 'Combustível e pedágio'
    from public.planos_trabalho pt
   where pt.id = pr.plano_id and pt.project_id = v_proj and pr.descricao_livre = 'Combustível';
  select count(*) into n from public.lancamentos_por_item(v_bal)
   where item_descricao is null and rubrica_code = 'e' and not public.conta_e_tarifa(conta_codigo);
  if n <> 1 then raise exception 'BLOCO 5 FALHOU: % linhas reabertas', n; end if;
  update public.plano_rubricas pr set descricao_livre = 'Combustível'
    from public.planos_trabalho pt
   where pt.id = pr.plano_id and pt.project_id = v_proj and pr.descricao_livre = 'Combustível e pedágio';
  raise notice 'BLOCO 5 ok: troca de item reabre só a conta afetada';
end $$;

-- BLOCO 7 — o plano do 78.215 perde só as linhas de receita e fecha com o total
do $$
declare v_soma numeric; v_total numeric; n integer;
begin
  select sum(pr.valor_previsto), min(pt.valor_total_plano), count(*) filter (where pr.descricao_livre ~* 'receita|rendimentos')
    into v_soma, v_total, n
    from public.plano_rubricas pr join public.planos_trabalho pt on pt.id = pr.plano_id
    join public.projects p on p.id = pt.project_id where p.code = '78.215';
  if n <> 0 or v_soma is distinct from v_total then
    raise exception 'BLOCO 7 FALHOU: % linhas de receita, soma %, total %', n, v_soma, v_total; end if;
  raise notice 'BLOCO 7 ok: plano do 78.215 sem receita e fechando';
end $$;

-- BLOCO 8 — rubrica por centro e pendências
do $$
declare v_113 uuid := (select id from public.projects where code = '30.113');
        v_111 uuid := (select id from public.projects where code = '30.111');
        v_bal uuid; v text;
begin
  if not exists (select 1 from public.balancete_lancamentos l join public.balancetes b on b.id = l.balancete_id
                  where b.project_id = v_113 and l.conta_codigo = '7.1.3.50.02.09999' and l.rubrica_code = 'g') then
    raise exception 'BLOCO 8 FALHOU: 30.113 sem g'; end if;
  -- balancete novo: a conta já nasce em g no 30.113, e sem rubrica no 30.111
  insert into public.balancetes (project_id, data_referencia) values (v_113, '2027-01-05') returning id into v_bal;
  insert into public.balancete_lancamentos (balancete_id, conta_codigo, conta_descricao, saldo_atual)
  values (v_bal, '7.1.3.50.02.09999', 'OUTRAS DOAÇÕES', 1) returning rubrica_code into v;
  if v is distinct from 'g' then raise exception 'BLOCO 8 FALHOU: gatilho deu %', v; end if;
  delete from public.balancete_lancamentos where balancete_id = v_bal;
  insert into public.balancete_lancamentos (balancete_id, conta_codigo, conta_descricao, saldo_atual, rubrica_code)
  values (v_bal, '7.1.3.50.02.09999', 'OUTRAS DOAÇÕES', 1, 'b') returning rubrica_code into v;
  if v is distinct from 'b' then raise exception 'BLOCO 8 FALHOU: resposta explícita perdeu'; end if;
  delete from public.balancetes where id = v_bal;
  insert into public.balancetes (project_id, data_referencia) values (v_111, '2027-01-05') returning id into v_bal;
  insert into public.balancete_lancamentos (balancete_id, conta_codigo, conta_descricao, saldo_atual)
  values (v_bal, '7.1.3.50.02.09999', 'OUTRAS DOAÇÕES', 1) returning rubrica_code into v;
  if v is not null then raise exception 'BLOCO 8 FALHOU: regra vazou para outro centro'; end if;
  delete from public.balancetes where id = v_bal;
  if (select count(*) from public.pendencias where chave = 'balancete:30.111:7.1.3.50.02.00008' and situacao = 'aberta') <> 1 then
    raise exception 'BLOCO 8 FALHOU: pendência'; end if;
  if (select count(*) from public.pendencias where chave = 'contrato:78.215:aditivo5-vigencia' and situacao = 'aberta') <> 1 then
    raise exception 'BLOCO 8 FALHOU: pendência do aditivo'; end if;
  if exists (select 1 from public.projects where code = '78.215' and end_date is not null) then
    raise exception 'BLOCO 8 FALHOU: a migração mexeu na vigência'; end if;
  raise notice 'BLOCO 8 ok: rubrica por centro e pendências';
end $$;

-- BLOCO 9 — tarifa com item único, regra de item que saiu, gatilho e a RPC
do $$
declare v_proj uuid := (select id from public.projects where code = '30.114'); v_bal uuid; v_plano uuid; v text; j jsonb; n integer;
begin
  select id into v_plano from public.planos_trabalho where project_id = v_proj and ativo;
  insert into public.plano_rubricas (plano_id, rubrica_code, valor_previsto, descricao_livre) values (v_plano, 'b', 10, 'Garantia bancária');
  insert into public.balancetes (project_id, data_referencia) values (v_proj, '2027-02-01') returning id into v_bal;
  insert into public.balancete_lancamentos (balancete_id, conta_codigo, conta_descricao, saldo_atual, rubrica_code)
  values (v_bal, '7.1.3.05.01.00054', 'TARIFA', 5, 'b') returning item_descricao into v;
  if v is not null then raise exception 'BLOCO 9 FALHOU: gatilho pôs a tarifa em %', v; end if;
  update public.balancete_lancamentos set item_descricao = 'Garantia bancária' where balancete_id = v_bal;
  select item_descricao into v from public.lancamentos_por_item(v_bal);
  if v is not null then raise exception 'BLOCO 9 FALHOU: tarifa antiga em %', v; end if;
  insert into public.conta_item_map (project_id, conta_prefix, rubrica_code, item_descricao)
  values (v_proj, '7.1.3.05.01.00007', 'b', 'Item que saiu');
  insert into public.balancete_lancamentos (balancete_id, conta_codigo, conta_descricao, saldo_atual, rubrica_code)
  values (v_bal, '7.1.3.05.01.00007', 'X', 5, 'b') returning item_descricao into v;
  if v is not null then raise exception 'BLOCO 9 FALHOU: gatilho usou item único com regra vencida (%)', v; end if;
  select item_descricao into v from public.lancamentos_por_item(v_bal) where conta_codigo = '7.1.3.05.01.00007';
  if v is not null then raise exception 'BLOCO 9 FALHOU: leitura usou item único com regra vencida (%)', v; end if;
  delete from public.conta_item_map where project_id = v_proj and conta_prefix = '7.1.3.05.01.00007';
  update public.balancete_lancamentos set item_descricao = 'Escolhido e sumido' where balancete_id = v_bal and conta_codigo = '7.1.3.05.01.00007';
  select item_descricao into v from public.lancamentos_por_item(v_bal) where conta_codigo = '7.1.3.05.01.00007';
  if v is not null then raise exception 'BLOCO 9 FALHOU: item sumido virou % ', v; end if;
  insert into public.plano_rubricas (plano_id, rubrica_code, valor_previsto, descricao_livre)
  values (v_plano, 'b', 10, 'Despesas Bancárias'), (v_plano, 'b', 10, 'Tarifas Bancárias');
  update public.balancete_lancamentos set item_descricao = 'Tarifas Bancárias' where balancete_id = v_bal and conta_codigo = '7.1.3.05.01.00054';
  select item_descricao into v from public.lancamentos_por_item(v_bal) where conta_codigo = '7.1.3.05.01.00054';
  if v is distinct from 'Tarifas Bancárias' then raise exception 'BLOCO 9 FALHOU: escolha bancária perdida (%)', v; end if;
  delete from public.plano_rubricas where plano_id = v_plano and descricao_livre in ('Despesas Bancárias', 'Tarifas Bancárias');
  delete from public.balancetes where id = v_bal;
  delete from public.plano_rubricas where plano_id = v_plano and descricao_livre = 'Garantia bancária';

  -- RPC inteira, como admin, e recusada fora do escopo
  update public.app_users set role = 'admin' where user_id = '00000000-0000-0000-0000-0000000000b1';
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', true);
  j := public.get_previsto_vs_realizado((select id from public.projects where code = '30.106'));
  select count(*) into n from jsonb_array_elements(j -> 'rubricas') r, jsonb_array_elements(r -> 'detalhes') d
   where r ->> 'rubrica_code' = 'b' and (r ->> 'realizado')::numeric = 25190 and (r ->> 'realizado_sem_item')::numeric = 0
     and ((d ->> 'descricao', (d ->> 'realizado')::numeric) in (('Impressão do Livro 1', 24740), ('Impressão de banners', 450)));
  if n <> 2 then raise exception 'BLOCO 9 FALHOU: RPC deu % itens da divisão', n; end if;
  update public.app_users set role = 'professor' where user_id = '00000000-0000-0000-0000-0000000000b1';
  begin
    perform public.get_previsto_vs_realizado((select id from public.projects where code = '30.106'));
    raise exception 'sem recusa';
  exception when others then
    if sqlerrm = 'sem recusa' then raise exception 'BLOCO 9 FALHOU: RPC abriu centro fora do escopo'; end if;
  end;
  perform set_config('request.jwt.claim.sub', '', true);
  raise notice 'BLOCO 9 ok: tarifa, regra vencida, RPC e escopo';
end $$;

-- BLOCO 6 — acesso
do $$
declare f text;
begin
  foreach f in array array['public.lancamentos_por_item(uuid)', 'public.item_e_bancario(text)', 'public.item_bancario(uuid,text)', 'public.conta_e_tarifa(text)'] loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then
      raise exception 'BLOCO 6 FALHOU: % executável por fora', f; end if;
  end loop;
  if has_table_privilege('anon', 'public.conta_rubrica_projeto', 'select')
     or has_table_privilege('authenticated', 'public.conta_rubrica_projeto', 'insert')
     or not (select relrowsecurity from pg_class where oid = 'public.conta_rubrica_projeto'::regclass) then
    raise exception 'BLOCO 6 FALHOU: conta_rubrica_projeto'; end if;
  if has_table_privilege('anon', 'public.conta_item_divisao', 'select')
     or has_table_privilege('authenticated', 'public.conta_item_divisao', 'insert') then
    raise exception 'BLOCO 6 FALHOU: privilégio de conta_item_divisao'; end if;
  if not (select relrowsecurity from pg_class where oid = 'public.conta_item_divisao'::regclass) then
    raise exception 'BLOCO 6 FALHOU: RLS'; end if;
  raise notice 'BLOCO 6 ok: funções internas fechadas, tabela só leitura com RLS';
end $$;
