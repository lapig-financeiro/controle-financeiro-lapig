-- ============================================================
-- 077_subrubricas_completas.sql
--
-- TODO GASTO DO BALANCETE NUMA SUBRUBRICA.
--
-- Pedido do Victor em 30/11/2026, a partir do 30.110 (a tela não dizia
-- quanto havia para inscrições). Em 9 centros havia R$ 361.591,24 em
-- rubricas com itens no plano e sem item no lançamento. Ele aprovou a
-- lista conta a conta (relatório SUBRUBRICAS-TODOS-OS-CENTROS.md).
--
-- (A) `lancamentos_por_item`: resolve o item na LEITURA, e não só na
--     gravação. O 053 gravava o item quando o balancete entrava; plano
--     ativado depois deixava a linha sem item para sempre. Ordem:
--     divisão da conta → item gravado que existe no plano ativo → regra
--     do projeto (mesma letra) → item único da letra. Tarifa: só item
--     bancário. Nada serve: continua "sem item". Nunca chuta.
--
-- (B) `conta_item_divisao`: uma conta que paga mais de um item, por
--     valor (30.106: gráfica = Livro 1 + banners). Valores fixos: o que a
--     conta crescer além deles fica sem item e volta a ser pergunta. Conta
--     com saldo menor que a soma, ou repetida no balancete, não é dividida.
--
-- (C) `get_previsto_vs_realizado` passa a ler (A). Previsto, realizado e
--     saldo de cada RUBRICA não mudam por causa de (A), (B) ou (C); só a
--     divisão entre itens.
--
-- (D) Dados aprovados: 25 regras conta → item, a divisão do 30.106 e
--     duas contas que estavam na letra errada (ESTAS mudam o realizado
--     por rubrica, sem mudar o total do centro):
--       - medicina no trabalho (30.111) é encargo de CLT: b → a.enc;
--       - DAO na conta 00072 (78.215): b → dao.
--     O mapa global ganha as duas contas, para os próximos balancetes.
--     E saem do plano do 78.215 duas linhas de RECEITA lidas como despesa
--     de b ("Receita Total" e "Rendimentos Total"): o plano somava o dobro
--     do valor_total_plano dele, e b mostrava R$ 376 mil livres com R$ 68
--     mil em caixa. A vigência do 78.215 NÃO muda aqui (tela de termos).
--
-- Tarifa bancária SEM item bancário no plano não ganha item: a tela a
-- mostra à parte (padrão aprovado em 30/11/2026).
--
-- (E) `conta_rubrica_projeto`: conta cuja rubrica só vale num centro. "Outras
--     doações" é ganho econômico no 30.113 (160.000,00, o valor do plano) e
--     repasse a outro centro no 30.076, então não cabe no mapa global. O
--     gatilho da 053 passa a consultá-la quando a linha vem sem rubrica.
--
-- (F) Pendências: a saída sem rubrica do 30.111 e a vigência do 78.215. O
--     termo do aditivo NÃO entra aqui: conteúdo de contrato não vai para o
--     repositório (registrar_termo_contrato_v2). `projects.end_date` não muda.
--
-- Nada muda em get_saldo_livre, upsert_balancete nem nos helpers
-- protegidos. Quem vê o quê não muda.
--
-- Conferência: tests/sql/test_077_subrubricas_completas.sql
-- Executor:    tools/replica-local/rodar-077-pglite.mjs
-- ============================================================

begin;

