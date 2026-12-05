// 用法：node scripts/gen_sql.js > supabase/schema.sql
const T = require('../web/js/schema.js');
const typ = { text: 'text', longtext: 'text', select: 'text', multi: 'text[]', num: 'numeric', int: 'integer', bool: 'boolean', date: 'date', datetime: 'timestamptz' };
const gen = {
  'pgd_assessments.pf_ratio': 'numeric generated always as (ltx_pf(pao2, fio2)) stored',
  'pgd_assessments.grade_auto': 'integer generated always as (ltx_pgd_grade(infiltrate, oxygen_mode, pao2, fio2, ecmo, ecmo_reason)) stored',
  'pgd_assessments.grade_final': "text generated always as (coalesce(grade_manual, ltx_pgd_grade(infiltrate, oxygen_mode, pao2, fio2, ecmo, ecmo_reason)::text)) stored",
  'daily_records.pf_ratio': 'numeric generated always as (ltx_pf(pao2, fio2)) stored',
  'vent_events.pre_pf': 'numeric generated always as (ltx_pf(pre_pao2, pre_fio2)) stored',
  'vent_events.post_pf': 'numeric generated always as (ltx_pf(post_pao2, post_fio2)) stored',
};
const esc = (s) => s.replace(/'/g, "''");
let out = [require('fs').readFileSync(__dirname + '/../supabase/00_functions.sql', 'utf8')];
const names = Object.keys(T);
for (const name of names) {
  const t = T[name];
  const cols = name === 'patients'
    ? ['id bigint generated always as identity primary key']
    : ['id bigint generated always as identity primary key', 'patient_id bigint not null references patients(id) on delete cascade'];
  const comments = [];
  for (const f of t.fields) {
    if (!f.k) continue;
    if (name === 'patients' && f.k === 'study_id') { cols.push('study_id text not null unique'); }
    else cols.push(`${f.k} ${gen[`${name}.${f.k}`] || typ[f.t]}${f.req && !gen[`${name}.${f.k}`] ? ' not null' : ''}`);
    comments.push(`comment on column ${name}.${f.k} is '${esc(f.l + (f.u ? ' (' + f.u + ')' : ''))}';`);
  }
  cols.push('created_at timestamptz not null default now()', 'updated_at timestamptz not null default now()', 'created_by uuid default auth.uid()');
  if (t.key) cols.push(`unique (patient_id, ${t.key.join(', ')})`);
  out.push(`create table if not exists ${name} (\n  ${cols.join(',\n  ')}\n);`);
  out.push(`comment on table ${name} is '${esc(t.label)}';`, ...comments);
  if (name !== 'patients') out.push(`create index if not exists ${name}_patient_idx on ${name}(patient_id);`);
  out.push(`drop trigger if exists ${name}_touch on ${name};\ncreate trigger ${name}_touch before update on ${name} for each row execute function ltx_touch();`);
  out.push(`alter table ${name} enable row level security;\ndrop policy if exists ${name}_members on ${name};\ncreate policy ${name}_members on ${name} for all to authenticated using (ltx_is_member()) with check (ltx_is_member());`);
}
out.push(require('fs').readFileSync(__dirname + '/../supabase/90_views.sql', 'utf8'));
console.log(out.join('\n\n'));
