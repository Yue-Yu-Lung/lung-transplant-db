# 肺移植患者信息数据库

肺移植术后病程数据的云端数据库（Supabase）+ 网页录入/统计界面（GitHub Pages）。字段依据《肺移植术后标准化病程记录（整合版后-V1）》。

## 结构
- `web/js/schema.js`：数据字典（表单与建表共用）
- `scripts/gen_sql.js`：由数据字典生成 `supabase/schema.sql`（`node scripts/gen_sql.js > supabase/schema.sql`）
- `supabase/00_functions.sql`：授权名单、P/F 与 PGD 自动分级函数
- `supabase/90_views.sql`：PGD 发生率与术后结局统计视图
- `web/`：静态网页（登录、患者、PGD、每日病程、各类事件、统计、CSV 导出）

## PGD 自动分级（ISHLT 2016）
时间点 T0（末次再灌注后 6h 内）/T24/T48/T72。无浸润影=0；鼻导管或 FiO₂<30%=1；P/F>300=1，200–300=2，<200=3；因低氧使用 ECMO=3；单纯循环支持 ECMO 不分级。可人工修正。

## 隐私
库内只存研究编号，不存姓名、住院号。所有表启用 RLS，仅 `app_users` 中的邮箱可读写。
