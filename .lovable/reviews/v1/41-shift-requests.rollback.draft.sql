-- Rollback of 41 (xin nghỉ / đổi ca). Shifts already moved or marked "Nghỉ có phép" by approved requests stay as they are.
DROP FUNCTION IF EXISTS public.brewsip_shift_requests(uuid);
DROP FUNCTION IF EXISTS public.brewsip_shift_request_decide(uuid, boolean, text);
DROP FUNCTION IF EXISTS public.brewsip_shift_request_cancel(uuid);
DROP FUNCTION IF EXISTS public.brewsip_shift_request_answer(uuid, boolean);
DROP FUNCTION IF EXISTS public.brewsip_shift_request_create(uuid, text, uuid, text, uuid);
DROP FUNCTION IF EXISTS private.v1_req_check(public.schedule_assignments, text);
DROP FUNCTION IF EXISTS private.v1_req_busy(uuid);
DROP FUNCTION IF EXISTS private.v1_req_free(uuid, date, time, time, uuid);
DROP FUNCTION IF EXISTS private.v1_req_json(public.shift_requests);
DROP FUNCTION IF EXISTS private.v1_req_lead();
DROP TABLE IF EXISTS public.shift_requests;