-- ------------------------------------------------------------
-- (A) tarifa bancária
-- ------------------------------------------------------------
-- As duas contas da FUNAPE: a tarifa e o estorno dela.
create or replace function public.conta_e_tarifa(p_conta text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select coalesce(p_conta in ('7.1.3.05.01.00054', '7.1.1.08.20.99553'), false);
$$;
revoke all on function public.conta_e_tarifa(text) from public, anon, authenticated;

create or replace function public.item_e_bancario(p_item text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select coalesce(public.norm_item(p_item) ~ '(^| )(despesas?|servicos?|tarifas?)( com)?( servicos?| tarifas?)? bancari|^tarifas?$', false);
$$;
revoke all on function public.item_e_bancario(text) from public, anon, authenticated;

-- O item de despesas bancárias da letra, quando o plano tem exatamente um.
create or replace function public.item_bancario(p_project_id uuid, p_rubrica text)
returns text
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select min(btrim(pr.descricao_livre, '" '))
    from public.plano_rubricas pr
    join public.planos_trabalho pt on pt.id = pr.plano_id
   where pt.project_id = p_project_id and pt.ativo
     and pr.rubrica_code = p_rubrica
     and public.item_e_bancario(pr.descricao_livre)
  having count(distinct public.norm_item(pr.descricao_livre)) = 1;
$$;
revoke all on function public.item_bancario(uuid, text) from public, anon, authenticated;

-- ------------------------------------------------------------
-- (B) divisão de uma conta entre itens
-- ------------------------------------------------------------
create table if not exists public.conta_item_divisao (
  project_id     uuid not null references public.projects(id) on delete cascade,
  conta_codigo   text not null,
  rubrica_code   text not null references public.rubricas(code),
  item_descricao text not null,
  valor          numeric(14,2) not null check (valor > 0),
  observacao     text,
  criado_por     uuid default auth.uid(),
  criado_em      timestamptz not null default now(),
  primary key (project_id, conta_codigo, rubrica_code, item_descricao)
);

comment on table public.conta_item_divisao is
  'Conta do balancete que paga mais de um item do plano, por valor fixo (mig. 077). O excedente fica sem item. Decisão humana, por projeto.';

alter table public.conta_item_divisao enable row level security;
drop policy if exists "Escopo lê divisões de conta" on public.conta_item_divisao;
create policy "Escopo lê divisões de conta" on public.conta_item_divisao
  for select to authenticated
  using (public.is_admin() or project_id = any(public.allowed_project_ids()));
revoke all on public.conta_item_divisao from anon;
revoke insert, update, delete, truncate on public.conta_item_divisao from authenticated;
grant select on public.conta_item_divisao to authenticated;

drop trigger if exists trg_bloqueia_agente on public.conta_item_divisao;
create trigger trg_bloqueia_agente before insert or update or delete on public.conta_item_divisao
  for each statement execute function public.bloqueia_escrita_do_agente();

-- ------------------------------------------------------------
-- (A) lançamentos com o item resolvido
-- ------------------------------------------------------------
-- Interna: sem guard próprio, por isso ninguém a chama direto. Devolve só
-- linhas com rubrica; a soma por rubrica é a de balancete_lancamentos.
create or replace function public.lancamentos_por_item(p_balancete_id uuid)
returns table (rubrica_code text, conta_codigo text, conta_descricao text, saldo_atual numeric, item_descricao text)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with base as (
    select bl.id, b.project_id, bl.rubrica_code, bl.conta_codigo, bl.conta_descricao, bl.saldo_atual,
           public.item_do_plano(b.project_id, bl.rubrica_code, bl.item_descricao) as gravado,
           bl.item_descricao is not null as tinha_item,
           count(*) over (partition by bl.conta_codigo) as repeticoes
      from public.balancete_lancamentos bl
      join public.balancetes b on b.id = bl.balancete_id
     where bl.balancete_id = p_balancete_id and bl.rubrica_code is not null
  ),
  divididas as (
    select ba.id, sum(d.valor) as soma
      from base ba
      join public.conta_item_divisao d
        on d.project_id = ba.project_id and d.conta_codigo = ba.conta_codigo
       and d.rubrica_code = ba.rubrica_code
     where ba.repeticoes = 1
     group by ba.id, ba.saldo_atual
    having sum(d.valor) <= ba.saldo_atual
  )
  -- partes da divisão
  select ba.rubrica_code, ba.conta_codigo, ba.conta_descricao, d.valor::numeric,
         public.item_do_plano(ba.project_id, ba.rubrica_code, d.item_descricao)
    from base ba
    join divididas dv on dv.id = ba.id
    join public.conta_item_divisao d
      on d.project_id = ba.project_id and d.conta_codigo = ba.conta_codigo
     and d.rubrica_code = ba.rubrica_code
  union all
  -- o que a conta tem além da divisão
  select ba.rubrica_code, ba.conta_codigo, ba.conta_descricao, ba.saldo_atual - dv.soma, null::text
    from base ba join divididas dv on dv.id = ba.id
   where ba.saldo_atual <> dv.soma
  union all
  select ba.rubrica_code, ba.conta_codigo, ba.conta_descricao, ba.saldo_atual,
         case
           -- tarifa: só item bancário (gravado, da regra ou o único do plano).
           -- Qualquer outro não vale: ela aparece à parte.
           when public.conta_e_tarifa(ba.conta_codigo) then coalesce(
             case when public.item_e_bancario(ba.gravado) then ba.gravado end,
             case when public.item_e_bancario(rg.item_descricao)
                  then public.item_do_plano(ba.project_id, ba.rubrica_code, rg.item_descricao) end,
             public.item_bancario(ba.project_id, ba.rubrica_code))
           else coalesce(
             ba.gravado,
             public.item_do_plano(ba.project_id, ba.rubrica_code, rg.item_descricao),
             -- item ou regra cujo item saiu do plano volta a ser pergunta
             case when rg.conta_prefix is null and not ba.tinha_item
                  then public.item_unico(ba.project_id, ba.rubrica_code) end)
         end
    from base ba
    left join lateral (
      select m.conta_prefix, m.item_descricao
        from public.regra_item(ba.project_id, ba.conta_codigo) m
       where m.rubrica_code = ba.rubrica_code
    ) rg on true
   where not exists (select 1 from divididas dv where dv.id = ba.id);
$$;
revoke all on function public.lancamentos_por_item(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------
-- (C) get_previsto_vs_realizado: corpo da 053 lendo lancamentos_por_item
-- ------------------------------------------------------------
create or replace function public.get_previsto_vs_realizado(p_project_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_plano_id           uuid;
  v_balancete_id       uuid;
  v_balancete_data     date;
  v_balancete_saldo    numeric;
  v_balancete_rend     numeric;
  v_rubricas           jsonb;
  v_nao_mapeados       jsonb;
begin
  perform public.assert_project_allowed(p_project_id);

  select id into v_plano_id
    from public.planos_trabalho
   where project_id = p_project_id and ativo = true
   limit 1;

  select id, data_referencia, saldo_disponivel, rendimento_liquido
    into v_balancete_id, v_balancete_data, v_balancete_saldo, v_balancete_rend
    from public.balancetes
   where project_id = p_project_id
   order by data_referencia desc
   limit 1;

  if v_plano_id is null then
    return jsonb_build_object(
      'has_plano', false,
      'has_balancete', v_balancete_id is not null,
      'message', 'Sem plano de trabalho ativo para este projeto.'
    );
  end if;

  with previsto as (
    select rubrica_code, sum(valor_previsto) as total_previsto
      from public.plano_rubricas
     where plano_id = v_plano_id
     group by rubrica_code
  ),
  realizado as (
    select rubrica_code, sum(saldo_atual) as total_realizado
      from public.balancete_lancamentos
     where balancete_id = v_balancete_id and rubrica_code is not null
     group by rubrica_code
  ),
  -- Itens do PLANO (linhas com descrição), com o realizado de cada um
  -- (mig. 053). Casam pela descrição normalizada: é assim que o
  -- lançamento guarda o item.
  itens_plano as (
    select rubrica_code,
           public.norm_item(descricao_livre) as chave,
           min(nullif(btrim(coalesce(descricao_livre, ''), '" '), '')) as descricao,
           sum(valor_previsto) as previsto
      from public.plano_rubricas
     where plano_id = v_plano_id
       and public.norm_item(descricao_livre) is not null
     group by 1, 2
  ),
  -- Lançamentos com o item resolvido na leitura (mig. 077): resposta gravada,
  -- divisão de conta, regra do projeto, tarifa e item único.
  lanc as (
    select * from public.lancamentos_por_item(v_balancete_id)
  ),
  real_item as (
    select rubrica_code, public.norm_item(item_descricao) as chave, sum(saldo_atual) as realizado
      from lanc
     where item_descricao is not null
     group by 1, 2
  ),
  previsto_det as (
    select ip.rubrica_code,
           jsonb_agg(
             jsonb_build_object(
               'descricao', ip.descricao,
               'previsto',  ip.previsto,
               'realizado', coalesce(ri.realizado, 0),
               'saldo',     ip.previsto - coalesce(ri.realizado, 0)
             ) order by ip.previsto desc
           ) as itens
      from itens_plano ip
      left join real_item ri on ri.rubrica_code = ip.rubrica_code and ri.chave = ip.chave
     group by ip.rubrica_code
  ),
  -- O que não tem item: lançamento sem item, ou com item que não está no
  -- plano ativo (o plano mudou depois da gravação).
  sem_item as (
    select bl.rubrica_code, sum(bl.saldo_atual) as realizado
      from lanc bl
     where (bl.item_descricao is null
            or not exists (select 1 from itens_plano ip
                            where ip.rubrica_code = bl.rubrica_code
                              and ip.chave = public.norm_item(bl.item_descricao)))
     group by bl.rubrica_code
  ),
  sem_descricao as (
    select rubrica_code, sum(valor_previsto) as previsto
      from public.plano_rubricas
     where plano_id = v_plano_id and public.norm_item(descricao_livre) is null
     group by rubrica_code
  ),
  -- As contas do BALANCETE que alimentam cada rubrica, com o item de cada
  -- uma. É o que deixa auditável de onde veio o número. Estornos (mig.
  -- 049) aparecem aqui com valor negativo, no fim da lista.
  realizado_det as (
    select rubrica_code,
           jsonb_agg(
             jsonb_build_object(
               'conta_codigo',    conta_codigo,
               'conta_descricao', conta_descricao,
               'realizado',       saldo_atual,
               'item',            item_descricao
             ) order by saldo_atual desc
           ) as contas
      from lanc
     group by rubrica_code
  ),
  todas as (
    select r.code as rubrica_code, r.name, r.parent_code, r.ordem,
           coalesce(p.total_previsto, 0)    as previsto,
           coalesce(rr.total_realizado, 0)  as realizado,
           coalesce(pd.itens,  '[]'::jsonb) as detalhes,
           coalesce(rd.contas, '[]'::jsonb) as contas,
           coalesce(si.realizado, 0)        as realizado_sem_item,
           coalesce(sd.previsto, 0)         as previsto_sem_descricao
      from public.rubricas r
      left join previsto      p  on p.rubrica_code  = r.code
      left join realizado     rr on rr.rubrica_code = r.code
      left join previsto_det  pd on pd.rubrica_code = r.code
      left join realizado_det rd on rd.rubrica_code = r.code
      left join sem_item      si on si.rubrica_code = r.code
      left join sem_descricao sd on sd.rubrica_code = r.code
     where coalesce(p.total_previsto, 0) > 0
        or coalesce(rr.total_realizado, 0) <> 0
     order by r.ordem
  )
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'rubrica_code',           rubrica_code,
      'rubrica_name',           name,
      'parent_code',            parent_code,
      'previsto',               previsto,
      'realizado',              realizado,
      'saldo',                  (previsto - realizado),
      'perc_executado',         case when previsto > 0 then round((realizado / previsto) * 100, 2) else null end,
      'detalhes',               detalhes,
      'contas',                 contas,
      'realizado_sem_item',     realizado_sem_item,
      'previsto_sem_descricao', previsto_sem_descricao
    )
  ), '[]'::jsonb)
    into v_rubricas
    from todas;

  -- 7.1.1.01 é RECEITA (apropriação de recurso e de rendimento), não
  -- despesa sem rubrica. Mostrá-la aqui somava milhões num cartão
  -- rotulado "despesas" (mig. 049).
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'conta_codigo',    conta_codigo,
      'conta_descricao', conta_descricao,
      'saldo_atual',     saldo_atual
    )
  ), '[]'::jsonb)
    into v_nao_mapeados
    from public.balancete_lancamentos
   where balancete_id = v_balancete_id
     and rubrica_code is null
     and conta_codigo not like '7.1.1.01.%';

  return jsonb_build_object(
    'has_plano',          true,
    'has_balancete',      v_balancete_id is not null,
    'balancete_id',       v_balancete_id,
    'data_referencia',    v_balancete_data,
    'saldo_disponivel',   v_balancete_saldo,
    'rendimento_liquido', v_balancete_rend,
    'rubricas',           coalesce(v_rubricas, '[]'::jsonb),
    'nao_mapeados',       v_nao_mapeados
  );
