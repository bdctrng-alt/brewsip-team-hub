# Brewsip — FINAL SECURITY REVIEW & FIX ĐỢT 1

**Trạng thái: REVIEW ONLY — chưa triển khai, chưa chạy SQL trên Supabase.**

**Kết luận: READY FOR STAGING. Chưa phải READY FOR PRODUCTION REVIEW.**

Phạm vi lần này chỉ gồm:

- `.lovable/reviews/phase-1-security-migration.sql`
- `.lovable/reviews/phase-1-security-rollback.sql`
- `.lovable/reviews/phase-1-security-review.md`

Không sửa frontend, backend, generated types, hai migration lịch sử hoặc cấu hình Supabase. Không tạo Owner, không suy luận mapping role, không tạo nhân sự/dữ liệu giả. Không thực thi SQL, không truy vấn hoặc thay đổi database Supabase trong lần rà soát này. Các bằng chứng hiện trạng được lấy từ hai migration repository và kết quả audit metadata đã ghi ở các lần trước; không coi đó là kiểm thử schema mới.

## Ma trận quyền giữ nguyên trong bản nháp

| Người dùng active | Đọc lương | Thêm/sửa lương | Xóa lương qua authenticated |
|---|---|---|---|
| Owner global | Toàn bộ | Toàn bộ | Không |
| Manager có `can_view_compensation=true` | Chỉ nhân sự đúng cửa hàng được gán | Không | Không |
| Manager không có cờ | Không | Không | Không |
| Partner / Shift Leader / Staff | Không, kể cả lương bản thân | Không | Không |
| Tài khoản bị khóa / chưa đăng nhập | Không | Không | Không |

Owner đọc/ghi lương qua `private.is_owner()`. Manager chỉ đọc qua `private.can_view_compensation(employee_id)`, đồng thời phải active, có role `manager` đúng `employees.store_id` và cờ được Owner cấp. Grant INSERT/UPDATE cho role `authenticated` không trao quyền nghiệp vụ vì RLS `comp_insert`/`comp_update` chỉ chấp nhận Owner. Không có policy DELETE lương và `authenticated` không có grant DELETE.

Shift Leader không đọc trực tiếp hồ sơ đồng nghiệp. RPC `public.list_store_employees(uuid)` chỉ trả `id`, `employee_code`, `full_name`, `position`, `status`, `store_id`, đồng thời kiểm tra uid và role của đúng cửa hàng. Staff chỉ đọc hồ sơ/biên bản của mình theo policy hiện có.

---

# 1. Những lỗi đã sửa

## 1.1. ACL đầy đủ của `employee_compensation`, gồm MAINTAIN theo phiên bản

Bản nháp giữ `REVOKE ALL PRIVILEGES` khỏi PUBLIC/anon/authenticated trước khi cấp quyền tối thiểu:

- `authenticated`: SELECT, INSERT, UPDATE; RLS quyết định tiếp Owner/Manager.
- `service_role`: ALL; đây là đường backend đặc quyền, không phải quyền Owner của người dùng.
- `anon` và PUBLIC: không có quyền bảng.
- Không có grant option, role nhận quyền ngoài thiết kế hoặc ACL cấp cột.

Hậu kiểm giờ kiểm tra từng quyền thay vì phụ thuộc một phép kiểm tra danh sách. `MAINTAIN` chỉ được gọi khi `server_version_num >= 170000`, vì quyền này xuất hiện từ PostgreSQL 17; trên phiên bản hỗ trợ, anon/authenticated phải không có MAINTAIN còn owner/service_role phải có đủ quyền ALL tương ứng. ACL được kiểm thêm bằng `aclexplode` để phát hiện PUBLIC, grant option và grantee lạ.

Điều này ngăn default privileges đã phát hiện trước đó (`Dxtm`, gồm TRUNCATE/REFERENCES/TRIGGER/MAINTAIN trên phiên bản hỗ trợ) vô tình áp dụng cho bảng lương mới.

## 1.2. Preflight database drift trước migration

Migration không còn chỉ so sánh tên policy.

### Policy

Baseline tạm gồm đúng 19 policy đã audit từ hai migration lịch sử. Preflight đối chiếu:

- bảng và tên policy;
- `PERMISSIVE` và command;
- `roles = {authenticated}`;
- toàn bộ `USING` và `WITH CHECK`.

Biểu thức được chuẩn hóa khoảng trắng trước khi so sánh. Thiếu, thừa hoặc khác một biểu thức/quyền đều dừng transaction trước khi snapshot/chuyển dữ liệu. Không có nhánh bỏ qua drift.

### Function

Baseline gồm đúng 8 hàm public đã audit:

- `set_updated_at`
- `has_role`
- `has_store_access`
- `has_store_role`
- `guard_profile`
- `guard_violation_record`
- `handle_new_user`
- `write_audit_log`

`md5(prosrc)` được tính offline từ migration lịch sử. Hash của `handle_new_user` là `d3e5d78820104ec7b2749592ce72d8be`, khớp bằng chứng audit trước. Preflight còn kiểm tra ACL, owner `postgres`, function kind, SECURITY DEFINER, volatility và `search_path=public`.

Full `pg_get_functiondef`, identity arguments, OID và ACL được lưu trong snapshot để rollback đối chiếu khôi phục. Preflight Auth vẫn kiểm tra trigger `on_auth_user_created` và hash thân hàm; không ghi đè một luồng Auth khác bản đã audit.

**Lưu ý fail-closed:** khác biệt canonical text/ACL do môi trường cũng làm migration dừng. Không được xóa kiểm tra chỉ để vượt lỗi; phải rà soát drift và duyệt baseline mới nếu thực sự cần.

## 1.3. Snapshot trước/sau có cùng phạm vi object đã audit

Snapshot gốc không còn lấy mọi hàm trong schema public. Nó lấy đúng 8 hàm baseline ở mục 1.2.

Migration tạo thêm snapshot sau khi mọi thay đổi và ACL cuối đã hoàn tất:

| Snapshot | Số object bắt buộc |
|---|---:|
| Function gốc | 8 |
| Policy gốc | 19 |
| Trigger gốc trên 8 bảng public + `auth.users` | 12 |
| ACL/RLS bảng gốc | 8 |
| Function sau migration | 18 |
| Policy sau migration | 21 |
| Trigger sau migration trên 9 bảng public + `auth.users` | 24 |
| ACL/RLS bảng sau migration | 9 |

18 hàm sau migration gồm 5 hàm public đã sửa, 1 RPC tối thiểu và 12 helper private. 21 policy gồm 18 policy trên 8 bảng cũ và 3 policy lương; `emp_delete` không được tạo lại. 24 trigger gồm 12 trigger gốc, 9 trigger Đợt 1 trên bảng cũ (7 `trg_phase1_active_writer` + `trg_phase1_employee_identity` + `trg_phase1_store_permission`) và 3 trigger trên `employee_compensation` (`trg_audit_employee_compensation`, `trg_comp_updated`, `trg_phase1_active_writer`).

OID được lưu để phát hiện drop/recreate cùng tên. Definition, body hash, identity arguments, ACL, owner và config được lưu để phát hiện sửa tại chỗ. Mọi bảng snapshot private đều bị revoke quyền từ PUBLIC/anon/authenticated/service_role sau khi tạo xong toàn bộ snapshot.

## 1.4. Preflight rollback phát hiện thay đổi sau migration

Rollback dừng trước archive và trước mọi DDL/DML nếu thiếu snapshot hoặc archive đã tồn tại. Nó đối chiếu trạng thái hiện tại với post-snapshot:

- **Function:** OID, full definition, body hash, identity arguments, ACL, owner, definer, config và số object trong scope.
- **Policy:** so sánh hai chiều toàn bộ row `pg_policies`, gồm roles, command, permissive, USING và WITH CHECK.
- **Trigger:** OID, definition, tên, schema/bảng (tên + OID), function OID, `tgenabled`, `tgtype`, số/giá trị tham số, cột, constraint/deferrable, có điều kiện WHEN, và số trigger trong scope, gồm trigger Auth.
- **ACL cột:** snapshot `pg_attribute.attacl` trước (8 bảng) và sau (9 bảng), so hai chiều; drift làm rollback dừng, không tự khôi phục.
- **Owner bảng:** `relowner` trong snapshot ACL/RLS trước và sau.
- **ACL/RLS:** OID bảng, `relacl`, `relrowsecurity`, `relforcerowsecurity` và số bảng trong scope.
- **Quyền nghiệp vụ:** mapping user/store/role/cờ và Owner phải khớp snapshot đã duyệt.

Thêm, xóa, sửa hoặc drop/recreate object đều làm rollback dừng. Rollback không âm thầm gộp role nhiều cửa hàng thành global role và không ghi đè thay đổi quyền sau Đợt 1.

## 1.5. Xử lý nhất quán xóa nhân viên có lịch sử

Migration xóa policy cũ `emp_delete` và **không tạo lại policy DELETE** cho `employees`. `trg_phase1_employee_identity` được mở rộng sang DELETE và chặn mọi DELETE có `auth.uid()`, kể cả Owner/Manager, với hướng dẫn dùng `status='resigned'`.

Kết quả thiết kế: hồ sơ nhân sự, `employee_compensation`, biên bản và audit được giữ khi người dùng nghỉ việc. FK `employee_compensation.employee_id → employees.id ON DELETE RESTRICT` vẫn là lớp bảo vệ bổ sung cho thao tác đặc quyền. FK biên bản nhân sự hiện hữu cũng tiếp tục RESTRICT.

Service-role/DB admin vẫn là ngoại lệ đặc quyền; trigger cho DELETE không uid trả OLD và FK quyết định tiếp. Đây không phải cơ chế cấm admin bảo trì, nên quy trình vận hành phải ưu tiên `resigned` và kiểm soát service key.

Rollback khôi phục `emp_delete` gốc vì mục tiêu là khôi phục trạng thái trước Đợt 1; điều này đồng thời tái lập rủi ro cũ và được nêu ở phần rủi ro.

## 1.6. Giữ nguyên bảo vệ Auth lifecycle

Không nới `private.is_auth_lifecycle` hoặc `private.assert_active_writer`:

- uid NULL và `session_user='supabase_auth_admin'` chỉ được các thao tác vòng đời đã liệt kê;
- INSERT/DELETE profiles, DELETE user_roles/user_store_access dây chuyền;
- UPDATE employees qua Auth chỉ được gỡ `user_id`, không đổi trường khác;
- client authenticated không có EXECUTE hai guard nội bộ;
- có uid vẫn phải active; không coi uid NULL tự động là admin;
- service_role và session DB admin trực tiếp vẫn là đường đặc quyền đã ghi rõ.

Không tạo Owner hoặc suy luận mapping. Mapping tạm vẫn phải khớp từng `user_id + store_id`, role global không phải Owner chỉ bị xóa sau khi mapping đã đối chiếu.

## 1.7. Đối chiếu object migration ↔ rollback

| Object migration | Thay đổi | Đường rollback / quyết định giữ lại |
|---|---|---|
| Schema `private`, snapshot gốc/post, mapping snapshot | Tạo mới | Giữ để truy vết; không giả vờ khôi phục trạng thái “chưa từng có schema”; revoke client/service_role |
| Default privileges function trong `private` | Revoke EXECUTE PUBLIC mặc định | Giữ cấu hình an toàn cho snapshot/schema còn lại |
| `employee_compensation` + 3 trigger + 3 policy | Tạo bảng lương, audit, timestamp, RLS | Archive toàn bộ dữ liệu, khôi phục hai cột lương, drop bảng; ba trigger mất cùng bảng |
| `employees.base_salary/hourly_rate` | Drop sau khi đối chiếu | Thêm lại; giá trị compensation hiện tại ưu tiên, snapshot gốc fallback |
| `user_store_access.role/can_view_compensation`, 2 CHECK, index | Thêm role theo store và cờ | Archive quyền, drop cột/CHECK/index sau khi preflight mapping |
| Role global không phải Owner + CHECK owner-only | Xóa role cũ sau mapping; thêm CHECK | Xóa CHECK và insert lại đúng các dòng từ snapshot |
| 3 helper public cũ | Drop | Tạo lại bằng full definition và ACL từ snapshot |
| 5 hàm public hiện hữu | Thay body hoặc search_path/ACL | `CREATE OR REPLACE` bằng definition gốc và phục hồi ACL |
| 19 policy gốc | Drop; tạo 21 policy mới | Drop toàn bộ policy mới trong scope, tái tạo đúng 19 policy gốc |
| 12 helper private + RPC tối thiểu | Tạo mới | Drop sau khi policy/function gốc không còn phụ thuộc |
| 9 trigger Đợt 1 trên bảng cũ | Tạo mới | Drop tường minh |
| Trigger gốc và `on_auth_user_created` | Không drop | Snapshot trước/post và hậu kiểm OID/definition/function OID |
| `audit_logs` | Giữ và bổ sung audit lương | Không xóa lịch sử; archive/snapshot không thay thế backup |

