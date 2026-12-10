-- V1 DRAFT 11a — VAI TRÒ OPERATING PARTNER. Order: … → 10 → 11a → 11b. Staging first.
-- A new enum value cannot be used in the transaction that adds it, so 11a runs on its own.
ALTER TYPE public.app_role ADD VALUE IF NOT EXISTS 'operating_partner' AFTER 'partner';
ALTER TABLE public.user_store_access ADD COLUMN IF NOT EXISTS can_approve boolean NOT NULL DEFAULT false;