end;
$$;

comment on function public.get_previsto_vs_realizado is
  'Cruza o plano ativo com o balancete mais recente. Cada rubrica traz `detalhes` (itens do plano com previsto, realizado e saldo), `contas` (contas do balancete, com o item de cada uma; conta dividida aparece uma vez por item), `realizado_sem_item` e `previsto_sem_descricao`. Item resolvido na leitura (mig. 077). `nao_mapeados` exclui receitas. Guard: assert_project_allowed.';

-- ------------------------------------------------------------
-- (E) rubrica de uma conta só naquele centro
-- ------------------------------------------------------------
create table if not exists public.conta_rubrica_projeto (
  project_id   uuid not null references public.projects(id) on delete cascade,
  conta_codigo text not null,
  rubrica_code text not null references public.rubricas(code),
  observacao   text,
  criado_por   uuid default auth.uid(),
  criado_em    timestamptz not null default now(),
  primary key (project_id, conta_codigo)
);

comment on table public.conta_rubrica_projeto is
  'Rubrica de uma conta do balancete num centro específico (mig. 077). Vence o mapa global; a resposta explícita da revisão vence as duas.';

alter table public.conta_rubrica_projeto enable row level security;
drop policy if exists "Escopo lê rubrica por centro" on public.conta_rubrica_projeto;
create policy "Escopo lê rubrica por centro" on public.conta_rubrica_projeto
  for select to authenticated
  using (public.is_admin() or project_id = any(public.allowed_project_ids()));
