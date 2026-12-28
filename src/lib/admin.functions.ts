import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import {
  accountStatusInput,
  invitationAction,
  inviteInput,
  linkInput,
  ownerInput,
  scopeInput,
  stockKeeperInput,
  storeInput,
  storeRoleInput,
} from "./admin";

export const getAdmin = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ q: z.string().max(200).optional() }))
  .handler(async ({ data }) => (await import("./admin.server")).readAdmin(data));
export const saveStore = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(storeInput)
  .handler(async ({ data }) => (await import("./admin.server")).writeStore(data));
export const inviteAccount = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(inviteInput)
  .handler(async ({ data }) => (await import("./admin.server")).invite(data));
export const resendInvitation = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(invitationAction)
  .handler(async ({ data }) => (await import("./admin.server")).resend(data));
export const cancelInvitation = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(invitationAction)
  .handler(async ({ data }) => (await import("./admin.server")).cancelInvitation(data));
export const linkExistingAccount = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(linkInput)
  .handler(async ({ data }) => (await import("./admin.server")).linkAccount(data));
export const setAccountActive = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(accountStatusInput)
  .handler(async ({ data }) => (await import("./admin.server")).setAccountStatus(data));
export const setStoreRole = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(storeRoleInput)
  .handler(async ({ data }) => (await import("./admin.server")).setStoreRole(data));
export const setStockAccess = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(stockKeeperInput)
  .handler(async ({ data }) => (await import("./admin.server")).setStockKeeper(data));
export const setOwnerRole = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(ownerInput)
  .handler(async ({ data }) => (await import("./admin.server")).setOwner(data));
export const getAdminAudit = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(
    z.object({
      q: z.string().max(200).optional(),
      table: z.string().max(80).optional(),
      page: z.number().int().positive().optional(),
    }),
  )
  .handler(async ({ data }) => (await import("./admin.server")).readAudit(data));
export const getAuditChanges = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid() }))
  .handler(async ({ data }) => (await import("./admin.server")).readAuditChanges(data.id));
export const getStoreScope = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ store_id: z.uuid() }))
  .handler(async ({ data }) => (await import("./admin.server")).readStoreScope(data));
export const setMaterialStore = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(scopeInput)
  .handler(async ({ data }) => (await import("./admin.server")).writeStoreScope(data));
export const getPeopleNames = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ ids: z.array(z.uuid()).max(200) }))
  .handler(async ({ data }) => (await import("./admin.server")).readPeopleNames(data.ids));
