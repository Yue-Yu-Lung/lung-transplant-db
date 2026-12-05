drop view if exists v_patient_outcomes, v_pgd_rates, v_pgd;
drop table if exists mdt_records, clinical_events, anti_infectives, resistance_genes, micro_specimens, imaging_records, bronchoscopies, vent_events, ecmo_daily, ecmo_runs, daily_records, pgd_assessments, patients cascade;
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
  admit_date date,
  diagnosis text,
  indication_group text,
  tx_indication text,
  tx_date date not null,
  tx_type text,
  intraop_support text,
  reperfusion_time timestamptz,
  icu_admit_time timestamptz,
  ischemia_time_min integer,
  induction text,
  immunosuppression text,
  preop_ph boolean,
  preop_mpap numeric,
  preop_lvef numeric,
  preop_rv text,
  preop_heart_disease text,
  donor_pathogen text,
  recipient_colonization text,
  history_summary text,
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

comment on column patients.admit_date is '入院日期';

comment on column patients.diagnosis is '原发病/诊断';

comment on column patients.indication_group is '原发病分类';

comment on column patients.tx_indication is '移植指征';

comment on column patients.tx_date is '手术日期';

comment on column patients.tx_type is '术式';

comment on column patients.intraop_support is '术中支持';

comment on column patients.reperfusion_time is '（最后一侧）再灌注时间';

comment on column patients.icu_admit_time is '入ICU时间';

comment on column patients.ischemia_time_min is '冷缺血时间 (min)';

comment on column patients.induction is '诱导方案';

comment on column patients.immunosuppression is '基础免疫抑制方案';

comment on column patients.preop_ph is '术前肺动脉高压';

comment on column patients.preop_mpap is '术前 mPAP (mmHg)';

comment on column patients.preop_lvef is '术前 LVEF (%)';

comment on column patients.preop_rv is '术前右心功能';

comment on column patients.preop_heart_disease is '基础心脏病';

comment on column patients.donor_pathogen is '供体病原学';

comment on column patients.recipient_colonization is '受体术前定植或感染';

comment on column patients.history_summary is '简要病史（原发病、移植指征、手术及术后主要经过）';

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
  hours_post integer,
  consciousness text,
  rass integer,
  temp numeric,
  hr integer,
  sbp integer,
  dbp integer,
  norepi numeric,
  spo2 numeric,
  breath_sounds text,
  rales text[],
  secretion_amount text,
  secretion_nature text,
  infiltrate text,
  cxr_desc text,
  oxygen_mode text,
  ph numeric,
  pao2 numeric,
  paco2 numeric,
  fio2 numeric,
  ecmo boolean,
  ecmo_reason text,
  pf_ratio numeric generated always as (ltx_pf(pao2, fio2)) stored,
  cvp numeric,
  bnp numeric,
  lvef numeric,
  pasp numeric,
  grade_auto integer generated always as (ltx_pgd_grade(infiltrate, oxygen_mode, pao2, fio2, ecmo, ecmo_reason)) stored,
  grade_manual text,
  grade_final text generated always as (coalesce(grade_manual, ltx_pgd_grade(infiltrate, oxygen_mode, pao2, fio2, ecmo, ecmo_reason)::text)) stored,
  ddx_considered text[],
  pathogen_sent text[],
  pv_stenosis text,
  ddx text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  unique (patient_id, timepoint)
);

comment on table pgd_assessments is 'PGD 评估';

comment on column pgd_assessments.timepoint is '时间点';

comment on column pgd_assessments.assess_time is '评估时间';

comment on column pgd_assessments.hours_post is '术后 (h)';

comment on column pgd_assessments.consciousness is '神志';

comment on column pgd_assessments.rass is 'RASS';

comment on column pgd_assessments.temp is '体温 (℃)';

comment on column pgd_assessments.hr is 'HR (次/分)';

comment on column pgd_assessments.sbp is '收缩压 (mmHg)';

comment on column pgd_assessments.dbp is '舒张压 (mmHg)';

comment on column pgd_assessments.norepi is '去甲肾上腺素 (μg/kg/min)';

comment on column pgd_assessments.spo2 is 'SpO₂ (%)';

comment on column pgd_assessments.breath_sounds is '双肺呼吸音';

comment on column pgd_assessments.rales is '移植肺啰音';

comment on column pgd_assessments.secretion_amount is '气道分泌物量';

comment on column pgd_assessments.secretion_nature is '分泌物性状';

comment on column pgd_assessments.infiltrate is '胸片浸润影';

comment on column pgd_assessments.cxr_desc is '胸片描述';

comment on column pgd_assessments.oxygen_mode is '氧疗/呼吸支持';

comment on column pgd_assessments.ph is 'pH';

comment on column pgd_assessments.pao2 is 'PaO₂ (mmHg)';

comment on column pgd_assessments.paco2 is 'PaCO₂ (mmHg)';

comment on column pgd_assessments.fio2 is 'FiO₂ (%)';

comment on column pgd_assessments.ecmo is '正在使用 ECMO';

comment on column pgd_assessments.ecmo_reason is 'ECMO 原因';

comment on column pgd_assessments.pf_ratio is 'P/F（自动） (mmHg)';

comment on column pgd_assessments.cvp is 'CVP (mmHg)';

comment on column pgd_assessments.bnp is 'BNP (pg/ml)';

comment on column pgd_assessments.lvef is 'LVEF (%)';

comment on column pgd_assessments.pasp is '肺动脉收缩压 (mmHg)';

comment on column pgd_assessments.grade_auto is 'PGD 分级（自动）';

comment on column pgd_assessments.grade_manual is 'PGD 分级（人工修正，可空）';

comment on column pgd_assessments.grade_final is 'PGD 最终分级';