revoke all on public.conta_rubrica_projeto from anon;
revoke insert, update, delete, truncate on public.conta_rubrica_projeto from authenticated;
grant select on public.conta_rubrica_projeto to authenticated;

drop trigger if exists trg_bloqueia_agente on public.conta_rubrica_projeto;
create trigger trg_bloqueia_agente before insert or update or delete on public.conta_rubrica_projeto
  for each statement execute function public.bloqueia_escrita_do_agente();

-- Corpo da 053 com a consulta a conta_rubrica_projeto.
create or replace function public.auto_resolve_rubrica_lancamento()
returns trigger
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_proj      uuid;
  v_explicita boolean := new.rubrica_code is not null;
  v_regra     public.conta_item_map;
  v_item      text;
  v_letra     text;
begin
  -- resposta humana marcada: o backfill da 053 nunca a sobrescreve
  new.classificado_na_revisao := new.classificado_na_revisao
                                 or new.rubrica_code is not null
                                 or new.item_descricao is not null;
  if not v_explicita then
    new.rubrica_code := public.resolve_rubrica_for_conta(new.conta_codigo);
  end if;

  select project_id into v_proj from public.balancetes where id = new.balancete_id;
  if v_proj is null then
    return new;
  end if;

  -- rubrica da conta naquele centro (mig. 077): vence o mapa global
  if not v_explicita then
    select c.rubrica_code into v_letra from public.conta_rubrica_projeto c
     where c.project_id = v_proj and c.conta_codigo = new.conta_codigo;
    new.rubrica_code := coalesce(v_letra, new.rubrica_code);
  end if;

  if new.item_descricao is not null then
    -- item respondido na revisão: vale se existir no plano com essa letra
    new.item_descricao := public.item_do_plano(v_proj, new.rubrica_code, new.item_descricao);
    return new;
  end if;

  -- conta dividida (mig. 077): a leitura reparte; nada é gravado na linha
  if exists (select 1 from public.conta_item_divisao d
              where d.project_id = v_proj and d.conta_codigo = new.conta_codigo
                and d.rubrica_code = new.rubrica_code) then
    return new;
  end if;

  v_regra := public.regra_item(v_proj, new.conta_codigo);
  if v_regra.conta_prefix is not null then
    v_item := public.item_do_plano(v_proj, v_regra.rubrica_code, v_regra.item_descricao);
    -- regra do projeto vence a letra do mapa; não vence a resposta explícita
    if v_item is not null and (not v_explicita or v_regra.rubrica_code = new.rubrica_code) then
      new.rubrica_code   := v_regra.rubrica_code;
      new.item_descricao := v_item;
      return new;
    end if;
  end if;

  if new.rubrica_code is not null then
    if public.conta_e_tarifa(new.conta_codigo) then
      new.item_descricao := public.item_bancario(v_proj, new.rubrica_code);
    elsif v_regra.conta_prefix is null or v_regra.rubrica_code <> new.rubrica_code then
      new.item_descricao := public.item_unico(v_proj, new.rubrica_code);
    end if;
  end if;
  return new;