Mọi bước rollback nằm trong một transaction. Lỗi giữa chừng hoàn tác cả archive và thay đổi, nên có thể sửa nguyên nhân rồi chạy lại. Sau COMMIT, archive tồn tại khiến lần chạy rollback thứ hai dừng an toàn.

---

# 2. Những gì đã kiểm tra tĩnh

1. Đã đọc đầy đủ ba file Đợt 1 và hai migration lịch sử:
   - `20261208111537_39151305-3a5e-41c4-9446-228ba1c6d61b.sql`
   - `20261208111646_1c6b6b13-4416-4937-87c6-477d0e803e04.sql`
2. Đã tính hash hàm offline từ migration lịch sử; không truy vấn Supabase để lấy hash mới.
3. Parser PostgreSQL cục bộ (`pglast`):
   - migration: **143 câu lệnh hợp lệ**;
   - rollback: **45 câu lệnh hợp lệ**.
4. Parser thân hàm/khối lệnh:
   - migration: **18 khối PL/pgSQL** và **9 thân hàm LANGUAGE sql** hợp lệ;
   - rollback: **13 khối PL/pgSQL** hợp lệ.
5. Kiểm tra tĩnh object count:
   - 19 dòng baseline policy và 8 dòng baseline function;
   - 19 `DROP POLICY` cũ, 21 `CREATE POLICY` mới;
   - không có `CREATE POLICY emp_delete` mới;
   - 12 helper private được tạo và 12 helper private có lệnh drop trong rollback;
   - snapshot function/trigger/table ACL có bản trước và sau tương ứng.
6. Đã rà ma trận lương: Manager có cờ chỉ nằm trong `comp_select`; `comp_insert` và `comp_update` đều dùng `private.is_owner()`. Không có compensation DELETE cho authenticated.
7. Đã rà trigger/RLS xóa nhân sự: không còn policy DELETE mới và guard DELETE có uid chặn bổ sung.
8. Đã kiểm tra whitespace bằng `git diff --check`; kiểm tra trạng thái Git trong quá trình sửa chỉ có các file review được phép.

Parser chứng minh cú pháp có thể phân tích, **không** chứng minh object tồn tại, quyền catalog chính xác, kế hoạch thực thi, RLS, Auth lifecycle hoặc rollback chạy thành công.

---

# 3. Những gì chưa thể xác minh

1. Chưa chạy migration hoặc rollback trên bất kỳ database nào; chưa có bằng chứng runtime.
2. Chưa kiểm thử Owner, Manager có/không cờ, Partner, Shift Leader, Staff, inactive và store khác bằng session thật.
3. Chưa xác minh phiên bản PostgreSQL thực tế và nhánh MAINTAIN tương ứng khi chạy.
4. Chưa xác minh canonical `pg_policies`/ACL text của môi trường chạy sẽ khớp baseline. Nếu khác, preflight sẽ dừng; đây là hành vi fail-closed, không phải lỗi được phép bỏ qua.
5. Chưa xác minh `session_user` thực tế của GoTrue trên project staging/production. Nếu không phải `supabase_auth_admin`, signup/delete-user có thể bị chặn.
6. Chưa xác nhận `private` không nằm trong Supabase API Settings → Exposed schemas. `current_setting('pgrst.db_schemas', true)` từng trả NULL không phải bằng chứng cấu hình dashboard.
7. Chưa kiểm thử RPC tối thiểu với anon, inactive, role sai, store khác và cố gọi helper private.
8. Chưa chạy security scan trên schema sau Đợt 1 vì schema đó chưa tồn tại.
9. Chưa kiểm chứng restore backup/PITR, round-trip dữ liệu và hậu kiểm definition/ACL/trigger bằng database thật.
10. Chưa regenerate types hoặc kiểm thử ứng dụng sau schema mới; hai việc này nằm ngoài phạm vi và chỉ làm sau khi migration được duyệt/chạy staging.
11. Snapshot private chỉ có DB admin kiểm soát; không có chữ ký chống admin sửa snapshot. Đây là ranh giới tin cậy của quy trình rollback.

---

# 4. Điều kiện bắt buộc phải kiểm tra trên Supabase staging

Chỉ thực hiện sau khi người phụ trách duyệt môi trường staging, fixture và mapping. Không dùng production làm nơi thử đầu tiên.

## 4.1. Chuẩn bị

1. Tạo bản sao staging đúng schema/dữ liệu cần kiểm thử; backup độc lập và xác nhận phương án PITR/restore.
2. Chạy trong maintenance window vì `ACCESS EXCLUSIVE LOCK` có thể chặn đọc/ghi.
3. Điền mapping thật đã được Owner phê duyệt cho từng user/store; không suy role từ global role.
4. Kiểm tra API Settings không expose `private`; xác nhận phiên bản PostgreSQL và quyền migration role.
5. Nếu preflight drift dừng: giữ nguyên lỗi, thu metadata khác biệt và mở review mới. Không bỏ hash/ACL/USING/WITH CHECK check để “cho chạy”.

## 4.2. Kiểm thử phân quyền và dữ liệu

