-- BREWSIP ĐỢT 1 — ARCHIVE TRƯỚC ROLLBACK. BẢN NHÁP, CHƯA CHẠY Ở ĐÂU CẢ.
-- Chạy bằng postgres SAU migration Đợt 1 và NGAY TRƯỚC rollback, trong maintenance window.
-- Không xóa, không sửa dữ liệu nghiệp vụ. Chỉ tạo bản sao bền vững (bảng thường,
-- không TEMP) trong schema private, kèm manifest số dòng + hash để rollback đối chiếu.
-- Archive trong cùng database KHÔNG thay thế backup độc lập (pg_dump/PITR) và
-- KHÔNG chứa file Storage: ảnh bằng chứng phải được sao lưu riêng (xem review mục 15).
BEGIN;
SET LOCAL search_path = public;
DO $$ BEGIN
  IF session_user <> 'postgres' THEN RAISE EXCEPTION 'Chỉ postgres được chạy archive'; END IF;
  IF to_regclass('public.employee_compensation') IS NULL THEN
    RAISE EXCEPTION 'Chưa có Đợt 1; không cần archive rollback'; END IF;
  IF to_regclass('private.phase1_archive_manifest') IS NOT NULL THEN
    RAISE EXCEPTION 'Archive đã tồn tại; DB admin xem xét trước, không ghi đè'; END IF;
END $$;
LOCK TABLE public.stores, public.profiles, public.user_roles, public.user_store_access,
  public.employees, public.employee_compensation, public.violation_rules,
  public.violation_records, public.audit_logs IN SHARE MODE;

CREATE TABLE private.phase1_archive_manifest (
  source_table text PRIMARY KEY, archive_table text NOT NULL UNIQUE,
  row_count bigint NOT NULL, row_hash text NOT NULL,
  archived_at timestamptz NOT NULL DEFAULT now(),
  archived_by name NOT NULL DEFAULT session_user,
  verified boolean NOT NULL DEFAULT false
);
DO $$ DECLARE t text; a text; n bigint; h text; n2 bigint; h2 text; BEGIN
  FOREACH t IN ARRAY ARRAY['stores','profiles','user_roles','user_store_access','employees',
    'employee_compensation','violation_rules','violation_records','audit_logs'] LOOP
    a := 'phase1_archive_' || t;
    EXECUTE format('CREATE TABLE private.%I AS TABLE public.%I', a, t);
    EXECUTE format('SELECT count(*), md5(coalesce(string_agg(to_jsonb(x)::text, %L ORDER BY to_jsonb(x)::text), %L)) FROM public.%I x', '|', '', t) INTO n, h;
    EXECUTE format('SELECT count(*), md5(coalesce(string_agg(to_jsonb(x)::text, %L ORDER BY to_jsonb(x)::text), %L)) FROM private.%I x', '|', '', a) INTO n2, h2;
    IF n <> n2 OR h <> h2 THEN RAISE EXCEPTION 'Archive % không khớp nguồn', t; END IF;
    INSERT INTO private.phase1_archive_manifest(source_table, archive_table, row_count, row_hash, verified)
    VALUES ('public.'||t, 'private.'||a, n, h, true);
  END LOOP;
END $$;
-- Metadata Storage (đường dẫn file bằng chứng). Chỉ metadata, không phải nội dung file.
DO $$ BEGIN
  IF to_regclass('storage.objects') IS NOT NULL THEN
    CREATE TABLE private.phase1_archive_storage_objects AS
      SELECT id, bucket_id, name, owner, created_at, updated_at, metadata FROM storage.objects;
  END IF;
END $$;
REVOKE ALL ON ALL TABLES IN SCHEMA private FROM PUBLIC, anon, authenticated, service_role;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_class c WHERE c.relnamespace='private'::regnamespace
    AND c.relname LIKE 'phase1_archive%' AND (has_table_privilege('anon',c.oid,'SELECT')
      OR has_table_privilege('authenticated',c.oid,'SELECT') OR has_table_privilege('service_role',c.oid,'SELECT')))
  THEN RAISE EXCEPTION 'Archive còn quyền cho client'; END IF;
  IF (SELECT count(*) FROM private.phase1_archive_manifest WHERE verified) <> 9 THEN
    RAISE EXCEPTION 'Manifest phải có đủ 9 bảng verified'; END IF;
END $$;
COMMIT;
-- Sau COMMIT: không ghi dữ liệu nghiệp vụ nữa cho tới khi rollback chạy; nếu có ghi,
-- rollback sẽ dừng fail-closed. Khi đó đổi tên archive cũ (không xóa) rồi archive lại.
