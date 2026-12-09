# Roadmap
- [x] Layout, navigation, dashboard, responsive shell
- [x] Supabase schema: stores, profiles, roles, store access, employees, violations, audit log
- [ ] Đợt 1 bảo mật nhân sự/phân quyền — SQL nháp đã rà soát, Manager chỉ đọc lương; mapping bắt buộc, rollback và báo cáo tại `.lovable/reviews/phase-1-security-review.md`; SQL tại `.lovable/reviews/phase-1-security-migration.sql`; chờ người dùng duyệt, chưa chạy Supabase
- [x] Authentication frontend: login/logout, recovery, session restoration, protected pages and account profile; static/unit checks and browser checks with stubbed Auth responses passed; no account/Owner creation
- [ ] Verify real account login and recovery email end-to-end — waits on existing authorized account testing and Supabase redirect/email settings; no credentials requested
- [ ] Business logic per module (Nhân sự, Checklist, Vi phạm, KPI, Đánh giá, Tăng lương)
- [x] Nhận lời mời tại /accept-invite (frontend); [ ] chờ kiểm tra email mời thật
