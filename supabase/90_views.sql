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