end;
$$;

-- ------------------------------------------------------------
-- (D) dados aprovados pelo Victor em 30/11/2026
-- ------------------------------------------------------------
-- Lista conta a conta. Um item que não exista no plano ativo, ou um código
-- de centro repetido, para a migração inteira: o efeito seria outro.
create temp table _077_regras (code text, conta text, rubrica text, item text);
insert into _077_regras values
    ('30.068', '7.1.3.05.01.00034', 'b', 'Serviços técnicos especializaos'),
    ('30.117', '7.1.3.05.01.97014', 'b', 'Outros serviços'),
    ('30.117', '7.1.3.05.01.00011', 'b', 'Manutenção de máquinas e equipamentos'),
    ('30.117', '7.1.3.05.01.00054', 'b', 'Despesas Bancárias'),
    ('30.111', '7.1.3.05.01.97119', 'b', 'Outros serviços'),
    ('30.111', '7.1.3.05.01.00014', 'b', 'Outros serviços'),
    ('30.111', '7.1.3.03.01.00006', 'e', 'Outros materiais'),
    ('30.111', '7.1.3.03.01.97120', 'e', 'Outros materiais'),
    ('30.113', '7.1.3.05.01.00045', 'b', 'Hospedagem e Alimentação'),
    ('30.113', '7.1.3.05.01.00018', 'b', 'Hospedagem e Alimentação'),
    ('30.113', '7.1.3.05.01.9#2597013', 'b', 'Serviços de transporte'),
    ('30.113', '7.1.3.05.01.97014', 'b', 'Serviços de transporte'),
    ('30.113', '7.1.3.05.01.00027', 'b', 'Outros serviços'),
    ('30.113', '7.1.3.05.01.00008', 'b', 'Outros serviços'),
    ('30.113', '7.1.3.05.01.00011', 'b', 'Serviços de Terceiros - Serviço de Manutenção'),
    ('30.113', '7.1.3.05.01.00001', 'b', 'Outros serviços'),
    ('30.113', '7.1.3.05.01.92446', 'b', 'Outros serviços'),
    ('30.113', '7.1.3.05.01.00099', 'b', 'Outros serviços'),
    ('30.113', '7.1.3.03.01.00003', 'e', 'Outros materiais'),
    ('30.113', '7.1.3.03.01.00006', 'e', 'Material de expediente'),
    ('30.113', '7.1.3.03.01.00001', 'e', 'Combustível'),
    ('30.113', '7.1.3.03.01.00013', 'e', 'Outros materiais'),
    ('30.113', '7.1.3.03.01.00017', 'e', 'Material de manutenção de máquinas e equipamentos'),
    ('78.215', '7.1.3.05.01.00011', 'b', 'Manutenção preventiva dos equipamentos do DATA Center LAMCAD'),
    ('78.215', '7.1.3.05.01.00035', 'b', 'Outros Serviços De Terceiros, Pessoa Jurídica');

