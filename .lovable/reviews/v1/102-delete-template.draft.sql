-- 102: "Xóa mẫu" for a checklist template that is not in use (Owner 2026-12-29: "Xóa kiểu gì").
-- The template only leaves the list "Mẫu checklist": its row, its old versions and every past day stay, so nothing in reports or KPI changes.
-- Run before the app. Bring one back: UPDATE … SET deleted_at = NULL. Rollback: 102-delete-template.rollback.draft.sql
BEGIN;
ALTER TABLE public.checklist_templates ADD COLUMN deleted_at timestamptz,
  ADD CONSTRAINT checklist_templates_deleted_off CHECK (deleted_at IS NULL OR NOT is_active);
NOTIFY pgrst, 'reload schema';
COMMIT;