comment on column pgd_assessments.ddx_considered is '需鉴别';

comment on column pgd_assessments.pathogen_sent is '已留取病原学';

comment on column pgd_assessments.pv_stenosis is '超声评估肺静脉吻合口';

comment on column pgd_assessments.ddx is '处理/备注';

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
  airway text,
  vent_mode text,
  fio2 numeric,
  o2_flow numeric,
  vt_ml numeric,
  vt_per_kg numeric,
  peep numeric,
  ps numeric,
  set_rr integer,
  pplat numeric,
  etco2 numeric,
  tube_depth numeric,
  cuff_pressure numeric,
  oxy_trend text,
  vent_trend text,
  breath_sounds text,
  breath_trend text,
  rales text[],
  rales_site text,
  cough_sputum boolean,
  secretion_amount text,
  secretion_nature text,
  sputum_ml numeric,
  sedation text,
  rass_target integer,
  sedation_interruption boolean,
  sbt text,
  rsbi numeric,
  ph numeric,
  pao2 numeric,
  paco2 numeric,
  pf_ratio numeric generated always as (ltx_pf(pao2, fio2)) stored,
  lac numeric,
  scvo2 numeric,
  tmax numeric,
  fever_pattern text,
  temp_trend text,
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
  hemo_actions text[],
  hemo_other text,
  extremities text,
  mottling boolean,
  crt numeric,
  jvp text,
  heart_rhythm_exam text,
  heart_sounds text,
  murmur text,
  hepatomegaly boolean,
  leg_edema text,
  norepi numeric,
  epi numeric,
  dobutamine numeric,
  milrinone numeric,
  vasopressin numeric,
  vaso_other text,
  mcs text[],
  mcs_flow numeric,
  pulm_vasodilator text,
  ino_ppm numeric,
  antiarrhythmic text,
  cardiac_symptoms text[],
  bnp numeric,
  ntprobnp numeric,
  tn numeric,
  ckmb numeric,
  myo numeric,
  marker_trend text,
  ecg_date date,
  ecg_finding text,
  qtc numeric,
  new_arrhythmia text,
  arrhythmia_tx text,
  echo_date date,
  echo_type text,
  lvef numeric,
  ef_category text,
  rwma boolean,
  e_e_ratio numeric,
  lvot_vti numeric,
  rv_size text,
  tapse numeric,
  rv_s_prime numeric,
  septum text,
  rvsp numeric,
  ivc_mm numeric,
  ivc_var numeric,
  pericardial_effusion boolean,
  valve_abn boolean,
  lv_function text,
  rv_function text,
  circulation text,
  cardiac_trend text,
  cardiac_plan text,
  scr_baseline numeric,
  scr numeric,
  egfr numeric,
  crcl numeric,
  bun numeric,
  kdigo text,
  aki_actions text[],
  crrt boolean,
  k numeric,
  mg numeric,
  liver text,
  alt numeric,
  ast numeric,
  tbil numeric,
  intake_ml integer,
  output_ml integer,
  balance_ml integer,
  urine_ml_h numeric,
  volume_status text[],
  plr text,
  svv_ppv numeric,
  ivc_assess text,
  fluid_resp_na text,
  fluid_strategy text[],
  target_balance_ml integer,
  target_cvp numeric,
  diuretic text,
  nutrition text,
  wbc numeric,
  neut_pct numeric,
  crp numeric,
  pct numeric,
  inflam_trend text,
  il6 numeric,
  il8 numeric,
  il10 numeric,
  il1b numeric,
  il2r numeric,
  tnfa numeric,
  saa numeric,
  esr numeric,
  ferritin numeric,
  cytokine_trend text,
  gm_source text,
  gm text,
  g_test text,
  cmv_dna text,
  infection_judgment text,
  infection_site text,
  target_pathogen text,
  infection_basis text,
  suspect_foci text[],
  wound text,
  catheters text[],
  catheter_days integer,
  catheter_site text,
  anti_regimen text,
  anti_efficacy text,
  anti_adjust text,
  cni text,
  cni_dose text,
  antiproliferative text,
  antiproliferative_dose text,
  steroid_dose text,
  tac_trough numeric,
  tac_target text,
  tac_trend text,
  csa_c0 numeric,
  csa_c2 numeric,
  tdm_date date,
  interacting_drugs text[],
  immuno_adjust text,
  acr_suspected boolean,
  dsa text,
  dsa_mfi numeric,
  rejection_tx text[],
  rejection_tx_detail text,
  pt numeric,
  aptt numeric,
  inr numeric,
  fib numeric,
  ddimer numeric,
  plt numeric,
  hb numeric,
  anti_xa numeric,
  teg text,
  chest_drain text,
  chest_drain_ml integer,
  drain_nature text,
  air_leak boolean,
  bleeding text[],
  dvt_us text,
  anticoag text,
  anticoag_dose text,
  anticoag_paused boolean,
  anticoag_pause_note text,
  hemostasis text[],
  hemostasis_detail text,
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

comment on column daily_records.airway is '人工气道';

comment on column daily_records.vent_mode is '通气模式';

comment on column daily_records.fio2 is 'FiO₂ (%)';

comment on column daily_records.o2_flow is '氧流量/高流量流量 (L/min)';

comment on column daily_records.vt_ml is '潮气量 (ml)';

comment on column daily_records.vt_per_kg is '潮气量/理想体重 (ml/kg)';

comment on column daily_records.peep is 'PEEP (cmH₂O)';

comment on column daily_records.ps is 'PS (cmH₂O)';

comment on column daily_records.set_rr is '呼吸频率 (次/分)';

comment on column daily_records.pplat is '平台压 (cmH₂O)';

