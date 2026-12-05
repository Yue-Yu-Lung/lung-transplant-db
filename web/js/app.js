(() => {
  const S = window.LTX_SCHEMA, C = window.LTX_CONFIG;
  const sb = supabase.createClient(C.SUPABASE_URL, C.SUPABASE_ANON_KEY);
  const app = document.getElementById('app');
  const TP = ['T0', 'T24', 'T48', 'T72'];
  const TAB_ORDER = ['patients', 'pgd_assessments', 'daily_records', 'ecmo_runs', 'ecmo_daily', 'vent_events', 'bronchoscopies', 'imaging_records', 'micro_specimens', 'resistance_genes', 'anti_infectives', 'clinical_events', 'mdt_records'];
  const LIST_COLS = {
    pgd_assessments: ['timepoint', 'assess_time', 'infiltrate', 'oxygen_mode', 'pao2', 'fio2', 'ecmo', 'pf_ratio', 'grade_final'],
    daily_records: ['pod', 'record_date', 'condition', 'resp_support', 'pao2', 'fio2', 'pf_ratio', 'kdigo', 'crrt', 'tac_trough'],
    ecmo_daily: ['record_date', 'pod', 'ecmo_day', 'mode', 'rpm', 'flow', 'fdo2', 'sweep', 'clot_trend'],
    vent_events: ['event', 'event_time', 'sbt', 'sbt_method', 'pre_pf', 'post_support', 'post_pf', 'reason'],
    mdt_records: ['topic', 'mdt_time', 'pod', 'form', 'host', 'conclusion'],
  };
  const SORT = { pgd_assessments: (a, b) => TP.indexOf(a.timepoint) - TP.indexOf(b.timepoint), daily_records: (a, b) => (a.pod ?? 0) - (b.pod ?? 0) };
  let user = null, booted = false;

  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const h = (html) => { const t = document.createElement('template'); t.innerHTML = html.trim(); return t.content.firstElementChild; };
  const fields = (t) => S[t].fields.filter((f) => f.k);
  const fdef = (t, k) => fields(t).find((f) => f.k === k);
  const pct = (a, b) => (b ? (100 * a / b).toFixed(1) + '%' : '—');
  const gradeBadge = (g) => (g == null || g === '' ? '<span class="g gx">—</span>' : `<span class="g g${/^[0-3]$/.test(g) ? g : 'x'}">${esc(g)}</span>`);
  const pad = (n) => String(n).padStart(2, '0');
  const toLocalInput = (v) => { if (!v) return ''; const d = new Date(v); return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`; };

  function fmt(f, v) {
    if (v == null || v === '') return '';
    if (f?.k?.startsWith('grade')) return gradeBadge(String(v));
    if (f?.t === 'bool') return v ? '是' : '否';
    if (f?.t === 'multi') return esc((v || []).join('、'));
    if (f?.t === 'datetime') return esc(toLocalInput(v).replace('T', ' '));
    return esc(v);
  }

  async function q(p) { const { data, error } = await p; if (error) throw error; return data; }
  function flash(el, text, kind = 'err') { const m = el.querySelector('.msgbox'); if (m) m.innerHTML = text ? `<div class="msg ${kind}">${esc(text)}</div>` : ''; }

  // ---------- 登录 ----------
  function renderLogin(note) {
    app.innerHTML = `
      <div class="card login">
        <h2>肺移植患者信息数据库</h2>
        <div class="msgbox">${note ? `<div class="msg err">${esc(note)}</div>` : ''}</div>
        <div class="fld"><label>邮箱</label><input id="em" type="email" autocomplete="username"></div>
        <div class="fld" style="margin-top:.6rem"><label>密码</label><input id="pw" type="password" autocomplete="current-password"></div>
        <div class="row" style="margin-top:1rem"><button id="li">登录</button><button id="su" class="ghost">首次使用：注册</button><span class="grow"></span><a href="#" id="rp" class="muted">忘记密码</a></div>
        <p class="muted">仅限已授权成员访问。注册后需管理员把邮箱加入授权名单。</p>
      </div>`;
    const box = app.querySelector('.card');
    const em = () => box.querySelector('#em').value.trim(), pw = () => box.querySelector('#pw').value;
    box.querySelector('#pw').addEventListener('keydown', (e) => e.key === 'Enter' && box.querySelector('#li').click());
    box.querySelector('#li').onclick = async () => {
      const { error } = await sb.auth.signInWithPassword({ email: em(), password: pw() });
      if (error) flash(box, error.message.includes('Invalid') ? '邮箱或密码错误' : error.message);
    };
    box.querySelector('#su').onclick = async () => {
      if (pw().length < 8) return flash(box, '密码至少 8 位');
      const { error } = await sb.auth.signUp({ email: em(), password: pw(), options: { emailRedirectTo: location.origin + location.pathname } });
      flash(box, error ? error.message : '注册成功。请查收确认邮件，确认后再登录。', error ? 'err' : 'ok');
    };
    box.querySelector('#rp').onclick = async (e) => {
      e.preventDefault();
      if (!em()) return flash(box, '请先填写邮箱');
      const { error } = await sb.auth.resetPasswordForEmail(em(), { redirectTo: location.origin + location.pathname });
      flash(box, error ? error.message : '重置邮件已发送', error ? 'err' : 'ok');
    };
  }

  function renderShell(active) {
    app.innerHTML = `
      <header><h1>肺移植患者信息数据库</h1>
        <nav><a href="#/patients" class="${active === 'patients' ? 'on' : ''}">患者</a><a href="#/stats" class="${active === 'stats' ? 'on' : ''}">统计</a><a href="#/export" class="${active === 'export' ? 'on' : ''}">导出</a></nav>
        <span class="who">${esc(user.email)}</span><button class="ghost" id="lo">退出</button></header>
      <main id="main"></main>`;
    app.querySelector('#lo').onclick = () => sb.auth.signOut();
    return app.querySelector('#main');
  }

  // ---------- 表单 ----------
  function inputFor(f, v) {
    const id = `f_${f.k}`;
    if (f.computed) return `<div class="ro" id="${id}">${fmt(f, v) || '<span class="muted">保存后自动计算</span>'}</div>`;
    const ph = f.ph ? ` placeholder="${esc(f.ph)}"` : '';
    switch (f.t) {
      case 'select': return `<select id="${id}"><option value=""></option>${f.o.map((o) => `<option ${o === v ? 'selected' : ''}>${esc(o)}</option>`).join('')}${v && !f.o.includes(v) ? `<option selected>${esc(v)}</option>` : ''}</select>`;
      case 'multi': return `<div class="multi" id="${id}">${f.o.map((o) => `<label><input type="checkbox" value="${esc(o)}" ${(v || []).includes(o) ? 'checked' : ''}>${esc(o)}</label>`).join('')}</div>`;
      case 'bool': return `<select id="${id}"><option value=""></option><option value="1" ${v === true ? 'selected' : ''}>是</option><option value="0" ${v === false ? 'selected' : ''}>否</option></select>`;
      case 'num': return `<input id="${id}" type="number" step="any" value="${v ?? ''}"${ph}>`;
      case 'int': return `<input id="${id}" type="number" step="1" value="${v ?? ''}"${ph}>`;
      case 'date': return `<input id="${id}" type="date" value="${v ?? ''}">`;
      case 'datetime': return `<input id="${id}" type="datetime-local" value="${toLocalInput(v)}">`;
      case 'longtext': return `<textarea id="${id}"${ph}>${esc(v)}</textarea>`;
      default: return `<input id="${id}" type="text" value="${esc(v)}"${ph}>`;
    }
  }

  function formHtml(t, row) {
    const fs = S[t].fields, ng = fs.filter((f) => f.g).length;
    let out = fs[0]?.g ? '' : '<div class="grid">', gi = 0;
    for (const f of fs) {
      if (f.g) {
        out += gi ? '</div></details>' : (fs[0]?.g ? '' : '</div>');
        const filled = row && countFilled(t, fs, fs.indexOf(f));
        out += `<details class="grp"${ng <= 8 || gi === 0 ? ' open' : ''}><summary>${esc(f.g)}${filled ? ` <span class="muted">（已填 ${filled}）</span>` : ''}</summary><div class="grid">`;
        gi++; continue;
      }
      const wide = f.t === 'longtext' || f.t === 'multi' ? ' wide' : '';
      out += `<div class="fld${wide}"><label>${esc(f.l)}${f.req ? ' *' : ''} ${f.u ? `<span class="u">${esc(f.u)}</span>` : ''}</label>${inputFor(f, row?.[f.k])}${f.help ? `<div class="muted">${esc(f.help)}</div>` : ''}</div>`;
    }
    return out + (gi ? '</div></details>' : '</div>') + (ng > 8 ? '<p class="muted">点击分组标题可展开/收起；不填的项目留空即可。</p>' : '');
    function countFilled(_t, all, i) {
      let n = 0;
      for (let j = i + 1; j < all.length && !all[j].g; j++) { const v = row[all[j].k]; if (!all[j].computed && v != null && v !== '' && !(Array.isArray(v) && !v.length)) n++; }
      return n;
    }
  }

  function readForm(t, el, loose = false) {
    const o = {};
    for (const f of fields(t)) {
      if (f.computed) continue;
      const n = el.querySelector(`#f_${f.k}`);
      if (!n) continue;
      let v;
      if (f.t === 'multi') { v = [...n.querySelectorAll('input:checked')].map((x) => x.value); if (!v.length) v = null; }
      else {
        const s = n.value.trim();
        if (s === '') v = null;
        else if (f.t === 'num') v = Number(s);
        else if (f.t === 'int') v = parseInt(s, 10);
        else if (f.t === 'bool') v = s === '1';
        else if (f.t === 'datetime') v = new Date(s).toISOString();
        else v = s;
      }
      if (f.req && v == null && !loose) throw new Error(`请填写：${S[t].label} → ${f.l}`);
      o[f.k] = v;
    }
    return o;
  }

  function openModal(t, row, patientId, onDone) {
    const m = h(`<div class="modal"><div class="card"><div class="row"><h2 class="grow">${esc(S[t].label)}${row ? '（编辑）' : '（新增）'}</h2><button class="ghost" data-x>关闭</button></div>
      <div class="msgbox"></div>${formHtml(t, row)}
      <div class="row" style="margin-top:1rem"><button data-s>保存</button><button class="ghost" data-x>取消</button><span class="grow"></span>${row ? '<button class="danger" data-d>删除</button>' : ''}</div></div></div>`);
    document.body.appendChild(m);
    const close = () => m.remove();
    m.querySelectorAll('[data-x]').forEach((b) => (b.onclick = close));
    m.querySelector('[data-s]').onclick = async (e) => {
      e.target.disabled = true;
      try {
        const v = readForm(t, m);
        if (row) await q(sb.from(t).update(v).eq('id', row.id));
        else await q(sb.from(t).insert(t === 'patients' ? v : { ...v, patient_id: patientId }));
        close(); onDone();
      } catch (err) { flash(m, errText(err)); e.target.disabled = false; }
    };
    const d = m.querySelector('[data-d]');
    if (d) d.onclick = async () => {
      if (!confirm(t === 'patients' ? '删除该患者及其全部记录？此操作不可恢复。' : '确定删除这条记录？')) return;
      try { await q(sb.from(t).delete().eq('id', row.id)); close(); onDone(true); } catch (err) { flash(m, errText(err)); }
    };
  }

  function errText(e) {
    const s = e?.message || String(e);
    if (e?.code === '23505') return '记录重复：该患者已有相同时间点/POD 的记录，或研究编号已存在。';
    if (e?.code === '42501' || /row-level security/.test(s)) return '无权限：当前账号未授权。';
    return s;
  }

  // ---------- 患者列表 ----------
  async function pagePatients(main) {
    main.innerHTML = `<div class="card"><div class="row"><h2 class="grow">患者列表</h2><input id="kw" placeholder="搜索研究编号/诊断" style="max-width:240px"><button id="add">新增患者</button></div><div class="msgbox"></div><div id="tbl" class="muted">加载中…</div></div>`;
    const card = main.querySelector('.card');
    card.querySelector('#add').onclick = () => (location.hash = '#/new');
    try {
      const [pts, pgd] = await Promise.all([
        q(sb.from('patients').select('id,study_id,sex,age,diagnosis,tx_date,tx_type,intraop_support,discharge_date,death_date').order('tx_date', { ascending: false })),
        q(sb.from('pgd_assessments').select('patient_id,timepoint,grade_final')),
      ]);
      const g = {}; pgd.forEach((r) => ((g[r.patient_id] ||= {})[r.timepoint] = r.grade_final));
      const draw = () => {
        const kw = card.querySelector('#kw').value.trim().toLowerCase();
        const rows = pts.filter((p) => !kw || `${p.study_id} ${p.diagnosis ?? ''}`.toLowerCase().includes(kw));
        card.querySelector('#tbl').className = '';
        card.querySelector('#tbl').innerHTML = rows.length ? `<div style="overflow:auto"><table><thead><tr><th>研究编号</th><th>性别</th><th>年龄</th><th>诊断</th><th>手术日期</th><th>术式</th><th>术中支持</th>${TP.map((t) => `<th>PGD ${t}</th>`).join('')}<th>转归</th></tr></thead><tbody>
          ${rows.map((p) => `<tr class="click" data-id="${p.id}"><td><b>${esc(p.study_id)}</b></td><td>${esc(p.sex)}</td><td>${esc(p.age)}</td><td>${esc(p.diagnosis)}</td><td>${esc(p.tx_date)}</td><td>${esc(p.tx_type)}</td><td>${esc(p.intraop_support)}</td>${TP.map((t) => `<td>${gradeBadge(g[p.id]?.[t])}</td>`).join('')}<td>${p.death_date ? `死亡 ${esc(p.death_date)}` : p.discharge_date ? `出院 ${esc(p.discharge_date)}` : '在院'}</td></tr>`).join('')}
          </tbody></table></div><p class="muted">共 ${rows.length} 例</p>` : '<p class="muted">暂无患者。点击“新增患者”开始录入。</p>';
        card.querySelectorAll('tr[data-id]').forEach((tr) => (tr.onclick = () => (location.hash = `#/p/${tr.dataset.id}`)));
      };
      card.querySelector('#kw').oninput = draw;
      draw();
    } catch (e) { flash(card, errText(e)); card.querySelector('#tbl').textContent = ''; }
  }

  // ---------- 患者录入/详情：全部表单同页 ----------
  const secId = (t) => `sec_${t}`;
  const navHtml = () => `<div class="tabs sticky">${TAB_ORDER.map((t) => `<a href="javascript:void 0" data-go="${t}">${esc(S[t].label)}</a>`).join('')}<a href="javascript:void 0" data-all="1" class="xall">全部展开</a><a href="javascript:void 0" data-all="0" class="xall">全部收起</a></div>`;
  const bindNav = (root) => root.querySelectorAll('[data-go]').forEach((a) => (a.onclick = () => root.querySelector('#' + secId(a.dataset.go))?.scrollIntoView({ behavior: 'smooth', block: 'start' })),
    root.querySelectorAll('[data-all]').forEach((a) => (a.onclick = () => root.querySelectorAll('details.grp').forEach((d) => (d.open = a.dataset.all === '1')))));
  const PGD_NOTE = '<p class="muted">PGD 按 ISHLT 2016 自动分级：无浸润影=0级；鼻导管或 FiO₂&lt;30%=1级；P/F&gt;300=1级，200–300=2级，&lt;200=3级；因低氧使用 ECMO=3级；单纯循环支持 ECMO 不分级。可在“人工修正”中覆盖。FiO₂ 可填 % 或小数。</p>';

  function pageNew(main) {
    const blanks = (t) => (t === 'pgd_assessments' ? TP.map((tp) => ({ timepoint: tp })) : [null]);
    main.innerHTML = `<div class="card"><div class="row"><a href="#/patients">← 患者列表</a><h2 class="grow" style="margin:0">新增患者</h2><button data-save>保存全部</button></div>
      ${navHtml()}<div class="msgbox"></div>
      ${TAB_ORDER.map((t) => `<section id="${secId(t)}" class="sec"><h2>${esc(S[t].label)}${t === 'patients' ? ' <span class="muted">（研究编号、手术日期必填）</span>' : ''}</h2>
        ${blanks(t).map((r) => `<div class="sub" data-t="${t}">${r ? `<h3>${esc(r.timepoint)}</h3>` : ''}${formHtml(t, r)}</div>`).join('')}
        ${t === 'pgd_assessments' ? PGD_NOTE : ''}</section>`).join('')}
      <div class="row" style="margin-top:1rem"><button data-save>保存全部</button><span class="muted">没填的部分不会保存；以后可在患者详情页继续补充。</span></div></div>`;
    const card = main.querySelector('.card');
    bindNav(card);
    const btns = card.querySelectorAll('[data-save]');
    btns.forEach((b) => (b.onclick = async () => {
      btns.forEach((x) => (x.disabled = true));
      try {
        const pv = readForm('patients', card.querySelector('.sub[data-t="patients"]'));
        const jobs = [];
        for (const el of card.querySelectorAll('.sub[data-t]')) {
          const t = el.dataset.t;
          if (t === 'patients') continue;
          const loose = readForm(t, el, true);
          if (!Object.entries(loose).some(([k, v]) => v != null && !(t === 'pgd_assessments' && k === 'timepoint'))) continue;
          jobs.push([t, readForm(t, el)]);
        }
        const p = (await q(sb.from('patients').insert(pv).select('id')))[0];
        const failed = [];
        for (const [t, v] of jobs) { try { await q(sb.from(t).insert({ ...v, patient_id: p.id })); } catch (err) { failed.push(`${S[t].label}：${errText(err)}`); } }
        if (failed.length) alert('患者已保存，但以下部分未保存成功：\n' + failed.join('\n'));
        location.hash = `#/p/${p.id}`;
      } catch (err) { flash(card, errText(err)); btns.forEach((x) => (x.disabled = false)); card.scrollIntoView(); }
    }));
  }

  async function pagePatient(main, id, focus) {
    main.innerHTML = `<div class="card"><div class="msgbox"></div><div id="hd" class="muted">加载中…</div></div>`;
    const card = main.querySelector('.card');
    const kids = TAB_ORDER.filter((t) => t !== 'patients');
    let p, data;
    try {
      [p, ...data] = await Promise.all([q(sb.from('patients').select('*').eq('id', id)).then((r) => r[0]), ...kids.map((t) => q(sb.from(t).select('*').eq('patient_id', id).order('id')))]);
    } catch (e) { return flash(card, errText(e)); }
    if (!p) return flash(card, '未找到该患者');
    const rows = Object.fromEntries(kids.map((t, i) => [t, SORT[t] ? data[i].sort(SORT[t]) : data[i]]));
    const reload = (t) => pagePatient(main, id, t);
    const section = (t) => {
      const rs = rows[t];
      const cols = (LIST_COLS[t] || fields(t).filter((f) => f.t !== 'longtext').slice(0, 7).map((f) => f.k)).map((k) => fdef(t, k)).filter(Boolean);
      return `<section id="${secId(t)}" class="sec"><div class="row"><h2 class="grow">${esc(S[t].label)} <span class="muted">${rs.length} 条</span></h2><button class="ghost" data-add="${t}">新增${esc(S[t].label)}</button></div>
        ${rs.length ? `<div style="overflow:auto"><table><thead><tr>${cols.map((f) => `<th>${esc(f.l)}</th>`).join('')}</tr></thead><tbody>${rs.map((r, i) => `<tr class="click" data-t="${t}" data-i="${i}">${cols.map((f) => `<td>${fmt(f, r[f.k])}</td>`).join('')}</tr>`).join('')}</tbody></table></div><p class="muted">点击行查看/编辑全部内容</p>` : '<p class="muted">暂无记录</p>'}
        ${t === 'pgd_assessments' ? PGD_NOTE : ''}</section>`;
    };
    card.innerHTML = `<div class="row"><a href="#/patients">← 患者列表</a><h2 class="grow" style="margin:0">${esc(p.study_id)} <span class="muted">${esc(p.sex ?? '')} ${p.age ? p.age + '岁' : ''} ${esc(p.tx_type ?? '')} ${esc(p.tx_date ?? '')}</span></h2></div>
      ${navHtml()}<div class="msgbox"></div>
      <section id="${secId('patients')}" class="sec"><h2>${esc(S.patients.label)}</h2><div id="pform">${formHtml('patients', p)}</div>
        <div class="row" style="margin-top:1rem"><button id="sv">保存基本信息</button><span class="grow"></span><button class="danger" id="del">删除患者</button></div></section>
      ${kids.map(section).join('')}`;
    bindNav(card);
    card.querySelector('#sv').onclick = async () => {
      try { await q(sb.from('patients').update(readForm('patients', card.querySelector('#pform'))).eq('id', id)); flash(card, '已保存', 'ok'); card.scrollIntoView(); } catch (e) { flash(card, errText(e)); card.scrollIntoView(); }
    };
    card.querySelector('#del').onclick = async () => {
      if (!confirm('删除该患者及其全部记录？此操作不可恢复。')) return;
      try { await q(sb.from('patients').delete().eq('id', id)); location.hash = '#/patients'; } catch (e) { flash(card, errText(e)); }
    };
    card.querySelectorAll('[data-add]').forEach((b) => (b.onclick = () => openModal(b.dataset.add, null, id, () => reload(b.dataset.add))));
    card.querySelectorAll('tr[data-t]').forEach((tr) => (tr.onclick = () => openModal(tr.dataset.t, rows[tr.dataset.t][+tr.dataset.i], id, () => reload(tr.dataset.t))));
    if (focus && focus !== 'patients') card.querySelector('#' + secId(focus))?.scrollIntoView({ block: 'start' });
  }

  // ---------- 统计 ----------
  let chart;
  const median = (a) => { a = a.filter((x) => x != null).map(Number).sort((x, y) => x - y); if (!a.length) return null; const q = (p) => { const i = (a.length - 1) * p, lo = Math.floor(i); return a[lo] + (a[Math.ceil(i)] - a[lo]) * (i - lo); }; return { m: q(0.5), q1: q(0.25), q3: q(0.75), n: a.length }; };
  const medTxt = (r) => (r ? `${r.m.toFixed(1)} <span class="muted">(${r.q1.toFixed(1)}–${r.q3.toFixed(1)})</span>` : '—');

  async function pageStats(main) {
    main.innerHTML = `<div class="card"><h2>统计</h2><div class="msgbox"></div>
      <div class="row" id="flt">
        <label>手术年份 <input id="y1" type="number" style="width:6rem"> – <input id="y2" type="number" style="width:6rem"></label>
        <label>术式 <select id="tt" style="width:auto"><option value="">全部</option>${fdef('patients', 'tx_type').o.map((o) => `<option>${o}</option>`).join('')}</select></label>
        <label>术中支持 <select id="is" style="width:auto"><option value="">全部</option>${fdef('patients', 'intraop_support').o.map((o) => `<option>${o}</option>`).join('')}</select></label>
        <label>原发病 <select id="ig" style="width:auto"><option value="">全部</option>${fdef('patients', 'indication_group').o.map((o) => `<option>${o}</option>`).join('')}</select></label>
      </div></div><div id="out" class="muted">加载中…</div>`;
    const card = main.querySelector('.card');
    let pgd, oc;
    try { [pgd, oc] = await Promise.all([q(sb.from('v_pgd').select('*')), q(sb.from('v_patient_outcomes').select('*'))]); } catch (e) { return flash(card, errText(e)); }
    const draw = () => {
      const v = (s) => card.querySelector(s).value;
      const ok = (r) => (!v('#y1') || r.tx_year >= +v('#y1')) && (!v('#y2') || r.tx_year <= +v('#y2')) && (!v('#tt') || r.tx_type === v('#tt')) && (!v('#is') || r.intraop_support === v('#is'));
      const pts = oc.filter((r) => ok(r) && (!v('#ig') || r.indication_group === v('#ig')));
      const ids = new Set(pts.map((r) => r.patient_id));
      const pg = pgd.filter((r) => ids.has(r.patient_id));
      const rateRow = (label, grades) => {
        const g = grades.filter((x) => ['0', '1', '2', '3'].includes(String(x))).map(String);
        const c = (k) => g.filter((x) => x === k).length, n = g.length;
        return { label, n, c0: c('0'), c1: c('1'), c2: c('2'), c3: c('3'), any: pct(n - c('0'), n), g2: pct(c('2') + c('3'), n), g3: pct(c('3'), n), raw: [c('0'), c('1'), c('2'), c('3')] };
      };
      const rr = TP.map((t) => rateRow(t, pg.filter((r) => r.timepoint === t).map((r) => r.grade_final)));
      rr.push(rateRow('72h 内最高', pts.map((r) => r.pgd_max)));
      const today = new Date();
      const followed = (d) => pts.filter((r) => r.tx_date && (today - new Date(r.tx_date)) / 864e5 >= d);
      const yes = (arr, k) => arr.filter((r) => r[k]).length;
      const kp = (label, a, n) => `<div><b>${pct(a, n)}</b><span>${label}<br>${a}/${n}</span></div>`;
      const f30 = followed(30), f90 = followed(90);
      const out = main.querySelector('#out');
      out.className = '';
      out.innerHTML = `
        <div class="card"><h2>PGD 发生率（共 ${pts.length} 例患者）</h2>
          <div style="overflow:auto"><table><thead><tr><th>时间点</th><th>可分级例数</th><th>0级</th><th>1级</th><th>2级</th><th>3级</th><th>PGD(≥1级)</th><th>PGD≥2级</th><th>PGD 3级</th></tr></thead>
          <tbody>${rr.map((r) => `<tr><td><b>${r.label}</b></td><td>${r.n}</td><td>${r.c0}</td><td>${r.c1}</td><td>${r.c2}</td><td>${r.c3}</td><td>${r.any}</td><td>${r.g2}</td><td><b>${r.g3}</b></td></tr>`).join('')}</tbody></table></div>
          <div class="chartbox" style="margin-top:1rem"><canvas id="cv"></canvas></div></div>
        <div class="card"><h2>术后结局</h2><div class="kpi">
          ${kp('术后 ECMO', yes(pts, 'postop_ecmo'), pts.length)}
          ${kp('AKI（任一期）', pts.filter((r) => r.aki_max_stage >= 1).length, pts.length)}
          ${kp('AKI 2–3 期', pts.filter((r) => r.aki_max_stage >= 2).length, pts.length)}
          ${kp('CRRT', yes(pts, 'crrt'), pts.length)}
          ${kp('再插管', yes(pts, 'reintubation'), pts.length)}
          ${kp('气管切开', yes(pts, 'tracheostomy'), pts.length)}
          ${kp('急性排斥', yes(pts, 'acute_rejection'), pts.length)}
          ${kp('活动性出血/再开胸', yes(pts, 'reoperation_bleeding'), pts.length)}
          ${kp('30 天死亡（随访满30天）', yes(f30, 'death_30d'), f30.length)}
          ${kp('90 天死亡（随访满90天）', yes(f90, 'death_90d'), f90.length)}
          ${kp('院内死亡', yes(pts, 'in_hospital_death'), pts.length)}
          </div>
          <table style="margin-top:1rem;max-width:640px"><thead><tr><th>指标</th><th>中位数 (IQR)</th><th>例数</th></tr></thead><tbody>
          ${[['机械通气至首次拔管（小时）', 'mv_hours_to_first_extubation'], ['ICU 住院（天）', 'icu_los_days'], ['术后住院（天）', 'postop_los_days']].map(([l, k]) => { const r = median(pts.map((x) => x[k])); return `<tr><td>${l}</td><td>${medTxt(r)}</td><td>${r ? r.n : 0}</td></tr>`; }).join('')}
          </tbody></table></div>`;
      chart?.destroy();
      chart = new Chart(out.querySelector('#cv'), {
        type: 'bar',
        data: { labels: rr.map((r) => r.label), datasets: ['0级', '1级', '2级', '3级'].map((l, i) => ({ label: l, data: rr.map((r) => (r.n ? +(100 * r.raw[i] / r.n).toFixed(1) : 0)), backgroundColor: ['#9ae6b4', '#faf089', '#f6ad55', '#fc8181'][i] })) },
        options: { plugins: { title: { display: true, text: '各时间点 PGD 分级构成（%）' } }, scales: { x: { stacked: true }, y: { stacked: true, max: 100 } } },
      });
    };
    card.querySelectorAll('#flt input, #flt select').forEach((n) => (n.oninput = draw));
    draw();
  }

  // ---------- 导出 ----------
  function toCsv(rows) {
    if (!rows.length) return '';
    const ks = Object.keys(rows[0]);
    const cell = (v) => { v = v == null ? '' : Array.isArray(v) ? v.join(';') : String(v); return /[",\n]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v; };
    return [ks.join(','), ...rows.map((r) => ks.map((k) => cell(r[k])).join(','))].join('\n');
  }
  function download(name, text) {
    const a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob(['\ufeff' + text], { type: 'text/csv;charset=utf-8' }));
    a.download = name; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  }
  function pageExport(main) {
    const list = [...TAB_ORDER.map((t) => [t, S[t].label]), ['v_patient_outcomes', '患者结局汇总'], ['v_pgd', 'PGD 汇总']];
    main.innerHTML = `<div class="card"><h2>导出 CSV（可用 Excel/SPSS 打开）</h2><div class="msgbox"></div>
      <div class="row">${list.map(([t, l]) => `<button class="ghost" data-t="${t}">${esc(l)}</button>`).join('')}</div>
      <p class="muted">子表含 patient_id，可与“患者基本信息”的 id 关联。</p></div>`;
    const card = main.querySelector('.card');
    card.querySelectorAll('[data-t]').forEach((b) => (b.onclick = async () => {
      try {
        const t = b.dataset.t; const rows = await q(sb.from(t).select('*').limit(100000));
        if (!rows.length) return flash(card, '该表暂无数据', 'ok');
        download(`${t}_${new Date().toISOString().slice(0, 10)}.csv`, toCsv(rows));
      } catch (e) { flash(card, errText(e)); }
    }));
  }

  // ---------- 路由 ----------
  async function route() {
    document.querySelectorAll('.modal').forEach((m) => m.remove());
    if (!user) return renderLogin();
    const parts = location.hash.replace(/^#\/?/, '').split('/');
    const page = parts[0] || 'patients';
    const main = renderShell(page === 'p' || page === 'new' ? 'patients' : page);
    if (page === 'p') return pagePatient(main, parts[1], parts[2]);
    if (page === 'new') return pageNew(main);
    if (page === 'stats') return pageStats(main);
    if (page === 'export') return pageExport(main);
    return pagePatients(main);
  }

  async function checkMember() {
    const { data, error } = await sb.rpc('ltx_is_member');
    return !error && data === true;
  }

  async function onAuth(ev, session) {
    if (ev === 'PASSWORD_RECOVERY') {
      const pw = prompt('请输入新密码（至少 8 位）');
      if (pw) { const { error } = await sb.auth.updateUser({ password: pw }); alert(error ? error.message : '密码已更新'); }
    }
    const u = session?.user || null;
    if (booted && u?.id === user?.id) return;
    booted = true;
    if (u && !(await checkMember())) { user = null; await sb.auth.signOut(); return renderLogin(`账号 ${u.email} 尚未授权，请联系管理员。`); }
    user = u; route();
  }
  // supabase-js 回调内不能直接 await 其他请求（会死锁），延后执行
  sb.auth.onAuthStateChange((ev, session) => { setTimeout(() => onAuth(ev, session), 0); });
  window.addEventListener('hashchange', route);
})();