1. Owner active đọc/INSERT/UPDATE mọi lương; authenticated DELETE/TRUNCATE lương bị từ chối.
2. Manager Thái Phiên có cờ đọc đúng lương Thái Phiên, không đọc Cát Linh; INSERT/UPDATE vẫn bị từ chối và không tự bật cờ.
3. Cùng login Manager Thái Phiên/Staff Cát Linh không có quyền Manager tại Cát Linh.
4. Manager không cờ, Partner, Shift Leader, Staff không thấy lương, kể cả lương bản thân.
5. Shift Leader không đọc phone/login/lương đồng nghiệp; RPC trả đúng 6 cột, đúng store; store khác trả rỗng/từ chối.
6. Staff chỉ đọc hồ sơ/biên bản mình; Manager không gắn/đổi login hoặc chuyển store nhân sự.
7. Sau `is_active=false`, token cũ không đọc/ghi nghiệp vụ hoặc dùng RPC ở request tiếp theo.
8. Owner/Manager DELETE employees qua authenticated đều bị từ chối. Đổi `status='resigned'` thành công và hồ sơ/lương/biên bản/audit vẫn còn.
9. Dữ liệu lương copy đủ số dòng/giá trị; lương âm/vượt precision làm toàn bộ transaction hoàn tác, không mất cột gốc.
10. Audit INSERT/UPDATE compensation có `record_id=employee_id`, old/new đầy đủ; audit cũ không bị xóa.

## 4.3. Kiểm thử Auth và ACL

1. Signup email và mời user tạo profile thành công, không tạo role/Owner.
2. Xóa Auth user thử nghiệm: cascade profile/role/access và chỉ gỡ `employees.user_id`, không đổi dữ liệu nhân sự khác.
3. Nếu Auth lifecycle lỗi, rollback toàn bộ staging và rà `session_user`; không mở rộng helper cho mọi session uid NULL.
4. Authenticated gọi trực tiếp `private.is_auth_lifecycle`/`assert_active_writer` bị từ chối; schema private không truy cập qua Data API.
5. Kiểm tra ACL bảng lương bằng catalog: không PUBLIC/anon, không quyền thừa cho authenticated, không grant option/ACL cột; trên PG17+ phải kiểm tra cả MAINTAIN.
6. Chạy security scan/linter trên staging sau migration; phân loại finding mới, không tự đánh dấu đã sửa nếu chưa có bằng chứng.

## 4.4. Kiểm thử drift và rollback

1. Trên fixture riêng cho từng trường hợp, lần lượt sửa function definition/ACL, policy roles/USING/WITH CHECK, trigger và table ACL sau migration. Rollback phải dừng **trước archive** ở mỗi trường hợp.
2. Thử drop/recreate một function hoặc trigger cùng tên: OID khác phải khiến rollback dừng.
3. Thay role/cờ hoặc Owner sau migration: rollback dừng, không tự gộp quyền.
4. Round-trip sạch: migrate → sửa/thêm lương → rollback. Lương mới phải được khôi phục vào `employees`; 8 hàm, 19 policy, 12 trigger, ACL/RLS 8 bảng gốc phải khớp snapshot.
5. Xác nhận compensation/archive giữ dữ liệu thay đổi sau migration, audit không mất, hai cột role/cờ và RPC/helper Đợt 1 được loại đúng.
6. Chạy rollback lần hai phải dừng vì archive đã tồn tại; không ghi đè archive.
7. Thử restore backup/PITR vào môi trường riêng. Snapshot cùng database không được xem là bản sao độc lập.
8. Chỉ sau khi toàn bộ checklist đạt mới chuẩn bị production review, regenerate types và kiểm thử ứng dụng với session thật.

---

# 5. Rủi ro còn tồn tại

1. **ACL 8 bảng hiện có chưa được siết trong Đợt 1.** Audit trước ghi nhận `anon=Dxtm`, `authenticated=arwdDxtm`; TRUNCATE bypass RLS và trigger hàng. Data API không phát lệnh TRUNCATE thông thường nhưng đây vẫn là quyền thừa cần một migration riêng, gồm sửa default privileges. Post-snapshot/rollback không làm biến mất rủi ro này.
2. **Owner cuối cùng: đã có file triển khai riêng, chưa kiểm thử runtime.** `phase-1-last-owner-guard.sql` (mục 16–17) chặn xóa/khóa Owner active cuối cùng và chặn chuyển Owner qua UPDATE `user_id`. Chưa chạy trên database thật, nên rủi ro chỉ được coi là đã xử lý khi `phase-1-last-owner-tests.sql` đạt trên Staging.
3. **Service-role/DB admin bypass RLS.** Backend phải xác thực caller và quyền trước khi dùng service key. Admin/service có thể xóa nhân sự không còn FK chặn; quy trình phải dùng `resigned`, giới hạn key và xem audit.
4. **Rollback tái lập rủi ro cũ.** Nó khôi phục lương trong employees, global role, policy `emp_delete` và ACL cũ. Không dùng rollback như trạng thái vận hành lâu dài.
5. **Dữ liệu nhạy cảm trong snapshot/archive.** Snapshot chứa lương/quyền, nằm cùng database, cần mã hóa backup, chính sách retention và xóa có duyệt sau thời hạn lưu. DB admin có thể sửa snapshot; phải giữ log triển khai ngoài database.
6. **Auth lifecycle và private exposure chưa được kiểm chứng project thật.** Đây là điều kiện chặn production cho đến khi staging đạt.
7. **Quy trình biên bản ngoài phạm vi.** Manager vẫn có thể xóa pending/rejected; approved không xóa qua authenticated guard nhưng Owner sửa approved chưa bắt lý do; chưa có cancelled/cancellation_reason/KPI snapshot.
8. **Store inactive chưa được khóa ghi riêng.** Đợt 1 kiểm soát account active, không thay đổi quy tắc store active.
9. **Rollback không phải PITR toàn hệ thống.** Nó giữ dữ liệu nghiệp vụ hiện tại và khôi phục object trong scope, không hứa phục hồi mọi dữ liệu đã bị admin xóa ngoài thiết kế. Backup độc lập vẫn bắt buộc.
10. **Migration không được coi là idempotent.** Bảng lương/schema/snapshot đã tồn tại sẽ làm nó dừng. Sau rollback, muốn chạy lại phải có quy trình dọn schema/snapshot/archive riêng được duyệt, không tự xóa bằng chứng.

