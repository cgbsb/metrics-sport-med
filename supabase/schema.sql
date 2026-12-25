-- Metrics Sport Med · estrutura do banco (Supabase / Postgres)
-- Como usar: no painel do Supabase, abra SQL Editor → New query, cole este arquivo inteiro e clique em Run.
-- Pode rodar de novo sem perder dados: tudo usa "if not exists" / "or replace".

create extension if not exists pgcrypto;

-- 1. Perfis: um por conta de login. Toda conta nova nasce como paciente.
--    Para tornar uma conta médica, rode (trocando o e-mail):
--    update public.perfis set papel = 'medico' where id = (select id from auth.users where email = 'seu@email.com');
create table if not exists public.perfis (
  id uuid primary key references auth.users(id) on delete cascade,
  papel text not null default 'paciente' check (papel in ('medico','paciente')),
  nome text,
  crm text,
  criado_em timestamptz not null default now()
);

-- 2. Pacientes: o prontuário de cada paciente, sob responsabilidade de um médico.
--    "dados" guarda o registro completo do sistema (consultas, 5 Elementos, plano).
create table if not exists public.pacientes (
  id uuid primary key default gen_random_uuid(),
  medico_id uuid not null references public.perfis(id),
  usuario_id uuid unique references public.perfis(id),
  nome text not null,
  email text,
  dados jsonb not null default '{}'::jsonb,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);

-- 3. Respostas enviadas pelo paciente (pré-atendimento). O médico revisa e incorpora.
create table if not exists public.respostas (
  id bigint generated always as identity primary key,
  paciente_id uuid not null references public.pacientes(id) on delete cascade,
  tipo text not null default 'pre_atendimento',
  dados jsonb not null,
  enviado_em timestamptz not null default now(),
  lido_em timestamptz
);

-- 4. Registro diário do paciente (sono, treino, água, humor). Um por dia.
create table if not exists public.registros_diarios (
  paciente_id uuid not null references public.pacientes(id) on delete cascade,
  dia date not null,
  dados jsonb not null,
  atualizado_em timestamptz not null default now(),
  primary key (paciente_id, dia)
);

-- 5. Convites: o médico gera, o paciente usa uma vez para vincular a conta dele.
create table if not exists public.convites (
  codigo text primary key default encode(gen_random_bytes(12),'hex'),
  paciente_id uuid not null references public.pacientes(id) on delete cascade,
  criado_por uuid not null references public.perfis(id),
  expira_em timestamptz not null default now() + interval '7 days',
  usado_em timestamptz
);

-- 6. Consentimento LGPD: registro de aceite do termo pelo paciente.
create table if not exists public.consentimentos (
  id bigint generated always as identity primary key,
  usuario_id uuid not null references public.perfis(id),
  versao text not null,
  aceito_em timestamptz not null default now()
);

-- 7. Trilha de acesso: quem alterou cada prontuário e quando.
create table if not exists public.auditoria (
  id bigint generated always as identity primary key,
  usuario_id uuid,
  tabela text not null,
  registro text not null,
  acao text not null,
  em timestamptz not null default now()
);

-- Perfil criado automaticamente a cada nova conta (sempre como paciente)
create or replace function public.novo_usuario() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.perfis (id, nome) values (new.id, coalesce(new.raw_user_meta_data->>'nome', ''))
  on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists ao_criar_usuario on auth.users;
create trigger ao_criar_usuario after insert on auth.users for each row execute function public.novo_usuario();

-- Trilha de acesso e data de atualização
create or replace function public.registrar_alteracao() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_table_name = 'pacientes' and tg_op = 'UPDATE' then new.atualizado_em := now(); end if;
  insert into public.auditoria (usuario_id, tabela, registro, acao)
  values (auth.uid(), tg_table_name, coalesce(new.id::text, old.id::text), tg_op);
  return coalesce(new, old);
