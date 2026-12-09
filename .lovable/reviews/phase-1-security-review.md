# Brewsip — rà soát bản nháp bảo mật Đợt 1

Ngày kiểm tra: 09/12/2026. **REVIEW ONLY — chưa triển khai, chưa chứng minh an toàn bằng kiểm thử RLS thực tế.**

## 1. Tài liệu hiện hành

- SQL nháp cập nhật: `phase-1-security-migration.sql`.
- Rollback nháp riêng: `phase-1-security-rollback.sql`.
- `security-migration.md` là bản đề xuất cũ, đã đánh dấu không áp dụng. Không chạy đồng thời hoặc ghép SQL hai tài liệu.
- Không sửa mã ứng dụng, giao diện, generated types hoặc hai migration trong `supabase/migrations/`.
- Chỉ đọc metadata database và chạy linter hiện trạng. Không thực thi SQL nháp hoặc ghi dữ liệu Supabase; không tạo tài khoản, Owner hay nhân sự.

## 2. Bằng chứng hiện trạng

Schema thực tế vẫn có 8 bảng public, RLS bật: `stores`, `profiles`, `user_roles`, `user_store_access`, `employees`, `violation_rules`, `violation_records`, `audit_logs`.

Lương vẫn nằm trong `employees.base_salary` và `employees.hourly_rate`; chưa có `employee_compensation` trong schema thực tế được kiểm tra. Role hiện hành vẫn là global role kết hợp danh sách cửa hàng, chưa phải role riêng từng cửa hàng.

Đã đối chiếu hai migration repository:
- `20261208111537_39151305-3a5e-41c4-9446-228ba1c6d61b.sql`: nền tảng 8 bảng, helper, trigger và RLS.
- `20261208111646_1c6b6b13-4416-4937-87c6-477d0e803e04.sql`: siết quyền xem danh mục vi phạm.

Đã đọc definition thực tế của hàm, view, policy và trigger qua metadata. Không thấy hàm/view/policy nghiệp vụ tham chiếu trực tiếp hai cột lương. Audit ghi toàn bộ `OLD/NEW` nên dữ liệu lương lịch sử có thể vẫn tồn tại trong audit; quyền đọc audit chỉ Owner active trong bản nháp mới.

Không truy vấn lại số lượng nhân viên/lương trong lần rà soát này; không dùng số lượng 0 của các lần kiểm tra trước làm cam kết cho lần triển khai sau. SQL kiểm tra và đối chiếu ngay trong transaction khi được duyệt.

## 3. Quyền lương đã tách riêng

| Người dùng active | SELECT | INSERT | UPDATE | DELETE qua authenticated |
|---|---|---|---|---|
| Owner | Toàn bộ | Toàn bộ | Toàn bộ | Không |
| Manager có cờ đúng cửa hàng | Nhân sự đúng cửa hàng | Không | Không | Không |
| Manager không có cờ | Không | Không | Không | Không |
| Partner / Shift Leader / Staff | Không, kể cả lương bản thân | Không | Không | Không |
| Tài khoản bị khóa / chưa đăng nhập | Không | Không | Không | Không |

`comp_select` dùng `private.can_view_compensation(employee_id)`; `comp_insert` và `comp_update` dùng `private.is_owner()` cho kiểm tra tương ứng. Không có policy hoặc grant DELETE cho authenticated. Grant INSERT/UPDATE của authenticated chỉ là quyền truy cập bảng; RLS vẫn từ chối Manager.

`usa_owner_all` và trigger `guard_store_permission` chặn người không phải Owner cấp/thu hồi role hoặc cờ lương. Ràng buộc chỉ cho cờ=true khi role=manager. `service_role`/DB admin vẫn là ngoại lệ đặc quyền, không được đánh đồng với quyền Owner của người dùng.

## 4. Mapping role không suy luận

