-- ROLLBACK for V1 DRAFT 17. Removes only what 17 added (kiosk links, check-in records and their
-- correction history are lost: take a backup first) and puts the schedule contract back to 16.
BEGIN;
DROP FUNCTION IF EXISTS public.brewsip_kiosk_create(uuid,text), public.brewsip_kiosk_list(), public.brewsip_kiosk_revoke(uuid),
  public.brewsip_kiosk_code(text), public.brewsip_attendance_scan(text), public.brewsip_attendance_punch(text,text),
  public.brewsip_attendance_day(uuid,date), public.brewsip_attendance_fix(uuid,uuid,uuid,uuid,date,timestamptz,timestamptz,text),
  public.brewsip_my_attendance(date,date);
DROP FUNCTION IF EXISTS private.v1_att_json(public.attendance_records), private.v1_att_late(public.attendance_records),
  private.v1_att_minutes(public.attendance_records);
DROP TABLE IF EXISTS public.attendance_corrections, public.attendance_records, public.kiosk_devices;
DROP FUNCTION IF EXISTS private.v1_qr_check(text), private.v1_qr_sig(bytea,uuid,bigint), private.v1_qr_window(timestamptz),
  private.v1_vn_ts(date,time), private.v1_now_vn(), private.v1_no_change();
CREATE OR REPLACE FUNCTION public.brewsip_schedule_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 16 $$;
COMMIT;
