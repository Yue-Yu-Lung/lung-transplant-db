-- 肺移植患者信息数据库 建表脚本（由 scripts/gen_sql.js 生成，请勿手改 schema.sql）

create table if not exists app_users (
  email text primary key,
  name text,
  role text not null default 'editor',
  created_at timestamptz not null default now()
);
alter table app_users enable row level security;

create or replace function ltx_is_member() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from app_users where lower(email) = lower(auth.jwt() ->> 'email'));
$$;

drop policy if exists app_users_read on app_users;
create policy app_users_read on app_users for select to authenticated using (ltx_is_member());

create or replace function ltx_touch() returns trigger language plpgsql as $$
begin new.updated_at := now(); return new; end $$;

-- FiO2 可填 21–100（%）或 0.21–1.0
create or replace function ltx_pf(pao2 numeric, fio2 numeric) returns numeric
language sql immutable as $$
  select case when pao2 is null or fio2 is null or fio2 <= 0 then null
              when fio2 <= 1 then round(pao2 / fio2)
              else round(pao2 / (fio2 / 100)) end;
$$;

-- ISHLT 2016 PGD 分级
create or replace function ltx_pgd_grade(infiltrate text, oxygen_mode text, pao2 numeric, fio2 numeric, ecmo boolean, ecmo_reason text)
returns integer language sql immutable as $$
  select case
    when coalesce(ecmo, false) and coalesce(ecmo_reason, '') = '单纯循环支持' then null
    when coalesce(ecmo, false) then 3
    when infiltrate is null then null
    when infiltrate = '无' then 0
    when oxygen_mode in ('鼻导管', '未吸氧') then 1
    when fio2 is not null and ((fio2 > 1 and fio2 < 30) or (fio2 <= 1 and fio2 < 0.3)) then 1
    when ltx_pf(pao2, fio2) is null then null
    when ltx_pf(pao2, fio2) > 300 then 1
    when ltx_pf(pao2, fio2) >= 200 then 2
    else 3 end;
$$;

alter function ltx_touch() set search_path = public;
alter function ltx_pf(numeric, numeric) set search_path = public;
alter function ltx_pgd_grade(text, text, numeric, numeric, boolean, text) set search_path = public;
revoke execute on function ltx_is_member() from public, anon;
grant execute on function ltx_is_member() to authenticated;