## Kết luận cuối

**READY FOR STAGING:** ba file nháp đã có ACL lương đầy đủ theo phiên bản, preflight drift, snapshot đồng bộ, rollback fail-closed, bảo vệ xóa nhân sự và kiểm tra cú pháp tĩnh đạt.

**Chưa READY FOR PRODUCTION REVIEW:** chưa có kiểm thử database/RLS/Auth/rollback thật, chưa xác nhận private exposure và session_user GoTrue, chưa scan schema mới, còn ACL bảng cũ và last-Owner là rủi ro riêng. Không được chạy production chỉ dựa trên kết quả parser hoặc báo cáo tĩnh này.


## 14. Bổ sung từ eed3913 (trigger baseline, ACL cột, enum)

**Đã sửa**
- Preflight migration có baseline 12 trigger lấy từ migration lịch sử `20261208111537` (2 `set_updated_at`, `trg_guard_violation`, `trg_guard_profile`, 7 `trg_audit_*`, `on_auth_user_created`): so tên, schema/bảng, function signature trong schema public, definition (bỏ tiền tố `public.`), `tgenabled='O'`, không tham số/WHEN/constraint, và chặn trigger thừa. Kiểm tra riêng `trg_guard_violation` → `guard_violation_record()` trên `violation_records` và `trg_guard_profile` → `guard_profile()` trên `profiles` đang bật.
- `phase1_trigger_snapshot` / `phase1_post_trigger_snapshot` thêm `table_oid`, `enabled`, `trigger_type`, `nargs`, `args_hex`, `attr`, `constraint_oid`, `deferrable`, `initdeferred`, `has_when`; preflight rollback so tất cả trước archive.
- Snapshot ACL/RLS bảng thêm `table_owner`; thêm `phase1_column_acl_snapshot` và `phase1_post_column_acl_snapshot` (attacl). Rollback yêu cầu cả hai tồn tại, so hai chiều trước archive và hậu kiểm ACL cột gốc theo tên cột.
- Ba lớp được tách: ACL bảng (`relacl`), ACL cột (`attacl`), default privileges (không snapshot, không khôi phục — vẫn là rủi ro #1).
- Sửa số trigger: 12 gốc + 9 Đợt 1 trên bảng cũ + 3 trên `employee_compensation` = 24.

**Enum nghỉ việc:** migration lịch sử định nghĩa `CREATE TYPE public.employee_status AS ENUM ('active','inactive','resigned')`; metadata DB đã audit cũng liệt kê `resigned`. Giữ thiết kế; migration vẫn kiểm `pg_enum` và dừng nếu thiếu (không tự thêm giá trị).

**Chưa thể xác minh tĩnh:** chuỗi `pg_get_triggerdef` thực tế (thứ tự `INSERT OR DELETE OR UPDATE`, cách in tên schema) được suy ra từ quy tắc PostgreSQL, chưa đọc từ DB; nếu khác, preflight dừng fail-closed — DB admin phải đối chiếu bằng truy vấn read-only trên staging rồi mới chỉnh baseline có duyệt.

---

# 15. Bổ sung theo yêu cầu hoàn thiện bộ tài liệu (chưa chạy SQL)

Bộ file: `phase-1-security-migration.sql`, `phase-1-security-rollback.sql`, `phase-1-staging-archive.sql` (mới), `phase-1-bootstrap-owner.sql` (mới), file này. Kiểm tra tĩnh bằng pglast (cú pháp SQL + PL/pgSQL của mọi khối DO). Kiểm tra tĩnh **không** chứng minh migration an toàn.

## 15.1 Default privileges
- Đã bỏ lệnh cũ `ALTER DEFAULT PRIVILEGES IN SCHEMA private REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC`: theo tài liệu PostgreSQL, mục per-schema không thu hồi được quyền global, nên lệnh này không có tác dụng.
- Không dùng `FOR ROLE supabase_admin`: postgres không phải thành viên role này nên PostgreSQL từ chối. Thay vào đó migration bắt buộc `session_user = current_user = postgres` và hậu kiểm mọi bảng/sequence/view trong `public`/`private` thuộc postgres.
- Thêm (role postgres): global `REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC`; trong `public` thu hồi TABLES/SEQUENCES/FUNCTIONS khỏi anon, authenticated (bỏ `Dxtm` thực tế); trong `private` thu hồi TABLES/SEQUENCES khỏi PUBLIC, anon, authenticated, service_role.
- Snapshot `private.phase1_default_acl_snapshot` lấy trước khi đổi; rollback khôi phục và so khớp hai chiều.
- Hậu kiểm: đọc `pg_default_acl`, rồi tạo object thử thật (bảng, sequence, function trong public và private), kiểm quyền anon/authenticated (kể cả MAINTAIN trên PG17) và service_role trên function private, sau đó xóa object thử.
- Hệ quả: các migration sau phải GRANT tường minh cho từng bảng/function mới.

## 15.2 Phân loại function và EXECUTE
| Nhóm | Function | EXECUTE |
|---|---|---|
| RLS helper | 7 hàm `private.is_active_user/is_owner/has_store_access/has_store_role/has_any_access/is_own_employee/can_view_compensation` | chỉ authenticated (đã bỏ service_role vì role này bỏ qua RLS) |
| Guard nội bộ | `is_auth_lifecycle`, `assert_active_writer`, `guard_*` | không client nào |
| RPC nghiệp vụ | `public.list_store_employees(uuid)` | chỉ authenticated; dùng `auth.uid()`, không nhận user_id |
| RPC quản trị | không có | — |
| Bootstrap | script, không phải function | chỉ postgres |

Hậu kiểm: function private không được có ACL NULL (NULL nghĩa là PUBLIC được EXECUTE) và không cấp cho PUBLIC/anon/service_role; authenticated vẫn phải gọi được 7 helper và RPC, để RLS không bị lỗi.

## 15.3 Bootstrap Owner
- Chính sách đã xác nhận: cho phép **nhiều Owner**; bootstrap chỉ tạo Owner đầu tiên, một lần duy nhất.
- Chống chạy đồng thời bằng `pg_advisory_xact_lock` + `LOCK user_roles SHARE ROW EXCLUSIVE`; dừng nếu đã có Owner hoặc đã có audit `BOOTSTRAP_OWNER`.
- Không có function để gọi lại, nên service_role, authenticated và client đều không có đường cấp Owner. Script chặn ngữ cảnh JWT và mọi role khác postgres.
- Audit: `actor_id = NULL` (không giả mạo người nhận); `new_data` ghi `executed_by_db_role` và `target_user_id` riêng.

## 15.4 Rollback và archive
| Trường hợp | Kết quả |
|---|---|
| Ngay sau migration, đã chạy archive, không có ghi mới | Rollback tự động |
| Đã có nhân viên/lương thử, archive sau cùng khớp, mapping role không đổi | Rollback tự động; lương mới được chép lại vào `employees` |
| Chưa chạy archive, hoặc có ghi sau archive | Dừng fail-closed, không thay đổi gì |
| Role/quyền cửa hàng đổi so với mapping (ví dụ đã cấp quyền thử) | Dừng fail-closed: không thể gộp role theo cửa hàng về role global mà không mất/cấp nhầm quyền; cần mapping rollback riêng được duyệt |
| Function/policy/trigger/ACL bị sửa sau migration | Dừng fail-closed |

Archive dùng bảng thường trong `private` (không phải bảng tạm), có manifest số dòng + md5, kèm metadata `storage.objects`. Không xóa dữ liệu. Biên bản vi phạm và nhân viên không bị rollback xóa.

## 15.5 Backup (ba lớp riêng)
1. Database: `pg_dump` toàn bộ (schema + data) trước migration và trước rollback; bật PITR nếu gói hỗ trợ.
2. Auth: `auth.users`/identities nằm trong database, nên dump phải bao gồm schema `auth` (chỉ DB admin giữ). Cấu hình Auth (Site URL, Redirect URLs, template email) phải ghi lại thủ công.
3. Storage: database chỉ lưu metadata; ảnh bằng chứng phải được tải về bằng công cụ admin/S3-compatible sang kho riêng, đối chiếu số file và kích thước với `phase1_archive_storage_objects`.
- `service_role` key và chuỗi kết nối database chỉ nằm trong máy chạy admin hoặc secrets; không đưa vào frontend, GitHub hay bundle ứng dụng.

## 15.6 Kiểm thử bổ sung (Staging)
Ma trận cửa hàng chéo: (A) Manager TP + Staff CL; (B) Staff TP + Manager CL. Với từng user: đọc/ghi/sửa/xóa `employees`, `employee_compensation`, `violation_records`, `user_store_access` ở cả hai cửa hàng; kỳ vọng chỉ có quyền đúng role tại đúng cửa hàng.
Cùng các ca: user không role; user không được gán cửa hàng; user bị khóa nhưng JWT còn hạn; gọi `list_store_employees` cho cửa hàng khác; Staff xem lương bản thân (0 dòng); Partner xem lương (0 dòng); Manager có/không có `can_view_compensation`; authenticated gọi guard nội bộ (bị từ chối); RLS helper vẫn chạy sau khi giới hạn EXECUTE; bootstrap lần 1 thành công, lần 2 và chạy song song bị dừng; Storage upload/download/delete/signed URL theo cửa hàng (bucket và policy Storage **chưa có** trong Đợt 1, cần thiết kế riêng).

## 15.7 Chưa xác nhận được nếu chưa có Staging
- Default privileges thực tế sau khi chạy (đặc biệt mục global function) và hành vi của Supabase khi postgres không còn tự cấp quyền.
- Trigger chạy dưới service_role có cần USAGE schema private hay không (đang giữ USAGE cho an toàn).
- Mọi bảng production hiện thuộc postgres (hậu kiểm sẽ dừng nếu không).
- `auth.role()` trả NULL trong SQL Editor; cột `deleted_at` có trên `auth.users` của phiên bản Auth đang dùng.
- Hash archive ổn định giữa hai lần đọc khi có cột jsonb/array.

## 16. Last-Owner Guard và quyền service_role (bổ sung trước Staging)

### 16.1 Last-Owner Guard — `phase-1-last-owner-guard.sql`
- Chạy sau migration Đợt 1 và bootstrap; gỡ bằng khối UNINSTALL trước khi rollback Đợt 1 (rollback chặn trigger/function thừa).
- `private.guard_last_owner()` gắn BEFORE trên `user_roles` (INSERT/UPDATE/DELETE) và `profiles` (UPDATE OF is_active, DELETE). Row trigger chạy cả khi FK CASCADE từ `auth.users`, nên xóa tài khoản Auth của Owner cuối cùng bị hủy.
- Chống race: `pg_advisory_xact_lock('brewsip.owner_set')` + hàm đếm VOLATILE đọc lại sau lock; từ chối ở REPEATABLE READ/SERIALIZABLE.
- INSERT Owner: chỉ Owner active (JWT) hoặc DB admin; service_role bị chặn. Partner/Manager bị chặn bởi RLS + trigger.
- Audit: thao tác hợp lệ do `write_audit_log` ghi (actor_id = người cấp/thu hồi, record = dòng role người nhận). Thao tác bị chặn rollback nên không có dòng audit — hạn chế đã biết.
- Kiểm thử: `phase-1-last-owner-tests.sql` (9 ca, mỗi ca BEGIN…ROLLBACK; ca đồng thời cần hai phiên psql).

### 16.2 service_role — `phase-1-service-role-privileges.sql`
- Phần A: truy vấn chỉ đọc quyền thực tế trên bảng, sequence, function, schema, default privileges và BYPASSRLS.
- Phần B (chờ duyệt): thu hồi TRUNCATE/REFERENCES/TRIGGER/MAINTAIN, ghi `audit_logs`, ghi `user_roles`, DELETE trên bảng không cần xóa; giữ SELECT/INSERT/UPDATE nghiệp vụ. 7 helper private, guard và RPC giữ không có EXECUTE cho service_role (không cần vì BYPASSRLS).
- Phần C: audit hiện chỉ phân biệt người dùng (uid) và "không phải người dùng" (NULL). Đề xuất cột `actor_kind` ở Đợt 2.
- Không xác minh được khi chưa có Staging: Supabase có cấp lại quyền service_role sau nâng cấp nền tảng hay không; Edge Function thực tế cần những quyền nào.

## 17. Rà soát Last-Owner, bootstrap và rollback Staging (bổ sung)

Trạng thái: **READY FOR STAGING**. Không phải READY FOR PRODUCTION: chưa có bằng chứng chạy thật trên database nào.

### 17.1 Phát hiện và khắc phục
| # | Phát hiện | Khắc phục | File |
|---|---|---|---|
| 1 | `UPDATE user_roles SET user_id=...` trên dòng Owner chỉ đi qua kiểm tra "còn Owner khác"; khi có ≥ 2 Owner, service_role (BYPASSRLS) chuyển được quyền Owner cho tài khoản bất kỳ mà không qua kiểm tra cấp quyền. | `user_id` bất biến với mọi người gọi; chuyển quyền hợp lệ = Owner active INSERT người nhận rồi DELETE dòng cũ (đều có audit). | phase-1-last-owner-guard.sql |
| 2 | Nhánh INSERT cho qua mọi phiên không có JWT trừ service_role (ví dụ role khác không có claims). | Cấp Owner chỉ khi: JWT của Owner active (`private.is_owner()`), hoặc không JWT và `session_user='postgres'` (bootstrap/DB admin). Áp dụng cho cả UPDATE đổi role thành owner. Lỗi dùng `insufficient_privilege`. | phase-1-last-owner-guard.sql |
| 3 | Ca 8, 9 chỉ là ghi chú; thiếu ca service_role. | Thêm ca 8, 9a–9f tự thực thi, có PASS/FAIL; phân loại tự thực thi / hai phiên (ca 5) / quy trình (ca 6). | phase-1-last-owner-tests.sql |
| 4 | Staging trống → snapshot role rỗng; sau bootstrap, rollback luôn dừng (user_roles khác snapshot, dữ liệu khác archive). Đây là fail-closed đúng nhưng chưa có quy trình. | Script chỉ cho Staging: yêu cầu xác nhận project ref, guard đã gỡ, chỉ bỏ Owner phát sinh sau migration (lưu bản sao trong private), ghi audit `STAGING_RESET_OWNERS`, đổi tên archive cũ (không xóa), buộc archive lại. Rollback không bị sửa. | phase-1-staging-reset.sql (mới) |

Giữ nguyên: đếm Owner sau advisory lock, từ chối isolation khác READ COMMITTED, chặn cascade từ auth.users. Thu hồi Owner vẫn được khi còn Owner active khác (ca 1, 9d, 9f). `phase-1-security-migration.sql`, rollback, bootstrap và hai migration lịch sử không đổi.

### 17.2 Thứ tự rollback/reset trên Staging
```text
UNINSTALL guard -> phase-1-staging-reset.sql -> phase-1-staging-archive.sql -> phase-1-security-rollback.sql
```
audit_logs không bao giờ bị xóa. Vì `BOOTSTRAP_OWNER` còn trong audit_logs, bootstrap không chạy lại được trên cùng database: muốn kiểm thử lại từ đầu thì khôi phục backup/PITR trước migration hoặc tạo lại project Staging rồi chạy 2 migration nền.

### 17.3 Chưa kiểm thử
- Chỉ đã kiểm cú pháp (pglast); chưa chạy guard, test, reset trên database thật.
- Chưa xác nhận `auth.role()` trả NULL trong SQL Editor và `session_user` khi đi qua Data API.
- Chưa xác nhận trigger nghiệp vụ Đợt 1 (`assert_active_writer`) cho postgres không JWT DELETE user_roles trong reset.
- Ca 5 (hai phiên) phải làm tay; ca 6 là quy trình.
- Ca 8 cần `guard_profile` cho postgres đổi is_active; chưa xác minh.

## 18. Quy trình triển khai Staging (chuẩn, thay cho các thứ tự rải rác ở trên)

Trạng thái: **READY FOR STAGING**. Chưa READY FOR PRODUCTION: chưa có bằng chứng chạy thật.

```text
1. phase-1-security-migration.sql        (postgres, một transaction)
2. phase-1-bootstrap-owner.sql           (một lần, tạo Owner đầu tiên)
3. phase-1-last-owner-guard.sql
4. phase-1-last-owner-tests.sql          (psql -f; kỳ vọng 1 PASS pre + 15 PASS ca, 0 FAIL)
5. phase-1-service-role-privileges.sql   CHỈ Part A (READ-ONLY)
```
- Bước 4 phải chạy trước mọi thay đổi quyền service_role, để ca 9 kiểm đúng quyền hiện tại.
- File test: xem mục 19 (cơ chế đã đổi: dừng ngay khi có lỗi).

Công việc riêng, **chưa triển khai trong lượt này**: service-role Part B (thu hồi quyền), `phase-1-staging-archive.sql`, `phase-1-staging-reset.sql`, `phase-1-security-rollback.sql` (thứ tự khi cần: mục 17.2).

Chưa kiểm thử: file test mới chỉ qua kiểm tra cú pháp SQL và PL/pgSQL; chưa chạy trên Staging.

## 19. Hoàn thiện test harness, tách Part A/Part B (lượt tổng hợp)

Trạng thái: **bộ nháp sẵn sàng bước vào Staging sau khi chuẩn bị xong fixture (mục 19.3)**. Tuyệt đối **chưa READY FOR PRODUCTION**: chưa có bằng chứng chạy thật trên bất kỳ database nào.

### 19.1 Quy trình Staging (thay mục 18)
```text
0. Xác minh $SUPABASE_DB_URL trỏ đúng host/ref Staging (tosgmbcoylnkkktkqtwp)
1. Chuẩn bị 5 tài khoản thử + mapping (mục 19.3), TRƯỚC migration
2. phase-1-security-migration.sql
3. phase-1-bootstrap-owner.sql                 (Owner A, một lần)
4. phase-1-last-owner-guard.sql
5. phase-1-last-owner-tests.sql                (ON_ERROR_STOP on; 1 PASS pre, 15 PASS ca, 0 FAIL)
6. phase-1-service-role-privileges.sql         Part A — READ-ONLY, chỉ SELECT
```
Không thuộc quy trình này: `phase-1-service-role-privileges-part-b.draft.md` (**NOT APPROVED — DO NOT RUN**), archive, reset, rollback.

### 19.2 Thay đổi
| File | Thay đổi |
|---|---|
| phase-1-last-owner-tests.sql | `ON_ERROR_STOP on`; precheck lỗi -> `RAISE EXCEPTION`, script dừng. Precheck kiểm: 5 user_id khác nhau; đúng 1 Owner active là owner_a; 4 tài khoản còn lại không có owner; 5 profile active; manager/partner có quyền tại ít nhất một cửa hàng; 2 trigger đúng tên, đúng bảng, đúng `private.guard_last_owner()`, `tgenabled='O'`; quyền INSERT/UPDATE/DELETE trên `user_roles` của authenticated và service_role; service_role BYPASSRLS; `auth.uid()`/`auth.role()` đọc đúng claims giả lập. Mỗi ca chỉ bắt đúng SQLSTATE kỳ vọng; mọi lỗi khác và mọi FAIL đều dừng script. Ca 1 kiểm audit theo `record_id` của dòng Owner bị thu hồi, `actor_id`=owner_a và `old_data.user_id`=owner_b. Ca 7c chỉ PASS với `P0001` + đúng thông điệp `guard_store_permission()`, hoặc 0 dòng khi Partner thực sự có dòng phân quyền. 5 biến mặc định là chuỗi giữ chỗ không phải UUID, nên chưa thay sẽ dừng ngay. Lệnh chạy dùng `$SUPABASE_DB_URL`. |
| phase-1-service-role-privileges.sql | Chỉ còn Part A trong `BEGIN READ ONLY`. Thêm: MAINTAIN khi PG ≥ 17, ACL thô cấp bảng, ACL cấp cột của service_role, CREATE/USAGE schema public/private cho 3 role, default privileges của mọi role tạo object, thuộc tính role. |
| phase-1-service-role-privileges-part-b.draft.md (mới) | Toàn bộ SQL Part B và đề xuất `actor_kind` chuyển sang đây, giữ nguyên nội dung. Ghi rõ rủi ro `user_store_access`/`can_view_compensation`, `employee_compensation`, cần rà soát backend, và tác động lên rollback. |

### 19.3 Chuẩn bị 5 tài khoản thử trên Staging
- Owner A, Owner B, Partner, Manager, Other: tài khoản Auth thật **trên Staging**, do người vận hành tạo qua lời mời; không dùng UUID giả, không dùng tài khoản Production, agent không tạo tài khoản hay dữ liệu.
- Trước migration, `user_store_access` **chưa có cột `role`**: bảng cũ chỉ gán `(user_id, store_id)`. Partner và Manager cần một dòng gán cửa hàng ở bảng cũ; role của từng dòng được khai báo riêng trong mapping.
- `brewsip_role_mapping` là `TEMP TABLE` do migration tạo, **không tự nhận dữ liệu** từ script hay bảng nào khác. Người vận hành chèn các dòng mapping đã duyệt vào bản Migration dành riêng cho Staging, ngay **sau** `CREATE TEMP TABLE brewsip_role_mapping` và **trước** precheck mapping.
- **Không chạy Migration nguyên bản** khi `user_store_access` đã có dữ liệu mà chưa điền mapping: precheck sẽ dừng; không được nới precheck.
- Mọi thay đổi mapping/quyền **sau** migration (kể cả gán quyền thử, Part B) làm dữ liệu lệch snapshot, khiến rollback dừng (fail-closed). Đó là hành vi đúng, không được nới điều kiện.

### 19.4 Lưu ý vận hành
- `phase-1-staging-reset.sql` xác nhận project ref bằng giá trị nhập tay, không tự xác định database đang kết nối. Người chạy phải tự đối chiếu host/ref trước khi thực thi.
- Giữ nguyên các cảnh báo: backup độc lập ba lớp và PITR (15.5), không expose schema `private`, Auth lifecycle (GoTrue `supabase_auth_admin`), ACL thừa trên 8 bảng hiện có (rủi ro 1), giới hạn và BYPASSRLS của service_role.

### 19.5 Chưa kiểm chứng runtime
- Rollback default privileges phải được đối chiếu với snapshot global default ACL thực tế trên Staging; chưa kiểm chứng nên **không** khẳng định khôi phục chính xác.
- Toàn bộ test harness, Part A và guard chưa chạy trên database thật; mới qua kiểm tra cú pháp.
- Mã SQLSTATE thực tế của từng ca (đặc biệt 7a/7b: guard hay RLS trả `42501`; ca 3: thứ tự `trg_guard_profile` và `trg_last_owner_profiles`).
- Ca 8: postgres không JWT đổi `is_active` có qua được `guard_profile` không; nếu không, script dừng với lỗi thật.
- `auth.role()` đọc được `request.jwt.claims` trên phiên bản Auth của Staging (precheck sẽ dừng nếu không).
- Ca 5 và ca 6 vẫn làm tay.

## 20. Mapping thử nghiệm Brewsip-Staging

Chỉ dành cho project Staging `tosgmbcoylnkkktkqtwp`; **không được dùng cho Production** `aisvhznkfeyvwtzeekzp`.

- Migration: `brewsip_role_mapping` được điền 3 dòng khớp `user_store_access` Staging — partner `16169494…5401` @ `ab1515fc…6`, manager `13e4ec70…8256` @ `54e7b1bc…316`, staff `aaf7c8a9…4285` @ `ab1515fc…6`; tất cả `can_view_compensation=false`. Không có Owner A/B trong mapping.
- Last-Owner tests: owner_a `9bc7650b…6ddf`, owner_b `e62d1eaa…bd19`, partner, manager, other (= staff) thay placeholder; logic test giữ nguyên.
- Trước khi chạy trên môi trường khác phải thay toàn bộ mapping/UUID. Chưa chạy SQL; preflight thật chỉ xác nhận được khi chạy trên Staging.