create temp table _077_divisao (code text, conta text, rubrica text, item text, valor numeric, obs text);
insert into _077_divisao values
    ('30.106', '7.1.3.05.01.00035', 'b', 'Impressão do Livro 1', 24740.00, 'Dedução de 30/11/2026, a confirmar com a FUNAPE.'),
    ('30.106', '7.1.3.05.01.00035', 'b', 'Impressão de banners',   450.00, 'Dedução de 30/11/2026, a confirmar com a FUNAPE.');

do $$
declare r record; n integer;
begin
  for r in select distinct code from (select code from _077_regras union select code from _077_divisao
                                      union values ('30.111'), ('78.215'), ('30.113')) x loop
    select count(*) into n from public.projects where code = r.code;
    if n <> 1 then raise exception '077: esperava 1 projeto com o código %, achei %', r.code, n; end if;
  end loop;
  for r in select x.*, p.id from (select code, rubrica, item from _077_regras
                                  union all select code, rubrica, item from _077_divisao) x
             join public.projects p on p.code = x.code loop
    if public.item_do_plano(r.id, r.rubrica, r.item) is null then
      raise exception '077: "%" não é item de % no plano ativo do %', r.item, r.rubrica, r.code;
    end if;
  end loop;
end $$;

-- Regra que já exista com outra decisão não é trocada: para e pergunta.
do $$
declare r record;
begin
  for r in select x.*, m.item_descricao as atual, m.rubrica_code as letra
             from _077_regras x join public.projects p on p.code = x.code
             join public.conta_item_map m on m.project_id = p.id and m.conta_prefix = x.conta
            where m.rubrica_code <> x.rubrica or public.norm_item(m.item_descricao) is distinct from public.norm_item(x.item) loop
    raise exception '077: o % já tem outra regra para %: % › %', r.code, r.conta, r.letra, r.atual;
  end loop;
