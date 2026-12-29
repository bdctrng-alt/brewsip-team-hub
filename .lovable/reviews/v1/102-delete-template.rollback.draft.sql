-- Undoes 102: deleted templates show in the list again, still switched off. Put back the app from before 102 first.
BEGIN;
ALTER TABLE public.checklist_templates DROP CONSTRAINT checklist_templates_deleted_off, DROP COLUMN deleted_at;
NOTIFY pgrst, 'reload schema';
COMMIT;