comment on column daily_records.etco2 is 'ETCO₂ (mmHg)';

comment on column daily_records.tube_depth is '插管深度 (cm)';

comment on column daily_records.cuff_pressure is '气囊压 (cmH₂O)';

comment on column daily_records.oxy_trend is '氧合较前';

comment on column daily_records.vent_trend is '呼吸机条件';

comment on column daily_records.breath_sounds is '呼吸音';

comment on column daily_records.breath_trend is '移植肺呼吸音较前';

comment on column daily_records.rales is '啰音';

comment on column daily_records.rales_site is '啰音部位';

comment on column daily_records.cough_sputum is '咳嗽咳痰';

comment on column daily_records.secretion_amount is '气道分泌物量';

comment on column daily_records.secretion_nature is '分泌物性状';

comment on column daily_records.sputum_ml is '痰量 (ml/日)';

comment on column daily_records.sedation is '镇痛镇静药物';

comment on column daily_records.rass_target is '目标 RASS';

comment on column daily_records.sedation_interruption is '每日镇静唤醒';

comment on column daily_records.sbt is 'SBT';

comment on column daily_records.rsbi is 'RSBI';

comment on column daily_records.ph is 'pH';

comment on column daily_records.pao2 is 'PaO₂ (mmHg)';

comment on column daily_records.paco2 is 'PaCO₂ (mmHg)';

comment on column daily_records.pf_ratio is 'P/F（自动） (mmHg)';

comment on column daily_records.lac is '乳酸 (mmol/L)';

comment on column daily_records.scvo2 is 'ScvO₂ (%)';

comment on column daily_records.tmax is 'Tmax (℃)';

comment on column daily_records.fever_pattern is '热型';

comment on column daily_records.temp_trend is '体温较前';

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

comment on column daily_records.hemo_actions is '血流动力学处理';

comment on column daily_records.hemo_other is '血流动力学其他说明';

comment on column daily_records.extremities is '四肢';

comment on column daily_records.mottling is '皮肤花斑';

comment on column daily_records.crt is 'CRT (s)';

comment on column daily_records.jvp is '颈静脉';

comment on column daily_records.heart_rhythm_exam is '心律（听诊）';

comment on column daily_records.heart_sounds is '心音';

comment on column daily_records.murmur is '杂音';

comment on column daily_records.hepatomegaly is '肝大';

comment on column daily_records.leg_edema is '下肢水肿';

comment on column daily_records.norepi is '去甲肾上腺素 (μg/kg/min)';

comment on column daily_records.epi is '肾上腺素 (μg/kg/min)';

comment on column daily_records.dobutamine is '多巴酚丁胺 (μg/kg/min)';

comment on column daily_records.milrinone is '米力农 (μg/kg/min)';

comment on column daily_records.vasopressin is '血管加压素 (U/min)';

comment on column daily_records.vaso_other is '其他血管活性药';

comment on column daily_records.mcs is '机械循环支持';

comment on column daily_records.mcs_flow is '机械支持流量 (L/min)';

comment on column daily_records.pulm_vasodilator is '肺血管扩张药';

comment on column daily_records.ino_ppm is '吸入 NO (ppm)';

comment on column daily_records.antiarrhythmic is '抗心律失常';

comment on column daily_records.cardiac_symptoms is '症状体征';

comment on column daily_records.bnp is 'BNP (pg/ml)';

comment on column daily_records.ntprobnp is 'NT-proBNP (pg/ml)';

comment on column daily_records.tn is 'hs-cTn/TnI';

comment on column daily_records.ckmb is 'CK-MB';

comment on column daily_records.myo is 'Myo';

comment on column daily_records.marker_trend is '标志物较前';

comment on column daily_records.ecg_date is '心电图日期';

comment on column daily_records.ecg_finding is '心电图（节律、ST-T）';

comment on column daily_records.qtc is 'QTc (ms)';

comment on column daily_records.new_arrhythmia is '新发心律失常';

comment on column daily_records.arrhythmia_tx is '心律失常处理';

comment on column daily_records.echo_date is '超声日期';

comment on column daily_records.echo_type is '方式';

comment on column daily_records.lvef is 'LVEF (%)';

comment on column daily_records.ef_category is 'EF 分层';

comment on column daily_records.rwma is '节段性室壁运动异常';

comment on column daily_records.e_e_ratio is 'E/e''';

comment on column daily_records.lvot_vti is 'LVOT-VTI (cm)';

comment on column daily_records.rv_size is '右室';

comment on column daily_records.tapse is 'TAPSE (mm)';

comment on column daily_records.rv_s_prime is 'S'' (cm/s)';

comment on column daily_records.septum is '室间隔';

comment on column daily_records.rvsp is 'RVSP/PASP (mmHg)';

comment on column daily_records.ivc_mm is 'IVC 内径 (mm)';

comment on column daily_records.ivc_var is 'IVC 变异度 (%)';

comment on column daily_records.pericardial_effusion is '心包积液';

comment on column daily_records.valve_abn is '明显瓣膜异常';

comment on column daily_records.lv_function is '左心功能';

comment on column daily_records.rv_function is '右心功能';

comment on column daily_records.circulation is '整体循环';

comment on column daily_records.cardiac_trend is '较前';

comment on column daily_records.cardiac_plan is '计划';

comment on column daily_records.scr_baseline is '基线肌酐 (μmol/L)';

comment on column daily_records.scr is '当前肌酐 (μmol/L)';

comment on column daily_records.egfr is 'eGFR (ml/min/1.73m²)';

comment on column daily_records.crcl is 'CrCl（C-G） (ml/min)';

comment on column daily_records.bun is 'BUN (mmol/L)';