end $$;

-- Conta dividida não pode ter também uma regra de item inteiro.
do $$
begin
  if exists (select 1 from _077_divisao x join public.projects p on p.code = x.code
              cross join lateral public.regra_item(p.id, x.conta) m where m.conta_prefix is not null) then
    raise exception '077: conta a dividir já tem regra de item';
  end if;
end $$;

insert into public.conta_item_map (project_id, conta_prefix, rubrica_code, item_descricao, criado_por, criado_em)
select p.id, x.conta, x.rubrica, x.item, null, '2026-11-30 12:00:00-03'
  from _077_regras x join public.projects p on p.code = x.code
on conflict (project_id, conta_prefix) do nothing;

insert into public.conta_item_divisao (project_id, conta_codigo, rubrica_code, item_descricao, valor, observacao, criado_por, criado_em)
select p.id, x.conta, x.rubrica, x.item, x.valor, x.obs, null, '2026-11-30 12:00:00-03'
  from _077_divisao x join public.projects p on p.code = x.code
on conflict (project_id, conta_codigo, rubrica_code, item_descricao) do nothing;

do $$
begin
  if exists (
    select 1 from (select d.*, p.code from public.conta_item_divisao d join public.projects p on p.id = d.project_id
                    where (p.code, d.conta_codigo, d.rubrica_code) in (select code, conta, rubrica from _077_divisao)) d
      full join _077_divisao x on x.code = d.code and x.conta = d.conta_codigo and x.rubrica = d.rubrica_code and x.item = d.item_descricao
     where x.code is null or d.project_id is null or d.valor <> x.valor) then
    raise exception '077: divisão já gravada diferente da aprovada';
  end if;
end $$;

-- Contas na letra errada. Linha com item escolhido por pessoa não é trocada.
do $$
begin
  if exists (select 1 from public.balancete_lancamentos bl
               join public.balancetes b on b.id = bl.balancete_id
               join public.projects p on p.id = b.project_id
              where bl.rubrica_code = 'b' and bl.item_descricao is not null
                and (p.code, bl.conta_codigo) in (('30.111', '7.1.3.05.01.92194'), ('78.215', '7.1.3.05.01.00072'))) then
    raise exception '077: conta a trocar de letra já tem item escolhido';
  end if;
end $$;

insert into public.conta_rubrica_map (conta_prefix, rubrica_code, descricao, created_at) values
  ('7.1.3.05.01.92194', 'a.enc', 'SERVICO DE MEDICINA NO TRABALHO (encargo de CLT; Victor, 30/11/2026)', '2026-11-30 12:00:00-03'),
  ('7.1.3.05.01.00072', 'dao',   'DESPESA ADM E OPERACIONAL (DAO) (Victor, 30/11/2026)', '2026-11-30 12:00:00-03')
on conflict (conta_prefix) do update set rubrica_code = excluded.rubrica_code, descricao = excluded.descricao, ativo = true
 where public.conta_rubrica_map.rubrica_code is distinct from excluded.rubrica_code
    or not public.conta_rubrica_map.ativo;

update public.balancete_lancamentos bl
   set rubrica_code = x.rubrica, item_descricao = null
  from (values ('30.111', '7.1.3.05.01.92194', 'a.enc'), ('78.215', '7.1.3.05.01.00072', 'dao')) as x(code, conta, rubrica)
  join public.projects p on p.code = x.code
  join public.balancetes b on b.project_id = p.id
 where bl.balancete_id = b.id and bl.conta_codigo = x.conta and bl.rubrica_code = 'b';