- Bảng tạm `brewsip_role_mapping` yêu cầu quyết định rõ cho từng `user_id + store_id`.
- Không tự sao chép global role sang mọi cửa hàng, không `LIMIT 1`, không tạo role Owner.
- Mapping phải khớp toàn bộ các cặp quyền cửa hàng hiện có; không tự thêm cửa hàng/quyền mới.
- Mỗi người có global role không phải Owner phải có mapping được duyệt. Một người có thể có role khác nhau giữa hai cửa hàng.
- Mapping rỗng chỉ hợp lệ khi không có quyền hoặc role cũ cần chuyển. Nếu có dữ liệu chưa mapping, transaction dừng.
- Giữ snapshot gốc và mapping được duyệt trong schema private. Chỉ xóa role global không phải Owner sau khi đối chiếu mapping đã sao chép đầy đủ.
- Mapping có thể khác role cũ khi được chủ doanh nghiệp phê duyệt; SQL xác minh tính đầy đủ, không thể xác minh thay quyết định nghiệp vụ đó.

## 5. Thông tin nhân viên và quyền ghi

Thông tin nhạy cảm trong employees: số điện thoại, mã liên kết tài khoản, ngày bắt đầu, loại hợp đồng; lương là dữ liệu nhạy cảm cao nhất và được tách bảng. Tên và mã nhân viên vẫn là thông tin cá nhân nhưng cần cho vận hành.

| Role active | Đọc employees trực tiếp | Ghi nhân sự |
|---|---|---|
| Owner | Tất cả | Thêm/sửa/xóa, có giới hạn FK |
| Manager | Cửa hàng được gán | Thêm/sửa đúng store, không đổi liên kết login/store |
| Partner | Cửa hàng được gán, không có lương | Không |
| Shift Leader | Chỉ bản thân nếu được liên kết | Không |
| Staff | Chỉ bản thân nếu được liên kết | Không |

Shift Leader xem đồng nghiệp qua RPC mới `list_store_employees(store_id)` chỉ trả `id`, `employee_code`, `full_name`, `position`, `status`, `store_id`; không trả phone, user_id, start_date, employment_type hay lương. RPC kiểm tra người gọi và role của chính cửa hàng yêu cầu, không nhận user_id tùy ý. Owner/Manager cũng được dùng đường này.

Partner vẫn được đọc thông tin cá nhân không phải lương của nhân sự trong store được gán theo quyền hiện hành; cần xem xét tối thiểu hóa riêng nếu Brewsip muốn hạn chế thêm.

Trigger mới chỉ cho Owner gắn/đổi login hoặc chuyển cửa hàng nhân sự. Khóa unique `employees.user_id` hiện tại nghĩa là một hồ sơ nhân sự chỉ gắn một login, một login không gắn nhiều hồ sơ; điều này không ngăn login có nhiều role cửa hàng.

## 6. Active account và backend

- Mọi policy mới đều đi qua helper kiểm tra `profiles.is_active`, kể cả hồ sơ/quyền của chính mình và audit của Owner.
- Trigger kiểm tra active cho mọi đường INSERT/UPDATE/DELETE trên 8 bảng nghiệp vụ mới/cũ, trừ audit được ghi bằng trigger đặc quyền.
- Guard profile và guard biên bản cũng kiểm tra active. Hàm timestamp không cấp quyền; signup trigger chỉ tạo profile, không gán role.
- Helper lấy `auth.uid()` trực tiếp. JWT role cũ không tự giữ quyền: role/cờ/active đọc từ bảng tại mỗi yêu cầu database.
- Có uid: phải active, kể cả request backend đính kèm uid. Không uid: chỉ service_role thật hoặc session DB admin trực tiếp được chấp nhận; không dùng `current_user` bên trong SECURITY DEFINER để giả định admin.
- Service-role client bypass RLS: backend phải xác minh người gọi, trạng thái active và quyền trước khi sử dụng. Không thể cam kết chặn người dùng bị khóa nếu một API đặc quyền chưa kiểm tra caller.
- Việc khóa tài khoản có hiệu lực với yêu cầu database tiếp theo sau khi thay đổi đã commit; không hứa thu hồi dữ liệu đã tải xuống hay dừng transaction đang chạy.

## 7. Private helper và exposure