comment on column daily_records.kdigo is 'KDIGO 分期';

comment on column daily_records.aki_actions is 'AKI 处理';

comment on column daily_records.crrt is 'CRRT';

comment on column daily_records.k is 'K⁺ (mmol/L)';

comment on column daily_records.mg is 'Mg²⁺ (mmol/L)';

comment on column daily_records.liver is '肝功能';

comment on column daily_records.alt is 'ALT (U/L)';

comment on column daily_records.ast is 'AST (U/L)';

comment on column daily_records.tbil is 'TBil (μmol/L)';

comment on column daily_records.intake_ml is '24h 入量 (ml)';

comment on column daily_records.output_ml is '24h 出量 (ml)';

comment on column daily_records.balance_ml is '24h 平衡 (ml)';

comment on column daily_records.urine_ml_h is '尿量 (ml/h)';

comment on column daily_records.volume_status is '容量状态';

comment on column daily_records.plr is '被动抬腿试验';

comment on column daily_records.svv_ppv is 'SVV/PPV (%)';

comment on column daily_records.ivc_assess is '下腔静脉评估';

comment on column daily_records.fluid_resp_na is '容量反应性';

comment on column daily_records.fluid_strategy is '液体策略';

comment on column daily_records.target_balance_ml is '目标平衡 (ml/24h)';

comment on column daily_records.target_cvp is '目标 CVP (mmHg)';

comment on column daily_records.diuretic is '利尿药物及剂量';

comment on column daily_records.nutrition is '营养';

comment on column daily_records.wbc is 'WBC (×10⁹/L)';

comment on column daily_records.neut_pct is 'N% (%)';

comment on column daily_records.crp is 'CRP (mg/L)';

comment on column daily_records.pct is 'PCT (ng/ml)';

comment on column daily_records.inflam_trend is '炎症指标趋势';

comment on column daily_records.il6 is 'IL-6 (pg/ml)';

comment on column daily_records.il8 is 'IL-8 (pg/ml)';

comment on column daily_records.il10 is 'IL-10 (pg/ml)';

comment on column daily_records.il1b is 'IL-1β (pg/ml)';

comment on column daily_records.il2r is 'IL-2R (U/ml)';

comment on column daily_records.tnfa is 'TNF-α (pg/ml)';

comment on column daily_records.saa is 'SAA (mg/L)';

comment on column daily_records.esr is 'ESR (mm/h)';

comment on column daily_records.ferritin is '铁蛋白 (ng/ml)';

comment on column daily_records.cytokine_trend is '细胞因子趋势';

comment on column daily_records.gm_source is 'GM/G 标本';

comment on column daily_records.gm is 'GM 试验';

comment on column daily_records.g_test is 'G 试验';

comment on column daily_records.cmv_dna is 'CMV-DNA';

comment on column daily_records.infection_judgment is '感染判定';

comment on column daily_records.infection_site is '感染部位';

comment on column daily_records.target_pathogen is '目标病原体';

comment on column daily_records.infection_basis is '判定依据';

comment on column daily_records.suspect_foci is '其他可疑感染灶';

comment on column daily_records.wound is '切口';

comment on column daily_records.catheters is '留置导管';

comment on column daily_records.catheter_days is '导管留置 (天)';

comment on column daily_records.catheter_site is '穿刺点';

comment on column daily_records.anti_regimen is '抗感染方案';

comment on column daily_records.anti_efficacy is '疗效评估';

comment on column daily_records.anti_adjust is '调整计划及依据';

comment on column daily_records.cni is '钙调磷酸酶抑制剂';

comment on column daily_records.cni_dose is 'CNI 剂量';

comment on column daily_records.antiproliferative is '抗增殖药';

comment on column daily_records.antiproliferative_dose is '抗增殖药剂量';

comment on column daily_records.steroid_dose is '激素及剂量';

comment on column daily_records.tac_trough is '他克莫司谷浓度 (ng/ml)';

comment on column daily_records.tac_target is '目标范围';

comment on column daily_records.tac_trend is '较前次';

comment on column daily_records.csa_c0 is '环孢素 C0 (ng/ml)';

comment on column daily_records.csa_c2 is '环孢素 C2 (ng/ml)';

comment on column daily_records.tdm_date is '浓度测定日期';

comment on column daily_records.interacting_drugs is '合并影响浓度药物';

comment on column daily_records.immuno_adjust is '今日调药';

comment on column daily_records.acr_suspected is '急性排斥表现（气促、低氧等）';

comment on column daily_records.dsa is 'DSA';

comment on column daily_records.dsa_mfi is 'DSA MFI';

comment on column daily_records.rejection_tx is '抗排斥治疗';

comment on column daily_records.rejection_tx_detail is '抗排斥治疗详情';

comment on column daily_records.pt is 'PT (s)';

comment on column daily_records.aptt is 'APTT (s)';

comment on column daily_records.inr is 'INR';

comment on column daily_records.fib is '纤维蛋白原 (g/L)';

comment on column daily_records.ddimer is 'D-二聚体 (mg/L)';

comment on column daily_records.plt is 'PLT (×10⁹/L)';

comment on column daily_records.hb is 'Hb (g/L)';

comment on column daily_records.anti_xa is '抗Xa活性 (IU/ml)';

comment on column daily_records.teg is 'TEG';

comment on column daily_records.chest_drain is '胸腔引流管';

comment on column daily_records.chest_drain_ml is '胸腔引流量 (ml/24h)';

comment on column daily_records.drain_nature is '引流性状';

comment on column daily_records.air_leak is '漏气';

comment on column daily_records.bleeding is '出血表现';

comment on column daily_records.dvt_us is '下肢深静脉超声';

comment on column daily_records.anticoag is '抗凝方案';

