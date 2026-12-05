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


create table if not exists patients (
  id bigint generated always as identity primary key,
  study_id text not null unique,
  sex text,
  age integer,
  height_cm numeric,
  weight_kg numeric,
  diagnosis text,
  indication_group text,
  tx_date date not null,
  tx_type text,
  intraop_support text,
  reperfusion_time timestamptz,
  icu_admit_time timestamptz,
  ischemia_time_min integer,
  induction text,
  immunosuppression text,
  preop_mpap numeric,
  preop_lvef numeric,
  preop_rv text,
  preop_heart_disease text,
  donor_pathogen text,
  recipient_colonization text,
  icu_discharge_time timestamptz,
  discharge_date date,
  death_date date,
  death_cause text,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table patients is '患者基本信息';

comment on column patients.study_id is '研究编号';

comment on column patients.sex is '性别';

comment on column patients.age is '年龄 (岁)';

comment on column patients.height_cm is '身高 (cm)';

comment on column patients.weight_kg is '体重 (kg)';

comment on column patients.diagnosis is '原发病/诊断';

comment on column patients.indication_group is '原发病分类';

comment on column patients.tx_date is '手术日期';

comment on column patients.tx_type is '术式';

comment on column patients.intraop_support is '术中支持';

comment on column patients.reperfusion_time is '（最后一侧）再灌注时间';

comment on column patients.icu_admit_time is '入ICU时间';

comment on column patients.ischemia_time_min is '冷缺血时间 (min)';

comment on column patients.induction is '诱导方案';

comment on column patients.immunosuppression is '基础免疫抑制方案';

comment on column patients.preop_mpap is '术前 mPAP (mmHg)';

comment on column patients.preop_lvef is '术前 LVEF (%)';

comment on column patients.preop_rv is '术前右心功能';

comment on column patients.preop_heart_disease is '基础心脏病';

comment on column patients.donor_pathogen is '供体病原学';

comment on column patients.recipient_colonization is '受体术前定植或感染';

comment on column patients.icu_discharge_time is '转出ICU时间';

comment on column patients.discharge_date is '出院日期';

comment on column patients.death_date is '死亡日期';

comment on column patients.death_cause is '死亡原因';

comment on column patients.notes is '备注';

drop trigger if exists patients_touch on patients;
create trigger patients_touch before update on patients for each row execute function ltx_touch();

alter table patients enable row level security;
drop policy if exists patients_members on patients;
create policy patients_members on patients for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

create table if not exists pgd_assessments (
  id bigint generated always as identity primary key,
  patient_id bigint not null references patients(id) on delete cascade,
  timepoint text not null,
  assess_time timestamptz,
  infiltrate text,
  oxygen_mode text,
  pao2 numeric,
  fio2 numeric,
  ecmo boolean,
  ecmo_reason text,
  pf_ratio numeric generated always as (ltx_pf(pao2, fio2)) stored,
  grade_auto integer generated always as (ltx_pgd_grade(infiltrate, oxygen_mode, pao2, fio2, ecmo, ecmo_reason)) stored,
  grade_manual text,
  grade_final text generated always as (coalesce(grade_manual, ltx_pgd_grade(infiltrate, oxygen_mode, pao2, fio2, ecmo, ecmo_reason)::text)) stored,
  cxr_desc text,
  cvp numeric,
  bnp numeric,
  lvef numeric,
  pasp numeric,
  ddx text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  unique (patient_id, timepoint)
);

comment on table pgd_assessments is 'PGD 评估';

comment on column pgd_assessments.timepoint is '时间点';

comment on column pgd_assessments.assess_time is '评估时间';

comment on column pgd_assessments.infiltrate is '胸片浸润影';

comment on column pgd_assessments.oxygen_mode is '氧疗/呼吸支持';

comment on column pgd_assessments.pao2 is 'PaO₂ (mmHg)';

comment on column pgd_assessments.fio2 is 'FiO₂ (%)';

comment on column pgd_assessments.ecmo is '正在使用 ECMO';

comment on column pgd_assessments.ecmo_reason is 'ECMO 原因';

comment on column pgd_assessments.pf_ratio is 'P/F（自动） (mmHg)';

comment on column pgd_assessments.grade_auto is 'PGD 分级（自动）';

comment on column pgd_assessments.grade_manual is 'PGD 分级（人工修正，可空）';

comment on column pgd_assessments.grade_final is 'PGD 最终分级';

comment on column pgd_assessments.cxr_desc is '胸片描述';

comment on column pgd_assessments.cvp is 'CVP (mmHg)';

comment on column pgd_assessments.bnp is 'BNP (pg/ml)';

comment on column pgd_assessments.lvef is 'LVEF (%)';

comment on column pgd_assessments.pasp is '肺动脉收缩压 (mmHg)';

comment on column pgd_assessments.ddx is '鉴别诊断/处理';

create index if not exists pgd_assessments_patient_idx on pgd_assessments(patient_id);

drop trigger if exists pgd_assessments_touch on pgd_assessments;
create trigger pgd_assessments_touch before update on pgd_assessments for each row execute function ltx_touch();

alter table pgd_assessments enable row level security;
drop policy if exists pgd_assessments_members on pgd_assessments;
create policy pgd_assessments_members on pgd_assessments for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

create table if not exists daily_records (
  id bigint generated always as identity primary key,
  patient_id bigint not null references patients(id) on delete cascade,
  pod integer not null,
  record_date date,
  condition text,
  consciousness text,
  rass integer,
  resp_support text,
  vent_mode text,
  fio2 numeric,
  vt_ml numeric,
  vt_per_kg numeric,
  peep numeric,
  ps numeric,
  set_rr integer,
  pplat numeric,
  etco2 numeric,
  tube_depth numeric,
  cuff_pressure numeric,
  sbt text,
  rsbi numeric,
  secretion_amount text,
  secretion_nature text,
  ph numeric,
  pao2 numeric,
  paco2 numeric,
  pf_ratio numeric generated always as (ltx_pf(pao2, fio2)) stored,
  lac numeric,
  scvo2 numeric,
  tmax numeric,
  hr integer,
  rhythm text,
  sbp integer,
  dbp integer,
  map integer,
  rr integer,
  spo2 numeric,
  cvp numeric,
  mpap numeric,
  pawp numeric,
  ci numeric,
  co numeric,
  svr numeric,
  pvr numeric,
  hemo_monitor text[],
  hemo_state text[],
  norepi numeric,
  epi numeric,
  dobutamine numeric,
  milrinone numeric,
  vasopressin numeric,
  mcs text[],
  pulm_vasodilator text,
  cardiac_symptoms text[],
  lvef numeric,
  tapse numeric,
  rvsp numeric,
  pericardial_effusion boolean,
  bnp numeric,
  ntprobnp numeric,
  tn numeric,
  ckmb numeric,
  qtc numeric,
  new_arrhythmia text,
  lv_function text,
  rv_function text,
  scr numeric,
  scr_baseline numeric,
  egfr numeric,
  crcl numeric,
  bun numeric,
  kdigo text,
  crrt boolean,
  k numeric,
  mg numeric,
  intake_ml integer,
  output_ml integer,
  balance_ml integer,
  urine_ml_h numeric,
  volume_status text[],
  fluid_strategy text[],
  nutrition text,
  wbc numeric,
  neut_pct numeric,
  crp numeric,
  pct numeric,
  il6 numeric,
  il8 numeric,
  il10 numeric,
  il1b numeric,
  il2r numeric,
  tnfa numeric,
  saa numeric,
  esr numeric,
  ferritin numeric,
  gm text,
  g_test text,
  cmv_dna text,
  infection_judgment text,
  infection_site text,
  wound text,
  tac_trough numeric,
  tac_target text,
  csa_c0 numeric,
  csa_c2 numeric,
  immuno_regimen text,
  immuno_adjust text,
  acr_suspected boolean,
  dsa text,
  rejection_tx text,
  pt numeric,
  aptt numeric,
  inr numeric,
  fib numeric,
  ddimer numeric,
  plt numeric,
  hb numeric,
  anti_xa numeric,
  teg text,
  chest_drain_ml integer,
  drain_nature text,
  air_leak boolean,
  bleeding text[],
  anticoag text,
  hemostasis text,
  dvt_us text,
  assessment text,
  raw_text text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  unique (patient_id, pod)
);

comment on table daily_records is '每日病程';

comment on column daily_records.pod is '术后第几天 POD';

comment on column daily_records.record_date is '记录日期';

comment on column daily_records.condition is '今日病情';

comment on column daily_records.consciousness is '神志';

comment on column daily_records.rass is 'RASS';

comment on column daily_records.resp_support is '呼吸支持方式';

comment on column daily_records.vent_mode is '通气模式';

comment on column daily_records.fio2 is 'FiO₂ (%)';

comment on column daily_records.vt_ml is '潮气量 (ml)';

comment on column daily_records.vt_per_kg is '潮气量/理想体重 (ml/kg)';

comment on column daily_records.peep is 'PEEP (cmH₂O)';

comment on column daily_records.ps is 'PS (cmH₂O)';

comment on column daily_records.set_rr is '呼吸频率 (次/分)';

comment on column daily_records.pplat is '平台压 (cmH₂O)';

comment on column daily_records.etco2 is 'ETCO₂ (mmHg)';

comment on column daily_records.tube_depth is '插管深度 (cm)';

comment on column daily_records.cuff_pressure is '气囊压 (cmH₂O)';

comment on column daily_records.sbt is 'SBT';

comment on column daily_records.rsbi is 'RSBI';

comment on column daily_records.secretion_amount is '气道分泌物量';

comment on column daily_records.secretion_nature is '分泌物性状';

comment on column daily_records.ph is 'pH';

comment on column daily_records.pao2 is 'PaO₂ (mmHg)';

comment on column daily_records.paco2 is 'PaCO₂ (mmHg)';

comment on column daily_records.pf_ratio is 'P/F（自动） (mmHg)';

comment on column daily_records.lac is '乳酸 (mmol/L)';

comment on column daily_records.scvo2 is 'ScvO₂ (%)';

comment on column daily_records.tmax is 'Tmax (℃)';

comment on column daily_records.hr is 'HR (次/分)';

comment on column daily_records.rhythm is '心律';

comment on column daily_records.sbp is '收缩压 (mmHg)';

comment on column daily_records.dbp is '舒张压 (mmHg)';

comment on column daily_records.map is 'MAP (mmHg)';

comment on column daily_records.rr is 'RR (次/分)';

comment on column daily_records.spo2 is 'SpO₂ (%)';

comment on column daily_records.cvp is 'CVP (mmHg)';

comment on column daily_records.mpap is 'mPAP (mmHg)';

comment on column daily_records.pawp is 'PAWP (mmHg)';

comment on column daily_records.ci is 'CI (L/min/m²)';

comment on column daily_records.co is 'CO (L/min)';

comment on column daily_records.svr is 'SVR (dyn·s·cm⁻⁵)';

comment on column daily_records.pvr is 'PVR (WU)';

comment on column daily_records.hemo_monitor is '监测方式';

comment on column daily_records.hemo_state is '血流动力学状态';

comment on column daily_records.norepi is '去甲肾上腺素 (μg/kg/min)';

comment on column daily_records.epi is '肾上腺素 (μg/kg/min)';

comment on column daily_records.dobutamine is '多巴酚丁胺 (μg/kg/min)';

comment on column daily_records.milrinone is '米力农 (μg/kg/min)';

comment on column daily_records.vasopressin is '血管加压素 (U/min)';

comment on column daily_records.mcs is '机械循环支持';

comment on column daily_records.pulm_vasodilator is '肺血管扩张药';

comment on column daily_records.cardiac_symptoms is '症状体征';

comment on column daily_records.lvef is 'LVEF (%)';

comment on column daily_records.tapse is 'TAPSE (mm)';

comment on column daily_records.rvsp is 'RVSP/PASP (mmHg)';

comment on column daily_records.pericardial_effusion is '心包积液';

comment on column daily_records.bnp is 'BNP (pg/ml)';

comment on column daily_records.ntprobnp is 'NT-proBNP (pg/ml)';

comment on column daily_records.tn is 'hs-cTn/TnI';

comment on column daily_records.ckmb is 'CK-MB';

comment on column daily_records.qtc is 'QTc (ms)';

comment on column daily_records.new_arrhythmia is '新发心律失常';

comment on column daily_records.lv_function is '左心功能判定';

comment on column daily_records.rv_function is '右心功能判定';

comment on column daily_records.scr is '肌酐 (μmol/L)';

comment on column daily_records.scr_baseline is '基线肌酐 (μmol/L)';

comment on column daily_records.egfr is 'eGFR (ml/min/1.73m²)';

comment on column daily_records.crcl is 'CrCl (ml/min)';

comment on column daily_records.bun is 'BUN (mmol/L)';

comment on column daily_records.kdigo is 'KDIGO 分期';

comment on column daily_records.crrt is 'CRRT';

comment on column daily_records.k is 'K⁺ (mmol/L)';

comment on column daily_records.mg is 'Mg²⁺ (mmol/L)';

comment on column daily_records.intake_ml is '24h 入量 (ml)';

comment on column daily_records.output_ml is '24h 出量 (ml)';

comment on column daily_records.balance_ml is '24h 平衡 (ml)';

comment on column daily_records.urine_ml_h is '尿量 (ml/h)';

comment on column daily_records.volume_status is '容量状态';

comment on column daily_records.fluid_strategy is '液体策略';

comment on column daily_records.nutrition is '营养';

comment on column daily_records.wbc is 'WBC (×10⁹/L)';

comment on column daily_records.neut_pct is 'N% (%)';

comment on column daily_records.crp is 'CRP (mg/L)';

comment on column daily_records.pct is 'PCT (ng/ml)';

comment on column daily_records.il6 is 'IL-6 (pg/ml)';

comment on column daily_records.il8 is 'IL-8 (pg/ml)';

comment on column daily_records.il10 is 'IL-10 (pg/ml)';

comment on column daily_records.il1b is 'IL-1β (pg/ml)';

comment on column daily_records.il2r is 'IL-2R (U/ml)';

comment on column daily_records.tnfa is 'TNF-α (pg/ml)';

comment on column daily_records.saa is 'SAA (mg/L)';

comment on column daily_records.esr is 'ESR (mm/h)';

comment on column daily_records.ferritin is '铁蛋白 (ng/ml)';

comment on column daily_records.gm is 'GM 试验';

comment on column daily_records.g_test is 'G 试验';

comment on column daily_records.cmv_dna is 'CMV-DNA';

comment on column daily_records.infection_judgment is '感染判定';

comment on column daily_records.infection_site is '感染部位/目标病原体';

comment on column daily_records.wound is '切口';

comment on column daily_records.tac_trough is '他克莫司谷浓度 (ng/ml)';

comment on column daily_records.tac_target is '目标范围';

comment on column daily_records.csa_c0 is '环孢素 C0 (ng/ml)';

comment on column daily_records.csa_c2 is '环孢素 C2 (ng/ml)';

comment on column daily_records.immuno_regimen is '当日抗排异方案';

comment on column daily_records.immuno_adjust is '今日调药';

comment on column daily_records.acr_suspected is '疑似急性排斥';

comment on column daily_records.dsa is 'DSA';

comment on column daily_records.rejection_tx is '抗排斥治疗';

comment on column daily_records.pt is 'PT (s)';

comment on column daily_records.aptt is 'APTT (s)';

comment on column daily_records.inr is 'INR';

comment on column daily_records.fib is '纤维蛋白原 (g/L)';

comment on column daily_records.ddimer is 'D-二聚体 (mg/L)';

comment on column daily_records.plt is 'PLT (×10⁹/L)';

comment on column daily_records.hb is 'Hb (g/L)';

comment on column daily_records.anti_xa is '抗Xa活性 (IU/ml)';

comment on column daily_records.teg is 'TEG';

comment on column daily_records.chest_drain_ml is '胸腔引流量 (ml/24h)';

comment on column daily_records.drain_nature is '引流性状';

comment on column daily_records.air_leak is '漏气';

comment on column daily_records.bleeding is '出血表现';

comment on column daily_records.anticoag is '抗凝方案';

comment on column daily_records.hemostasis is '止血/输血干预';

comment on column daily_records.dvt_us is '下肢静脉超声';

comment on column daily_records.assessment is '评估与处理';

comment on column daily_records.raw_text is '病程原文';

create index if not exists daily_records_patient_idx on daily_records(patient_id);

drop trigger if exists daily_records_touch on daily_records;
create trigger daily_records_touch before update on daily_records for each row execute function ltx_touch();

alter table daily_records enable row level security;
drop policy if exists daily_records_members on daily_records;
create policy daily_records_members on daily_records for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

create table if not exists ecmo_runs (
  id bigint generated always as identity primary key,
  patient_id bigint not null references patients(id) on delete cascade,
  mode text not null,
  phase text,
  indication text,
  start_time timestamptz,
  end_time timestamptz,
  cannulation text,
  rpm integer,
  flow numeric,
  sweep numeric,
  oxygenator text,
  complications text,
  weaned text,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table ecmo_runs is 'ECMO';

comment on column ecmo_runs.mode is '模式';

comment on column ecmo_runs.phase is '时机';

comment on column ecmo_runs.indication is '原因';

comment on column ecmo_runs.start_time is '开始时间';

comment on column ecmo_runs.end_time is '撤机时间';

comment on column ecmo_runs.cannulation is '置管部位';

comment on column ecmo_runs.rpm is '转速 (rpm)';

comment on column ecmo_runs.flow is '血流量 (L/min)';

comment on column ecmo_runs.sweep is '气流量 (L/min)';

comment on column ecmo_runs.oxygenator is '膜肺血栓';

comment on column ecmo_runs.complications is '并发症';

comment on column ecmo_runs.weaned is '结局';

comment on column ecmo_runs.notes is '备注';

create index if not exists ecmo_runs_patient_idx on ecmo_runs(patient_id);

drop trigger if exists ecmo_runs_touch on ecmo_runs;
create trigger ecmo_runs_touch before update on ecmo_runs for each row execute function ltx_touch();

alter table ecmo_runs enable row level security;
drop policy if exists ecmo_runs_members on ecmo_runs;
create policy ecmo_runs_members on ecmo_runs for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

create table if not exists vent_events (
  id bigint generated always as identity primary key,
  patient_id bigint not null references patients(id) on delete cascade,
  event text not null,
  event_time timestamptz not null,
  sbt text,
  sbt_detail text,
  post_support text,
  reason text,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table vent_events is '插管/拔管事件';

comment on column vent_events.event is '事件';

comment on column vent_events.event_time is '时间';

comment on column vent_events.sbt is 'SBT';

comment on column vent_events.sbt_detail is 'SBT 方式/时长';

comment on column vent_events.post_support is '拔管后序贯';

comment on column vent_events.reason is '原因';

comment on column vent_events.notes is '备注';

create index if not exists vent_events_patient_idx on vent_events(patient_id);

drop trigger if exists vent_events_touch on vent_events;
create trigger vent_events_touch before update on vent_events for each row execute function ltx_touch();

alter table vent_events enable row level security;
drop policy if exists vent_events_members on vent_events;
create policy vent_events_members on vent_events for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

create table if not exists bronchoscopies (
  id bigint generated always as identity primary key,
  patient_id bigint not null references patients(id) on delete cascade,
  exam_date date not null,
  pod integer,
  location text,
  anastomosis text,
  anastomosis_side text,
  stenosis_pct numeric,
  lung_water text,
  secretion text,
  secretion_ml numeric,
  bleeding text,
  bleeding_ml numeric,
  bal boolean,
  bal_tests text,
  findings text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table bronchoscopies is '支气管镜';

comment on column bronchoscopies.exam_date is '日期';

comment on column bronchoscopies.pod is 'POD';

comment on column bronchoscopies.location is '地点';

comment on column bronchoscopies.anastomosis is '吻合口';

comment on column bronchoscopies.anastomosis_side is '侧别/分级';

comment on column bronchoscopies.stenosis_pct is '管腔狭窄 (%)';

comment on column bronchoscopies.lung_water is '肺水';

comment on column bronchoscopies.secretion is '分泌物';

comment on column bronchoscopies.secretion_ml is '分泌物量 (ml)';

comment on column bronchoscopies.bleeding is '出血';

comment on column bronchoscopies.bleeding_ml is '出血量 (ml)';

comment on column bronchoscopies.bal is '行 BAL';

comment on column bronchoscopies.bal_tests is 'BAL 送检';

comment on column bronchoscopies.findings is '镜下所见/结论';

create index if not exists bronchoscopies_patient_idx on bronchoscopies(patient_id);

drop trigger if exists bronchoscopies_touch on bronchoscopies;
create trigger bronchoscopies_touch before update on bronchoscopies for each row execute function ltx_touch();

alter table bronchoscopies enable row level security;
drop policy if exists bronchoscopies_members on bronchoscopies;
create policy bronchoscopies_members on bronchoscopies for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

create table if not exists micro_specimens (
  id bigint generated always as identity primary key,
  patient_id bigint not null references patients(id) on delete cascade,
  sample_date date not null,
  specimen text,
  method text,
  result text,
  ast text,
  judgment text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table micro_specimens is '病原学标本';

comment on column micro_specimens.sample_date is '送检日期';

comment on column micro_specimens.specimen is '标本';

comment on column micro_specimens.method is '方法';

comment on column micro_specimens.result is '结果（病原体；菌量/序列数）';

comment on column micro_specimens.ast is '药敏要点';

comment on column micro_specimens.judgment is '判定';

create index if not exists micro_specimens_patient_idx on micro_specimens(patient_id);

drop trigger if exists micro_specimens_touch on micro_specimens;
create trigger micro_specimens_touch before update on micro_specimens for each row execute function ltx_touch();

alter table micro_specimens enable row level security;
drop policy if exists micro_specimens_members on micro_specimens;
create policy micro_specimens_members on micro_specimens for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

create table if not exists resistance_genes (
  id bigint generated always as identity primary key,
  patient_id bigint not null references patients(id) on delete cascade,
  sample_date date not null,
  specimen text,
  method text,
  pathogen text,
  carbapenemase text[],
  esbl_ampc text[],
  other_gn text,
  gp_genes text,
  fungal_viral text,
  virulence text,
  typing text,
  concordance text,
  interpretation text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table resistance_genes is '耐药及毒力基因';

comment on column resistance_genes.sample_date is '送检日期';

comment on column resistance_genes.specimen is '标本';

comment on column resistance_genes.method is '方法';

comment on column resistance_genes.pathogen is '对应病原体';

comment on column resistance_genes.carbapenemase is '碳青霉烯酶基因';

comment on column resistance_genes.esbl_ampc is 'ESBL/AmpC';

comment on column resistance_genes.other_gn is '其他革兰阴性耐药基因';

comment on column resistance_genes.gp_genes is '革兰阳性耐药基因';

comment on column resistance_genes.fungal_viral is '真菌/病毒/分枝杆菌耐药';

comment on column resistance_genes.virulence is '毒力基因';

comment on column resistance_genes.typing is '分型（K型/ST）';

comment on column resistance_genes.concordance is '基因型-表型一致性';

comment on column resistance_genes.interpretation is '结果解读';

create index if not exists resistance_genes_patient_idx on resistance_genes(patient_id);

drop trigger if exists resistance_genes_touch on resistance_genes;
create trigger resistance_genes_touch before update on resistance_genes for each row execute function ltx_touch();

alter table resistance_genes enable row level security;
drop policy if exists resistance_genes_members on resistance_genes;
create policy resistance_genes_members on resistance_genes for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

create table if not exists anti_infectives (
  id bigint generated always as identity primary key,
  patient_id bigint not null references patients(id) on delete cascade,
  drug text not null,
  purpose text,
  dose text,
  route text,
  freq text,
  infusion_time text,
  start_date date,
  end_date date,
  planned_days integer,
  tdm text,
  efficacy text,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table anti_infectives is '抗感染用药';

comment on column anti_infectives.drug is '药名';

comment on column anti_infectives.purpose is '性质';

comment on column anti_infectives.dose is '单次剂量';

comment on column anti_infectives.route is '途径';

comment on column anti_infectives.freq is '频次';

comment on column anti_infectives.infusion_time is '输注时间';

comment on column anti_infectives.start_date is '起始日';

comment on column anti_infectives.end_date is '停药日';

comment on column anti_infectives.planned_days is '计划疗程 (天)';

comment on column anti_infectives.tdm is 'TDM';

comment on column anti_infectives.efficacy is '疗效';

comment on column anti_infectives.notes is '备注';

create index if not exists anti_infectives_patient_idx on anti_infectives(patient_id);

drop trigger if exists anti_infectives_touch on anti_infectives;
create trigger anti_infectives_touch before update on anti_infectives for each row execute function ltx_touch();

alter table anti_infectives enable row level security;
drop policy if exists anti_infectives_members on anti_infectives;
create policy anti_infectives_members on anti_infectives for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

create table if not exists clinical_events (
  id bigint generated always as identity primary key,
  patient_id bigint not null references patients(id) on delete cascade,
  event_type text not null,
  event_date date not null,
  detail text,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table clinical_events is '并发症/其他事件';

comment on column clinical_events.event_type is '事件类型';

comment on column clinical_events.event_date is '日期';

comment on column clinical_events.detail is '详情';

comment on column clinical_events.notes is '备注';

create index if not exists clinical_events_patient_idx on clinical_events(patient_id);

drop trigger if exists clinical_events_touch on clinical_events;
create trigger clinical_events_touch before update on clinical_events for each row execute function ltx_touch();

alter table clinical_events enable row level security;
drop policy if exists clinical_events_members on clinical_events;
create policy clinical_events_members on clinical_events for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

create table if not exists mdt_records (
  id bigint generated always as identity primary key,
  patient_id bigint not null references patients(id) on delete cascade,
  topic text not null,
  mdt_time timestamptz,
  pod integer,
  form text,
  host text,
  participants text,
  problems text,
  conclusion text,
  decision text,
  plan text,
  full_text text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table mdt_records is 'MDT 讨论';

comment on column mdt_records.topic is '主题';

comment on column mdt_records.mdt_time is '时间';

comment on column mdt_records.pod is 'POD';

comment on column mdt_records.form is '形式';

comment on column mdt_records.host is '主持人';

comment on column mdt_records.participants is '参加科室及人员';

comment on column mdt_records.problems is '主要问题/提请讨论';

comment on column mdt_records.conclusion is '讨论结论';

comment on column mdt_records.decision is '诊疗决策';

comment on column mdt_records.plan is '执行计划/再评估';

comment on column mdt_records.full_text is '记录全文';

create index if not exists mdt_records_patient_idx on mdt_records(patient_id);

drop trigger if exists mdt_records_touch on mdt_records;
create trigger mdt_records_touch before update on mdt_records for each row execute function ltx_touch();

alter table mdt_records enable row level security;
drop policy if exists mdt_records_members on mdt_records;
create policy mdt_records_members on mdt_records for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

-- 统计视图
create or replace view v_pgd with (security_invoker = true) as
select p.id as patient_id, p.study_id, p.tx_date, extract(year from p.tx_date)::int as tx_year, p.tx_type, p.intraop_support,
       a.timepoint, a.pf_ratio, a.grade_auto, a.grade_final, a.ecmo, a.infiltrate
from patients p join pgd_assessments a on a.patient_id = p.id;

create or replace view v_pgd_rates with (security_invoker = true) as
select timepoint,
       count(*) filter (where grade_final in ('0','1','2','3')) as n_graded,
       count(*) filter (where grade_final = '0') as n_g0,
       count(*) filter (where grade_final = '1') as n_g1,
       count(*) filter (where grade_final = '2') as n_g2,
       count(*) filter (where grade_final = '3') as n_g3,
       round(100.0 * count(*) filter (where grade_final in ('1','2','3')) / nullif(count(*) filter (where grade_final in ('0','1','2','3')), 0), 1) as pct_any,
       round(100.0 * count(*) filter (where grade_final in ('2','3')) / nullif(count(*) filter (where grade_final in ('0','1','2','3')), 0), 1) as pct_g2plus,
       round(100.0 * count(*) filter (where grade_final = '3') / nullif(count(*) filter (where grade_final in ('0','1','2','3')), 0), 1) as pct_g3
from v_pgd group by timepoint order by array_position(array['T0','T24','T48','T72'], timepoint);

create or replace view v_patient_outcomes with (security_invoker = true) as
select p.id as patient_id, p.study_id, p.sex, p.age, p.indication_group, p.tx_date, extract(year from p.tx_date)::int as tx_year,
       p.tx_type, p.intraop_support,
       (select max(grade_final::int) from pgd_assessments a where a.patient_id = p.id and a.grade_final in ('0','1','2','3')) as pgd_max,
       (select grade_final from pgd_assessments a where a.patient_id = p.id and a.timepoint = 'T72') as pgd_t72,
       exists (select 1 from ecmo_runs e where e.patient_id = p.id and coalesce(e.phase, '') <> '术前桥接') as postop_ecmo,
       (select max(case d.kdigo when '1期' then 1 when '2期' then 2 when '3期' then 3 when '无AKI' then 0 end) from daily_records d where d.patient_id = p.id) as aki_max_stage,
       exists (select 1 from daily_records d where d.patient_id = p.id and d.crrt) as crrt,
       exists (select 1 from vent_events v where v.patient_id = p.id and v.event = '再插管') as reintubation,
       exists (select 1 from vent_events v where v.patient_id = p.id and v.event = '气管切开') as tracheostomy,
       (select min(v.event_time) from vent_events v where v.patient_id = p.id and v.event = '拔管') as first_extubation,
       round(extract(epoch from ((select min(v.event_time) from vent_events v where v.patient_id = p.id and v.event = '拔管') - coalesce(p.icu_admit_time, p.reperfusion_time))) / 3600.0, 1) as mv_hours_to_first_extubation,
       round(extract(epoch from (p.icu_discharge_time - p.icu_admit_time)) / 86400.0, 1) as icu_los_days,
       (p.discharge_date - p.tx_date) as postop_los_days,
       exists (select 1 from clinical_events c where c.patient_id = p.id and c.event_type = '急性排斥') as acute_rejection,
       exists (select 1 from clinical_events c where c.patient_id = p.id and c.event_type = '活动性出血/再开胸') as reoperation_bleeding,
       (p.death_date is not null and (p.death_date - p.tx_date) <= 30) as death_30d,
       (p.death_date is not null and (p.death_date - p.tx_date) <= 90) as death_90d,
       (p.death_date is not null and (p.discharge_date is null or p.death_date <= p.discharge_date)) as in_hospital_death
from patients p;