Hàm mới dùng SECURITY DEFINER, `SET search_path = ''`, tên bảng/schema tường minh. Helper RLS được grant USAGE schema và EXECUTE cần thiết cho authenticated; không nhận user_id để dò quyền người khác. Hàm trigger không được cấp EXECUTE cho client.

**Chưa xác nhận private không expose bằng cấu hình triển khai.** Repository chỉ có project_id trong config; `current_setting('pgrst.db_schemas',true)` thực tế trả NULL. SQL có preflight từ chối nếu setting đọc được chứa private, nhưng NULL không phải bằng chứng không expose. Trước khi chạy phải kiểm tra Supabase → API Settings → Exposed schemas, bảo đảm không có private và không đổi để thêm private.

RPC danh sách vận hành là SECURITY DEFINER public có chủ đích: phải kiểm thử chống đọc chéo store, không UID, inactive, role sai. Linter có thể cảnh báo RPC này; không được bỏ qua mà không rà soát.

## 8. Foreign key, audit và bảo toàn dữ liệu

- FK hiện hành: employees.store_id → stores.id RESTRICT; employees.user_id → profiles.id SET NULL; profiles.id → auth.users.id CASCADE; user_roles.user_id → auth.users.id CASCADE; user_store_access.user_id → profiles.id CASCADE, store_id → stores.id CASCADE.
- Cặp user_id/store_id có UNIQUE; user_roles có UNIQUE user_id/role. Không thay đổi các FK này.
- employee_compensation.employee_id vừa là PK vừa FK → employees.id ON DELETE RESTRICT; tối đa một dòng lương/nhân sự. PK có index; employees.store_id và user_store_access user/store đã được hỗ trợ bởi index hiện hành; thêm index store_id/role.
- Snapshot lương giữ cả hai giá trị NULL; sao chép cả dòng không có lương, đối chiếu số dòng và từng giá trị trước khi DROP COLUMN. Lương âm hoặc vượt precision làm transaction lỗi, không tự sửa hoặc bỏ dữ liệu.
- Khóa bảng trước snapshot ngăn thay đổi xen giữa bước sao chép và đối chiếu; cần maintenance window vì có thể chặn đọc/ghi.
- Audit compensation được gắn trước lần sao chép đầu tiên. record_id lấy employee_id khi không có id; UPDATE giữ old_data/new_data, INSERT có new_data và DELETE đặc quyền có old_data. Lịch sử cũ không bị xóa.
- Thao tác migration/DB admin không có auth.uid có actor_id NULL; cần giữ log triển khai để biết người thực hiện. Không tự tạo tài khoản để điền actor.
- Snapshot private.phase1_* tồn tại sau COMMIT, không cấp quyền PUBLIC/anon/authenticated/service_role. DB admin vẫn đọc được; cần chính sách lưu, backup mã hóa và dọn sau khi hết thời hạn đã duyệt.

## 9. Tương thích ứng dụng

Tìm toàn bộ source: hai cột lương chỉ xuất hiện trong generated `src/integrations/supabase/types.ts` (Row/Insert/Update). Không có query, component, API hay workflow hiện tại dùng hai cột lương hoặc gọi helper public cũ. Các màn nghiệp vụ hiện tại chưa có truy vấn thật cần đổi; không sửa giao diện.

Khi được phép triển khai: regenerate types bằng cơ chế nền tảng, kiểm tra employee_compensation và user_store_access.role/can_view_compensation, chạy typecheck/test. Không sửa types thủ công trước khi schema đổi. Khi xây màn nhân sự cho Shift Leader sau này phải gọi RPC tối thiểu, không SELECT toàn bộ employees. Không có mã hiện tại cần cập nhật để gọi RPC này ngay.

## 10. Rollback