-- Receita no lugar de despesa no plano do 78.215. Só apaga se as duas linhas
-- forem exatamente as vistas e o resto do plano fechar com o total dele.
do $$
declare v_plano uuid; v_total numeric; n integer; v_receita numeric; v_soma numeric;
begin
  select pt.id, pt.valor_total_plano into v_plano, v_total
    from public.planos_trabalho pt join public.projects p on p.id = pt.project_id
   where p.code = '78.215' and pt.ativo;
  select count(distinct descricao_livre) + 10 * (count(*) - count(distinct descricao_livre)), coalesce(sum(valor_previsto), 0) into n, v_receita from public.plano_rubricas
   where plano_id = v_plano and rubrica_code = 'b'
     and ((descricao_livre = '1- Receita Total' and valor_previsto = 345200.00)
       or (descricao_livre = 'Rendimentos Total' and valor_previsto = 36398.71));
  select sum(valor_previsto) into v_soma from public.plano_rubricas where plano_id = v_plano;
  if n = 0 and v_soma is not distinct from v_total and not exists (
    select 1 from public.plano_rubricas where plano_id = v_plano
       and public.norm_item(descricao_livre) ~ '(^| )(receita|rendimentos) total') then return; end if;
  if n <> 2 or v_soma - v_receita is distinct from v_total then
    raise exception '077: plano do 78.215 diferente do conferido (% linhas, soma %, total %)', n, v_soma, v_total;
  end if;
  delete from public.plano_rubricas
   where plano_id = v_plano and rubrica_code = 'b'
     and ((descricao_livre = '1- Receita Total' and valor_previsto = 345200.00)
       or (descricao_livre = 'Rendimentos Total' and valor_previsto = 36398.71));
end $$;

-- Ganho econômico do 30.113 (Victor, 30/11/2026).
insert into public.conta_rubrica_projeto (project_id, conta_codigo, rubrica_code, observacao, criado_por, criado_em)
select p.id, '7.1.3.50.02.09999', 'g', 'Outras doações = ganho econômico do plano (Victor, 30/11/2026).', null, '2026-11-30 12:00:00-03'
  from public.projects p where p.code = '30.113'
on conflict (project_id, conta_codigo) do nothing;

do $$
begin
  if not exists (select 1 from public.conta_rubrica_projeto c join public.projects p on p.id = c.project_id
                  where p.code = '30.113' and c.conta_codigo = '7.1.3.50.02.09999' and c.rubrica_code = 'g') then
    raise exception '077: o 30.113 já tem outra rubrica para Outras doações';
  end if;
end $$;

update public.balancete_lancamentos bl
   set rubrica_code = 'g'
  from public.projects p
  join public.balancetes b on b.project_id = p.id
 where p.code = '30.113' and bl.balancete_id = b.id
   and bl.conta_codigo = '7.1.3.50.02.09999' and bl.rubrica_code is null;

-- 30.111: saída sem rubrica, a identificar.
insert into public.pendencias (id, chave, project_id, tipo, titulo, detalhe, situacao, origem, criada_em)
select md5('lapig:pendencia:30.111:7.1.3.50.02.00008')::uuid, 'balancete:30.111:7.1.3.50.02.00008', p.id, 'balancete',
       'Identificar a saída de R$ 12.881,89 (transferência de direitos e obrigações)',
       jsonb_build_object(
         'descricao', 'A conta não tem rubrica, então o valor não é descontado do livre. O balancete confirma que é saída, mas não diz o motivo nem o destino.',
         'conta', '7.1.3.50.02.00008 (reduzido 2532008)',
         'observacao', 'Perguntar à Mariana, que conhece melhor o caso (Victor, 30/11/2026).'),
       'aberta', 'claude', '2026-11-30 12:00:00-03'
  from public.projects p where p.code = '30.111'
on conflict (chave) do nothing;

insert into public.pendencias (id, chave, project_id, tipo, titulo, detalhe, situacao, origem, criada_em)
select md5('lapig:pendencia:78.215:aditivo5')::uuid, 'contrato:78.215:aditivo5-vigencia', p.id, 'contrato',
       'Esclarecer a vigência do 5º termo aditivo (31/03/2027 ou 31/12/2027)',
       jsonb_build_object(
         'descricao', 'O quinto aditivo traz duas leituras para o fim da vigência. Até esclarecer, vale a menor, 31/03/2027.',
         'observacao', 'Conversar com a FUNAPE (Victor, 30/11/2026).'),
       'aberta', 'claude', '2026-11-30 12:00:00-03'
  from public.projects p where p.code = '78.215'
on conflict (chave) do nothing;

drop table _077_regras;
drop table _077_divisao;

commit;