comment on column daily_records.anticoag_dose is '抗凝剂量';

comment on column daily_records.anticoag_paused is '因出血或手术创面暂停抗凝';

comment on column daily_records.anticoag_pause_note is '暂停说明';

comment on column daily_records.hemostasis is '止血干预';

comment on column daily_records.hemostasis_detail is '止血/输血详情';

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
  indication_detail text,
  start_time timestamptz,
  end_time timestamptz,
  drain_site text,
  return_site text,
  cannulation text,
  rpm integer,
  flow numeric,
  fdo2 numeric,
  sweep numeric,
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

comment on column ecmo_runs.indication_detail is '原因说明';

comment on column ecmo_runs.start_time is '开始时间';

comment on column ecmo_runs.end_time is '撤机时间';

comment on column ecmo_runs.drain_site is '引血部位';

comment on column ecmo_runs.return_site is '回血部位';

comment on column ecmo_runs.cannulation is '置管备注';

comment on column ecmo_runs.rpm is '初始转速 (rpm)';

comment on column ecmo_runs.flow is '初始血流量 (L/min)';

comment on column ecmo_runs.fdo2 is '初始氧浓度 (%)';

comment on column ecmo_runs.sweep is '初始气流量 (L/min)';

comment on column ecmo_runs.complications is '并发症';

comment on column ecmo_runs.weaned is '结局';

comment on column ecmo_runs.notes is '备注';

create index if not exists ecmo_runs_patient_idx on ecmo_runs(patient_id);

drop trigger if exists ecmo_runs_touch on ecmo_runs;
create trigger ecmo_runs_touch before update on ecmo_runs for each row execute function ltx_touch();

alter table ecmo_runs enable row level security;
drop policy if exists ecmo_runs_members on ecmo_runs;
create policy ecmo_runs_members on ecmo_runs for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