SQL riêng dùng một transaction, khóa bảng và:
1. Dừng nếu quyền store hoặc Owner đã thay đổi so với mapping/snapshot; trường hợp này cần phương án mapping rollback riêng, không gộp role khác store thành global role tự động.
2. Archive lương/quyền hiện tại vào private, không ghi đè archive có sẵn.
3. Khôi phục hai cột lương; giá trị hiện tại ưu tiên, snapshot cũ là fallback; đối chiếu trước khi loại bảng mới.
4. Khôi phục definition/ACL hàm và đầy đủ policy gốc từ snapshot database, không yêu cầu sao chép đoạn SQL ngoài.
5. Khôi phục role global cũ; giữ store access; bỏ cột role/cờ mới và trigger/helper Đợt 1.
6. Giữ snapshot/archive và toàn bộ audit, không DROP SCHEMA private.

Rollback **chưa chạy thử**; việc phục hồi foreign key có thể thất bại nếu account đã bị xóa sau migration. Khi role thay đổi, script dừng thay vì đoán quyền. Rollback tái lập cả rủi ro lương/global role cũ; không phù hợp vận hành lâu dài. Snapshot trong cùng database không thay thế backup độc lập/PITR.

## 11. Kiểm tra đã thực hiện và phải làm

Đã thực hiện: parser PostgreSQL cho hai SQL nháp và thân hàm LANGUAGE sql; kiểm tra tĩnh policy lương Owner-only write, mapping trước xóa role, đối chiếu trước bỏ lương, audit trước copy; whitespace check. Parser không kiểm chứng quyền runtime, phụ thuộc object hay toàn bộ thân PL/pgSQL.

Linter database **hiện hành**: 3 cảnh báo SECURITY DEFINER public helper callable; 4 cảnh báo hiệu năng do policy permissive trùng SELECT. Không sửa hoặc đánh dấu finding đã giải quyết. Đây không phải scan của schema sau Đợt 1.

Chưa thực hiện: chạy migration/rollback trên staging, kiểm thử RLS bằng role thực, kiểm tra exposure HTTP, scan schema mới, restore backup và thử giao diện với session thật.

Checklist staging, chỉ thực hiện khi được duyệt môi trường/fixture riêng; không tự tạo tài khoản production:
- Owner active đọc/ghi mọi lương; authenticated DELETE lương bị từ chối.
- Manager TP có cờ đọc TP, không đọc CL; INSERT/UPDATE lương TP bị từ chối; không tự bật cờ.
- Cùng login Manager TP/Staff CL không có quyền Manager ở CL.
- Manager không cờ/Partner/Shift Leader/Staff không thấy lương, cả lương bản thân.
- Shift Leader không đọc phone/login của đồng nghiệp; RPC đúng cột và đúng store; store khác trả rỗng.
- Manager không gắn/đổi login hoặc chuyển store; Staff không sửa nhân sự.
- Sau khóa account, token cũ không đọc/ghi nghiệp vụ hoặc dùng RPC.
- Không UID/anon không dùng helper/RPC/write; service_role tuân thủ ngoại lệ đã ghi và backend không bỏ kiểm tra caller.
- Audit INSERT/UPDATE compensation đúng record_id, old/new; thao tác bị từ chối không làm thay đổi dữ liệu.
- Mapping thiếu/dư dừng trước khi xóa role; dữ liệu lương lệch làm transaction hoàn tác.
- Round-trip migrate → thay đổi lương → rollback khôi phục giá trị mới và quyền gốc; thay role sau migration khiến rollback dừng.

## 12. Rủi ro ngoài phạm vi

Quy trình biên bản vẫn như trước: Manager có thể xóa pending/rejected; approved không xóa qua authenticated guard, Owner có thể sửa và được audit nhưng chưa bắt nhập lý do. Chưa bổ sung cancelled/cancellation_reason hoặc KPI snapshot. Service-role/DB admin vẫn đặc quyền. Store inactive chưa được khóa ghi riêng trong Đợt 1. Owner cuối cùng vẫn có thể tự khóa/xóa role; chưa có cơ chế chống mất Owner cuối cùng. Không có signup/login được bổ sung trong lượt này.

**Kết luận:** đã hoàn thiện bản nháp để xem xét và chỉ ra điều kiện chặn triển khai. Chưa đủ cơ sở tuyên bố migration an toàn hoặc các quyền mới hoạt động cho đến khi kiểm thử RLS và rollback trên môi trường riêng.
