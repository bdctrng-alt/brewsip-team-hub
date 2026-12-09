-- BREWSIP ĐỢT 1 — RÀ SOÁT QUYỀN service_role. PART A: CHỈ ĐỌC.
-- File này chỉ chứa SELECT trên catalog; không có REVOKE/GRANT/ALTER/CREATE/DROP/UPDATE/DELETE.
-- Chạy trên Staging sau Migration -> Bootstrap -> Guard -> Tests; lưu output làm bằng chứng:
--   psql "$SUPABASE_DB_URL" -v ON_ERROR_STOP=1 -f phase-1-service-role-privileges.sql > service-role-part-a.log
-- Đề xuất thay đổi quyền (Part B) nằm ở phase-1-service-role-privileges-part-b.draft.md,
-- trạng thái NOT APPROVED — DO NOT RUN.
\set ON_ERROR_STOP on
BEGIN READ ONLY;

-- A0. Phiên bản và thuộc tính role.
SELECT current_setting('server_version_num')::int AS server_version_num;
SELECT rolname, rolbypassrls, rolsuper, rolinherit, rolcanlogin
FROM pg_catalog.pg_roles WHERE rolname IN ('service_role','authenticated','anon','postgres');

-- A1. Quyền thực tế cấp bảng/view (MAINTAIN chỉ khi PG >= 17).
SELECT n.nspname, c.relname, c.relkind, p.priv,
       has_table_privilege('service_role', c.oid, p.priv) AS granted
FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']
  || CASE WHEN current_setting('server_version_num')::int >= 170000
          THEN ARRAY['MAINTAIN'] ELSE ARRAY[]::text[] END) p(priv)
WHERE n.nspname IN ('public','private') AND c.relkind IN ('r','v','m','p','f')
ORDER BY 1,2,4;

-- A1b. ACL thô cấp bảng (grant trực tiếp, kể cả grant option).
SELECT n.nspname, c.relname, a.grantor::regrole, a.grantee, a.privilege_type, a.is_grantable
FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace,
LATERAL (SELECT x.grantor, CASE WHEN x.grantee=0 THEN 'PUBLIC' ELSE x.grantee::regrole::text END grantee,
         x.privilege_type, x.is_grantable FROM aclexplode(c.relacl) x) a
WHERE n.nspname IN ('public','private') AND c.relkind IN ('r','v','m','p','f','S')
  AND a.grantee IN ('service_role','PUBLIC')
ORDER BY 1,2,5;

-- A2. ACL cấp cột của service_role (ngoài ACL cấp bảng).
SELECT n.nspname, c.relname, att.attname, x.privilege_type, x.is_grantable
FROM pg_catalog.pg_attribute att
JOIN pg_catalog.pg_class c ON c.oid=att.attrelid
JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace,
LATERAL aclexplode(att.attacl) x
WHERE n.nspname IN ('public','private') AND att.attnum > 0 AND NOT att.attisdropped
  AND att.attacl IS NOT NULL AND x.grantee = 'service_role'::regrole
ORDER BY 1,2,3,4;

-- A3. Sequence.
SELECT n.nspname, c.relname, p.priv, has_sequence_privilege('service_role', c.oid, p.priv) AS granted
FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
CROSS JOIN unnest(ARRAY['USAGE','SELECT','UPDATE']) p(priv)
WHERE n.nspname IN ('public','private') AND c.relkind='S'
ORDER BY 1,2,3;

-- A4. Function (7 helper private, guard, RPC) và ACL thô.
SELECT p.oid::regprocedure AS fn, p.prosecdef, p.proowner::regrole AS owner, p.proconfig,
       has_function_privilege('service_role', p.oid, 'EXECUTE') AS service_role_exec,
       p.proacl
FROM pg_catalog.pg_proc p
WHERE p.pronamespace IN ('public'::regnamespace,'private'::regnamespace)
ORDER BY 1;

-- A5. Schema: USAGE và CREATE của service_role, authenticated, anon trên public/private.
SELECT s.nspname, r.rolname,
       has_schema_privilege(r.rolname, s.nspname, 'USAGE')  AS usage,
       has_schema_privilege(r.rolname, s.nspname, 'CREATE') AS "create"
FROM pg_catalog.pg_namespace s
CROSS JOIN (SELECT rolname FROM pg_catalog.pg_roles
            WHERE rolname IN ('service_role','authenticated','anon')) r
WHERE s.nspname IN ('public','private')
ORDER BY 1,2;

-- A6. Default privileges của mọi role tạo object (không chỉ postgres).
SELECT d.defaclrole::regrole AS creator,
       coalesce(d.defaclnamespace::regnamespace::text,'global') AS schema,
       d.defaclobjtype,
       CASE WHEN x.grantee = 0 THEN 'PUBLIC' ELSE x.grantee::regrole::text END AS grantee,
       x.privilege_type, x.is_grantable
FROM pg_catalog.pg_default_acl d, LATERAL aclexplode(d.defaclacl) x
-- Không lọc grantee 0: quyền cấp cho PUBLIC phải hiện trong báo cáo.
ORDER BY 1,2,3,4,5;

COMMIT;