end $$;
drop trigger if exists audita_pacientes on public.pacientes;
create trigger audita_pacientes before insert or update or delete on public.pacientes
  for each row execute function public.registrar_alteracao();

-- Funções auxiliares
create or replace function public.sou_medico() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.perfis where id = auth.uid() and papel = 'medico')
$$;

create or replace function public.meu_paciente_id() returns uuid
language sql stable security definer set search_path = public as $$
  select id from public.pacientes where usuario_id = auth.uid()
$$;

-- O paciente usa o código do convite para vincular a conta dele ao prontuário
create or replace function public.aceitar_convite(p_codigo text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_pac uuid;
begin
  if auth.uid() is null then raise exception 'Faça login primeiro.'; end if;
  select paciente_id into v_pac from public.convites
   where codigo = p_codigo and usado_em is null and expira_em > now() for update;
  if v_pac is null then raise exception 'Convite inválido ou expirado.'; end if;
  if exists (select 1 from public.pacientes where id = v_pac and usuario_id is not null) then
    raise exception 'Este prontuário já está vinculado a uma conta.';
  end if;
  update public.pacientes set usuario_id = auth.uid() where id = v_pac;
  update public.convites set usado_em = now() where codigo = p_codigo;
  return v_pac;
end $$;

-- Regras de acesso por linha: ninguém vê nada além do que é seu
alter table public.perfis enable row level security;
alter table public.pacientes enable row level security;
alter table public.respostas enable row level security;
alter table public.registros_diarios enable row level security;
alter table public.convites enable row level security;
alter table public.consentimentos enable row level security;
alter table public.auditoria enable row level security;

drop policy if exists perfil_proprio on public.perfis;
create policy perfil_proprio on public.perfis for select using (id = auth.uid());
drop policy if exists perfil_editar on public.perfis;
create policy perfil_editar on public.perfis for update using (id = auth.uid())
  with check (id = auth.uid() and papel = (select papel from public.perfis where id = auth.uid()));

drop policy if exists medico_pacientes on public.pacientes;
create policy medico_pacientes on public.pacientes for all
  using (medico_id = auth.uid() and public.sou_medico())
  with check (medico_id = auth.uid() and public.sou_medico());
drop policy if exists paciente_ve_proprio on public.pacientes;
create policy paciente_ve_proprio on public.pacientes for select using (usuario_id = auth.uid());

drop policy if exists respostas_paciente on public.respostas;
create policy respostas_paciente on public.respostas for insert with check (paciente_id = public.meu_paciente_id());
drop policy if exists respostas_paciente_ve on public.respostas;
create policy respostas_paciente_ve on public.respostas for select using (paciente_id = public.meu_paciente_id());
drop policy if exists respostas_medico on public.respostas;
create policy respostas_medico on public.respostas for all
  using (exists (select 1 from public.pacientes p where p.id = paciente_id and p.medico_id = auth.uid()));

drop policy if exists diario_paciente on public.registros_diarios;
create policy diario_paciente on public.registros_diarios for all
  using (paciente_id = public.meu_paciente_id()) with check (paciente_id = public.meu_paciente_id());
drop policy if exists diario_medico on public.registros_diarios;
create policy diario_medico on public.registros_diarios for select
  using (exists (select 1 from public.pacientes p where p.id = paciente_id and p.medico_id = auth.uid()));

drop policy if exists convites_medico on public.convites;
create policy convites_medico on public.convites for all
  using (criado_por = auth.uid() and public.sou_medico())
  with check (criado_por = auth.uid() and public.sou_medico()
    and exists (select 1 from public.pacientes p where p.id = paciente_id and p.medico_id = auth.uid()));

drop policy if exists consentimento_proprio on public.consentimentos;
create policy consentimento_proprio on public.consentimentos for all
  using (usuario_id = auth.uid()) with check (usuario_id = auth.uid());

-- auditoria: sem política de leitura no app; consulta só pelo painel do Supabase.

grant execute on function public.aceitar_convite(text) to authenticated;