create table if not exists ecmo_daily (
  id bigint generated always as identity primary key,
  patient_id bigint not null references patients(id) on delete cascade,
  record_date date not null,
  pod integer,
  ecmo_day integer,
  mode text,
  rpm integer,
  flow numeric,
  fdo2 numeric,
  sweep numeric,
  clot_color text[],
  clot_trend text,
  consciousness text,
  rass integer,
  site_dressing text,
  limb_perfusion text,
  dp_pulse text,
  ph numeric,
  pao2 numeric,
  paco2 numeric,
  lac numeric,
  hb numeric,
  plt numeric,
  aptt numeric,
  anti_xa numeric,
  fib numeric,
  ddimer numeric,
  cxr_trend text,
  wean_assessment text,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table ecmo_daily is 'ECMO 每日';

comment on column ecmo_daily.record_date is '日期';

comment on column ecmo_daily.pod is 'POD';

comment on column ecmo_daily.ecmo_day is 'ECMO 支持第几天';

comment on column ecmo_daily.mode is '模式';

comment on column ecmo_daily.rpm is '转速 (rpm)';

comment on column ecmo_daily.flow is '血流量 (L/min)';

comment on column ecmo_daily.fdo2 is '氧浓度 (%)';

comment on column ecmo_daily.sweep is '气流量 (L/min)';

comment on column ecmo_daily.clot_color is '膜肺血栓';

comment on column ecmo_daily.clot_trend is '血栓数量';

comment on column ecmo_daily.consciousness is '神志';

comment on column ecmo_daily.rass is 'RASS';

comment on column ecmo_daily.site_dressing is '插管处敷料';

comment on column ecmo_daily.limb_perfusion is '双下肢血运';

comment on column ecmo_daily.dp_pulse is '足背动脉搏动';

comment on column ecmo_daily.ph is 'pH';

comment on column ecmo_daily.pao2 is 'PaO₂ (mmHg)';

comment on column ecmo_daily.paco2 is 'PaCO₂ (mmHg)';

comment on column ecmo_daily.lac is '乳酸 (mmol/L)';

comment on column ecmo_daily.hb is 'Hb (g/L)';

comment on column ecmo_daily.plt is 'PLT (×10⁹/L)';

comment on column ecmo_daily.aptt is 'APTT (s)';

comment on column ecmo_daily.anti_xa is '抗Xa活性 (IU/ml)';

comment on column ecmo_daily.fib is '纤维蛋白原 (g/L)';

comment on column ecmo_daily.ddimer is 'D-二聚体 (mg/L)';

comment on column ecmo_daily.cxr_trend is '胸片浸润影较前';

comment on column ecmo_daily.wean_assessment is '撤机评估';

comment on column ecmo_daily.notes is '备注';

create index if not exists ecmo_daily_patient_idx on ecmo_daily(patient_id);

drop trigger if exists ecmo_daily_touch on ecmo_daily;
create trigger ecmo_daily_touch before update on ecmo_daily for each row execute function ltx_touch();

alter table ecmo_daily enable row level security;
drop policy if exists ecmo_daily_members on ecmo_daily;
create policy ecmo_daily_members on ecmo_daily for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

create table if not exists vent_events (
  id bigint generated always as identity primary key,
  patient_id bigint not null references patients(id) on delete cascade,
  event text not null,
  event_time timestamptz not null,
  reason text,
  pre_consciousness text,
  pre_mode text,
  pre_fio2 numeric,
  pre_peep numeric,
  pre_ps numeric,
  pre_ph numeric,
  pre_pao2 numeric,
  pre_paco2 numeric,
  pre_pf numeric generated always as (ltx_pf(pre_pao2, pre_fio2)) stored,
  cxr_resolved boolean,
  hemo_stable boolean,
  vasoactive text,
  cough_reflex boolean,
  secretion_amount text,
  strong_breathing boolean,
  rsbi numeric,
  sbt text,
  sbt_method text,
  sbt_minutes integer,
  sbt_hr integer,
  sbt_rr integer,
  sbt_spo2 numeric,
  sbt_distress boolean,
  sbt_arrhythmia boolean,
  sbt_detail text,
  senior_approved boolean,
  post_support text,
  post_flow numeric,
  post_fio2 numeric,
  post_spo2 numeric,
  cough_ability text,
  sputum text,
  post_abg_hours numeric,
  post_ph numeric,
  post_pao2 numeric,
  post_paco2 numeric,
  post_pf numeric generated always as (ltx_pf(post_pao2, post_fio2)) stored,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table vent_events is '撤机/插管事件';

comment on column vent_events.event is '事件';

comment on column vent_events.event_time is '时间';

comment on column vent_events.reason is '原因';

comment on column vent_events.pre_consciousness is '神志';

comment on column vent_events.pre_mode is '呼吸机模式';

comment on column vent_events.pre_fio2 is 'FiO₂ (%)';

comment on column vent_events.pre_peep is 'PEEP (cmH₂O)';

comment on column vent_events.pre_ps is 'PS (cmH₂O)';

comment on column vent_events.pre_ph is 'pH';

comment on column vent_events.pre_pao2 is 'PaO₂ (mmHg)';

comment on column vent_events.pre_paco2 is 'PaCO₂ (mmHg)';

comment on column vent_events.pre_pf is 'P/F（自动） (mmHg)';

comment on column vent_events.cxr_resolved is '胸片浸润影明显吸收';

comment on column vent_events.hemo_stable is '血流动力学稳定';

comment on column vent_events.vasoactive is '血管活性药';

comment on column vent_events.cough_reflex is '咳嗽反射存在';

comment on column vent_events.secretion_amount is '气道分泌物量';

comment on column vent_events.strong_breathing is '自主呼吸有力';

comment on column vent_events.rsbi is 'RSBI';

comment on column vent_events.sbt is 'SBT';

comment on column vent_events.sbt_method is 'SBT 方式';

comment on column vent_events.sbt_minutes is 'SBT 时长 (min)';

comment on column vent_events.sbt_hr is 'SBT 期间 HR (次/分)';

comment on column vent_events.sbt_rr is 'SBT 期间 RR (次/分)';

comment on column vent_events.sbt_spo2 is 'SBT 期间 SpO₂ (%)';

comment on column vent_events.sbt_distress is '呼吸窘迫';

comment on column vent_events.sbt_arrhythmia is '心律失常';

comment on column vent_events.sbt_detail is 'SBT 备注';

comment on column vent_events.senior_approved is '上级医师同意';

comment on column vent_events.post_support is '拔管后序贯';

comment on column vent_events.post_flow is '流量 (L/min)';

comment on column vent_events.post_fio2 is 'FiO₂ (%)';

comment on column vent_events.post_spo2 is 'SpO₂ (%)';

comment on column vent_events.cough_ability is '咳痰能力';

comment on column vent_events.sputum is '咳出痰液';

comment on column vent_events.post_abg_hours is '复查血气时间（拔管后） (h)';

comment on column vent_events.post_ph is 'pH';

comment on column vent_events.post_pao2 is 'PaO₂ (mmHg)';

comment on column vent_events.post_paco2 is 'PaCO₂ (mmHg)';

comment on column vent_events.post_pf is 'P/F（自动） (mmHg)';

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
  anesthesia text,
  tolerance text,
  spo2 numeric,
  carina text,
  anastomosis_side text,
  mucosa text,
  anastomosis text[],
  anastomosis_grade text,
  stenosis_pct numeric,
  peri_bleeding boolean,
  airway_patent boolean,
  secretion_site text,
  secretion text,
  secretion_viscosity text,
  secretion_ml numeric,
  lung_water text,
  bleeding text,
  bleeding_ml numeric,
  hemostatic boolean,
  hemostatic_drug text,
  bal boolean,
  bal_site text,
  bal_appearance text,
  bal_tests text[],
  findings text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table bronchoscopies is '支气管镜';

comment on column bronchoscopies.exam_date is '日期';

comment on column bronchoscopies.pod is 'POD';

comment on column bronchoscopies.location is '地点';

comment on column bronchoscopies.anesthesia is '麻醉/镇静';

comment on column bronchoscopies.tolerance is '耐受';

comment on column bronchoscopies.spo2 is '术中 SpO₂ (%)';

comment on column bronchoscopies.carina is '气管隆突';

comment on column bronchoscopies.anastomosis_side is '吻合口侧别';

comment on column bronchoscopies.mucosa is '吻合口黏膜';

comment on column bronchoscopies.anastomosis is '吻合口';

comment on column bronchoscopies.anastomosis_grade is '吻合口并发症分级';

comment on column bronchoscopies.stenosis_pct is '管腔狭窄 (%)';

comment on column bronchoscopies.peri_bleeding is '吻合口周围活动性出血';

comment on column bronchoscopies.airway_patent is '各级支气管管腔通畅';

comment on column bronchoscopies.secretion_site is '分泌物部位（叶/段）';

comment on column bronchoscopies.secretion is '分泌物';

comment on column bronchoscopies.secretion_viscosity is '分泌物性状';

comment on column bronchoscopies.secretion_ml is '分泌物量 (ml)';

comment on column bronchoscopies.lung_water is '肺水';

comment on column bronchoscopies.bleeding is '出血';

comment on column bronchoscopies.bleeding_ml is '出血量 (ml)';

comment on column bronchoscopies.hemostatic is '使用止血药';

comment on column bronchoscopies.hemostatic_drug is '止血药名';

comment on column bronchoscopies.bal is '行 BAL';

comment on column bronchoscopies.bal_site is '灌洗部位';

comment on column bronchoscopies.bal_appearance is '灌洗液外观';

comment on column bronchoscopies.bal_tests is 'BAL 送检';

comment on column bronchoscopies.findings is '镜下所见/结论';

create index if not exists bronchoscopies_patient_idx on bronchoscopies(patient_id);

drop trigger if exists bronchoscopies_touch on bronchoscopies;
create trigger bronchoscopies_touch before update on bronchoscopies for each row execute function ltx_touch();

alter table bronchoscopies enable row level security;
drop policy if exists bronchoscopies_members on bronchoscopies;
create policy bronchoscopies_members on bronchoscopies for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

create table if not exists imaging_records (
  id bigint generated always as identity primary key,
  patient_id bigint not null references patients(id) on delete cascade,
  exam_date date not null,
  pod integer,
  modality text,
  change text,
  site text,
  findings text[],
  report text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table imaging_records is '影像学';

comment on column imaging_records.exam_date is '日期';

comment on column imaging_records.pod is 'POD';

comment on column imaging_records.modality is '检查';

comment on column imaging_records.change is '较前';

comment on column imaging_records.site is '部位';

comment on column imaging_records.findings is '表现';

comment on column imaging_records.report is '报告/描述';

create index if not exists imaging_records_patient_idx on imaging_records(patient_id);

drop trigger if exists imaging_records_touch on imaging_records;
create trigger imaging_records_touch before update on imaging_records for each row execute function ltx_touch();

alter table imaging_records enable row level security;
drop policy if exists imaging_records_members on imaging_records;
create policy imaging_records_members on imaging_records for all to authenticated using (ltx_is_member()) with check (ltx_is_member());

create table if not exists micro_specimens (
  id bigint generated always as identity primary key,
  patient_id bigint not null references patients(id) on delete cascade,
  sample_date date not null,
  specimen text,
  method text,
  status text,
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

comment on column micro_specimens.status is '状态';

comment on column micro_specimens.result is '结果（病原体；菌量/序列数）';

comment on column micro_specimens.ast is '药敏要点（敏感药物及MIC；耐药表型/酶型）';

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
  other_gn text[],
  gp_genes text[],
  fungal_viral text[],
  gene_other text,
  virulence text[],
  capsular text,
  st text,
  concordance text,
  concordance_detail text,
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

comment on column resistance_genes.esbl_ampc is 'ESBL/AmpC 酶基因';

comment on column resistance_genes.other_gn is '其他革兰阴性菌耐药基因';

comment on column resistance_genes.gp_genes is '革兰阳性菌耐药基因';

comment on column resistance_genes.fungal_viral is '真菌/病毒/分枝杆菌耐药';

comment on column resistance_genes.gene_other is '其他基因说明';

comment on column resistance_genes.virulence is '毒力基因';

comment on column resistance_genes.capsular is '荚膜血清型';

comment on column resistance_genes.st is '序列型 ST';

comment on column resistance_genes.concordance is '基因型与表型药敏一致性';

comment on column resistance_genes.concordance_detail is '不一致说明';

comment on column resistance_genes.interpretation is '结果解读（耐药机制及可选药物）';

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
  dose numeric,
  dose_unit text,
  route text,
  freq text,
  freq_detail text,
  infusion_time text,
  start_date date,
  start_pod integer,
  end_date date,
  planned_days integer,
  tdm text,
  efficacy text,
  efficacy_basis text[],
  adjust_plan text,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table anti_infectives is '抗感染用药';

comment on column anti_infectives.drug is '药名';

comment on column anti_infectives.purpose is '性质';

comment on column anti_infectives.dose is '单次剂量';

comment on column anti_infectives.dose_unit is '剂量单位';

comment on column anti_infectives.route is '途径';

comment on column anti_infectives.freq is '频次';

comment on column anti_infectives.freq_detail is '频次说明';

comment on column anti_infectives.infusion_time is '输注时间';

comment on column anti_infectives.start_date is '起始日';

comment on column anti_infectives.start_pod is '起始 POD';

comment on column anti_infectives.end_date is '停药日';

comment on column anti_infectives.planned_days is '计划疗程 (天)';

comment on column anti_infectives.tdm is 'TDM（浓度/目标/未测）';

comment on column anti_infectives.efficacy is '疗效';

comment on column anti_infectives.efficacy_basis is '疗效依据';

comment on column anti_infectives.adjust_plan is '调整计划及依据';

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
  purpose text,
  mdt_time timestamptz,
  mdt_end_time timestamptz,
  pod integer,
  bed_no text,
  venue text,
  form text,
  host text,
  recorder text,
  participants text,
  reporter text,
  history_summary text,
  main_problems text,
  mdt_questions text,
  general_status text,
  physical_exam text,
  tests text,
  current_treatment text,
  proposed_plan text,
  infection_judgment text,
  infection_site text,
  target_pathogen text,
  judgment_basis text,
  ddx_pgd text,
  ddx_acr text,
  ddx_volume text,
  dose_crrt boolean,
  dose_ecmo boolean,
  dose_conclusion text,
  dose_adjust text,
  cni_interaction boolean,
  qtc_prolong boolean,
  adverse text,
  efficacy_hours integer,
  efficacy text,
  efficacy_basis text[],
  other_tx text[],
  anti_plan text,
  anti_plan_reason text,
  reassess_date date,
  lv_function text,
  rv_function text,
  circulation text,
  cardiac_trend text,
  volume_mgmt text[],
  diuretic text,
  target_balance_ml integer,
  target_cvp numeric,
  inotropes text,
  pulm_vasodilator text,
  ino_ppm numeric,
  antiarrhythmic text,
  mcs_plan text,
  other_tx_cardiac text,
  attending text,
  attending_speech text,
  chief text,
  chief_speech text,
  icu_speaker text,
  icu_speech text,
  pharmacist text,
  pharmacist_speech text,
  team_speaker text,
  team_speech text,
  other_speech text,
  summarizer text,
  conclusion text,
  decision text,
  plan text,
  further_tests text,
  reassess text,
  repeat_mdt text,
  repeat_mdt_date date,
  family_comm text,
  record_date date,
  full_text text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

comment on table mdt_records is 'MDT 讨论';

comment on column mdt_records.topic is '主题';

comment on column mdt_records.purpose is 'MDT 目的';

comment on column mdt_records.mdt_time is '开始时间';

comment on column mdt_records.mdt_end_time is '结束时间';

comment on column mdt_records.pod is 'POD';

comment on column mdt_records.bed_no is '床号';

comment on column mdt_records.venue is '地点';

comment on column mdt_records.form is '形式';

comment on column mdt_records.host is '主持人（职称）';

comment on column mdt_records.recorder is '记录人';

comment on column mdt_records.participants is '参加科室及人员（姓名及职称）';

comment on column mdt_records.reporter is '汇报人';

comment on column mdt_records.history_summary is '病史摘要';

comment on column mdt_records.main_problems is '目前存在的主要问题';

comment on column mdt_records.mdt_questions is '提请 MDT 讨论的问题';

comment on column mdt_records.general_status is '一般情况（神志、体温、生命体征、氧合、分泌物、血管活性药、营养出入量）';

comment on column mdt_records.physical_exam is '查体';

comment on column mdt_records.tests is '辅助检查（检验、病原学、影像、气管镜、心电图、超声等）';

comment on column mdt_records.current_treatment is '目前治疗方案';

comment on column mdt_records.proposed_plan is '下一步计划（拟定）';

comment on column mdt_records.infection_judgment is '感染判定';

comment on column mdt_records.infection_site is '感染部位';

comment on column mdt_records.target_pathogen is '目标病原体';

comment on column mdt_records.judgment_basis is '判定依据';

comment on column mdt_records.ddx_pgd is '鉴别：PGD';

comment on column mdt_records.ddx_acr is '鉴别：急性排斥';

comment on column mdt_records.ddx_volume is '鉴别：容量过负荷';

comment on column mdt_records.dose_crrt is '剂量评估：CRRT';

comment on column mdt_records.dose_ecmo is '剂量评估：ECMO';

comment on column mdt_records.dose_conclusion is '剂量结论';

comment on column mdt_records.dose_adjust is '需调整为';

comment on column mdt_records.cni_interaction is '与他克莫司/环孢素相互作用';

comment on column mdt_records.qtc_prolong is 'QTc 延长';

comment on column mdt_records.adverse is '其他不良反应';

comment on column mdt_records.efficacy_hours is '用药后评价时间 (h)';

comment on column mdt_records.efficacy is '疗效评价';

comment on column mdt_records.efficacy_basis is '评价依据';

comment on column mdt_records.other_tx is '其他治疗';

comment on column mdt_records.anti_plan is '抗感染计划';

comment on column mdt_records.anti_plan_reason is '理由';

comment on column mdt_records.reassess_date is '预计停药或再评估日期';

comment on column mdt_records.lv_function is '左心功能';

comment on column mdt_records.rv_function is '右心功能';

comment on column mdt_records.circulation is '整体循环';

comment on column mdt_records.cardiac_trend is '较前';

comment on column mdt_records.volume_mgmt is '容量管理';

comment on column mdt_records.diuretic is '利尿药物及剂量';

comment on column mdt_records.target_balance_ml is '目标出入量平衡 (ml/24h)';

comment on column mdt_records.target_cvp is '目标 CVP (mmHg)';

comment on column mdt_records.inotropes is '血管活性药及正性肌力药（剂量及调整）';

comment on column mdt_records.pulm_vasodilator is '肺血管扩张药';

comment on column mdt_records.ino_ppm is '吸入 NO (ppm)';

comment on column mdt_records.antiarrhythmic is '抗心律失常';

comment on column mdt_records.mcs_plan is '机械支持（ECMO 参数及撤机评估）';

comment on column mdt_records.other_tx_cardiac is '其他治疗（抗凝/电解质纠正等）';

comment on column mdt_records.attending is '主治医师';

comment on column mdt_records.attending_speech is '主治医师发言';

comment on column mdt_records.chief is '主任医师';

comment on column mdt_records.chief_speech is '主任医师发言';

comment on column mdt_records.icu_speaker is '重症医学科';

comment on column mdt_records.icu_speech is '重症医学科发言';

comment on column mdt_records.pharmacist is '临床药师';

comment on column mdt_records.pharmacist_speech is '药剂科用药指导';

comment on column mdt_records.team_speaker is '呼吸科/肺循环团队';

comment on column mdt_records.team_speech is '呼吸科/肺循环团队发言';

comment on column mdt_records.other_speech is '其他科室发言';

comment on column mdt_records.summarizer is '总结人';

comment on column mdt_records.conclusion is '讨论结论（诊断/判定）';

comment on column mdt_records.decision is '诊疗决策';

comment on column mdt_records.plan is '具体执行计划及责任人';

comment on column mdt_records.further_tests is '下一步需完善的检查';

comment on column mdt_records.reassess is '再评估时间及指标';

comment on column mdt_records.repeat_mdt is '是否需再次 MDT';

comment on column mdt_records.repeat_mdt_date is '拟定再次 MDT 日期';

comment on column mdt_records.family_comm is '与患者及家属沟通';

comment on column mdt_records.record_date is '记录日期';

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

