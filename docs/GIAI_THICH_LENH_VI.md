# Giải thích lệnh và cú pháp tác vụ LTHT

Tệp `.conf` mô tả tác vụ. `main.sh` đọc và kiểm tra cú pháp cả tệp trước, rồi mới thực hiện lần lượt. `audit.sh` và `tests/verify.sh` dùng để kiểm tra trạng thái hệ thống sau khi chạy. Xem [Hướng dẫn sử dụng](HUONG_DAN_SU_DUNG_VI.md) để chạy theo từng bước.

## Các lệnh khi sử dụng hoặc trình bày

| Lệnh | Ý nghĩa |
| --- | --- |
| `git clone https://github.com/vanhieufw/LTHT.git` | Tải kho mã vào thư mục `LTHT` trên máy hiện tại. |
| `cd LTHT` | Chuyển terminal vào thư mục chứa mã dự án. |
| `su -` | Mở phiên đăng nhập với quyền `root` trong NetBSD. Mật khẩu được nhập trực tiếp trong terminal. |
| `id -u` | In mã người dùng hiện tại. `0` là UID của `root`. |
| `uname -sr` | In tên hệ điều hành và phiên bản kernel đang chạy. |
| `umask 077` | Hạn chế quyền mặc định khi terminal tạo tệp hoặc thư mục mới. |
| `sh import-roster.sh -f roster.csv > roster-tasks.conf` | `sh` chạy trình nhập, `-f` chọn CSV đầu vào và `>` ghi kế hoạch vào tệp bên phải. Nhập CSV chưa thay đổi tài khoản. `-b` đổi thư mục gốc của home, `-s` đổi shell đăng nhập. |
| `sh main.sh -f roster-tasks.conf -d` | Chạy trước trên mô hình thử để xem kế hoạch. Chế độ `-d` vẫn sinh log và dữ liệu tạm. |
| `sh main.sh -f roster-tasks.conf` | Thực thi tác vụ trên hệ điều hành. Log nằm ở `logs/execution.log`. |
| `sh tests/verify.sh -f roster-tasks.conf` | So sánh trạng thái cuối với yêu cầu trong tệp tác vụ. `PASS`, `FAIL` và `SKIP` là số kiểm tra, có thể khác số dòng tác vụ. |
| `sh audit.sh -f roster.csv -p expected-dirs.conf > audit.csv` | Xuất kết quả đối chiếu roster. `-p` bổ sung tệp mô tả quyền thư mục dự kiến. |
| `sh examples/demo.sh` | Chạy trọn kịch bản demo và dọn dữ liệu thử khi kết thúc. |
| `tail -n 20 logs/execution.log` | Xem 20 dòng cuối của log để theo dõi tác vụ gần nhất. |
| `id an01` | Xem UID, GID chính và các nhóm của `an01`. |
| `getent passwd an01` và `getent group ltht_qa` | Tra cứu thông tin tài khoản và nhóm theo tên trên NetBSD. |
| `ls -ld /var/tmp/ltht_roster_demo` | Hiển thị quyền, chủ sở hữu và nhóm của chính thư mục đó. |
| `passwd an01` | Cấp hoặc đổi mật khẩu bằng prompt trong terminal. |
| `echo $?` | In mã thoát của lệnh vừa chạy. Dùng ngay sau lệnh cần kiểm tra. |

`&&` chỉ chạy lệnh bên phải khi lệnh bên trái trả `0`. Ký hiệu `>` có thể ghi đè tệp đích. Dùng tên báo cáo mới khi cần giữ kết quả của lần chạy trước.

## Cú pháp từng tác vụ

Một dòng chứa một tác vụ. Có thể dùng `:` hoặc `,` để phân cách trường theo định dạng mô tả trong [README](../README.md). Dòng trống và dòng bắt đầu bằng `#` được bỏ qua. Các ví dụ sau dùng `:`.

| Tác vụ mẫu | Hệ thống làm gì |
| --- | --- |
| `GROUP_ADD:ltht_qa:-` | Tạo nhóm và để máy tự cấp GID. Có thể thay `-` bằng GID cụ thể. |
| `GROUP_DEL:ltht_qa` | Xóa nhóm rỗng. Nếu nhóm vẫn là nhóm chính của user hoặc còn thành viên phụ, tác vụ báo lỗi. |
| `USER_PROVISION:an01:Nguyễn Minh An:ltht2026a:ltht_student:/home/an01:/bin/sh` | Tạo tài khoản có họ tên, nhóm chính, nhóm phụ, home và shell. Tài khoản chưa có mật khẩu dùng được. Đây là tác vụ do trình nhập CSV sinh ra. |
| `USER_ADD:lab01:<mat_khau>:ltht2026a:-:/home/lab01:/bin/sh` | Tạo tài khoản có mật khẩu từ tệp tác vụ. `<mat_khau>` là chỗ điền cho tệp thử riêng. Dùng dấu `;` giữa các nhóm phụ nếu có nhiều nhóm. |
| `USER_MOD:an01:ADD_GROUP:ltht_qa` | Thêm `an01` vào một nhóm phụ. |
| `USER_MOD:an01:PRIMARY_GROUP:ltht_qa` | Đổi nhóm chính của `an01` sang `ltht_qa`. |
| `USER_MOD:an01:REMOVE_GROUP:ltht_student` | Gỡ thành viên phụ của nhóm `ltht_student`. |
| `USER_MOD:an01:EXPIRE:2030-06-01` | Đặt ngày hết hạn tại đầu ngày theo UTC. Dùng `-` để bỏ ngày hết hạn. |
| `USER_MOD:an01:LOCK:-` và `USER_MOD:an01:UNLOCK:-` | Khóa hoặc mở khóa xác thực bằng mật khẩu. Các phiên đã mở vẫn cần xử lý riêng. |
| `USER_MOD:an01:SHELL:/bin/sh` | Đổi shell đăng nhập sang `/bin/sh`. |
| `USER_MOD:an01:PASSWORD:<mat_khau>` | Đổi mật khẩu từ một tệp tác vụ riêng. `passwd an01` phù hợp khi muốn nhập bằng terminal. |
| `USER_DEL:an01:no` | Xóa tài khoản và giữ thư mục home. |
| `USER_DEL:an01:yes` | Xóa tài khoản và thư mục home nếu các kiểm tra an toàn đạt. |
| `USER_DEL:an01:yes:/var/backups/ltht` | Tạo và kiểm tra bản sao home, hỏi xác nhận qua terminal rồi xóa nếu nhận `yes`. |
| `DIR_PERM:/var/tmp/ltht_roster_demo:an01:ltht2026a:2770` | Tạo thư mục nếu cần, gán chủ sở hữu và nhóm, sau đó đặt mode `2770`. |

Trong `2770`, ba chữ số cuối cấp `rwx` cho chủ sở hữu và nhóm, đồng thời chặn quyền của người khác. Chữ số đầu `2` bật setgid. Các mục mới trong thư mục nhận nhóm của thư mục cha. Quyền ghi của từng tệp còn phụ thuộc vào quyền tạo tệp của tiến trình.

## Các bước bên trong khi chạy

1. `main.sh` kiểm tra quyền, tạo khóa chạy và ghi log. Trình phân tích chuẩn hóa dữ liệu và báo số dòng nếu một tác vụ sai cú pháp.
2. Nếu chạy thật, các tác vụ gọi lệnh hệ thống. `groupadd` và `groupdel` quản lý nhóm. `useradd`, `usermod` và `userdel` quản lý tài khoản. Trên NetBSD, `pwhash` băm mật khẩu trước khi cấp tài khoản có mật khẩu.
3. Tác vụ thư mục gọi `mkdir -p`, rồi `chown` để đặt chủ sở hữu và nhóm. `chmod` chạy sau cùng để mode cuối giữ đúng các bit đặc biệt.
4. Khi sao lưu, LTHT dùng `tar` để nén home và kiểm tra tệp nén trước khi hỏi xác nhận. Sau `yes`, chương trình làm mới bản sao và kiểm tra lại trước khi xóa. Sau `no`, cả tài khoản và bản sao vẫn còn.

Có thể xem tệp trong bản sao bằng `tar -tf /duong/dan/home.tar.gz`. Dùng `gzip -t /duong/dan/home.tar.gz` để kiểm tra tệp nén có đọc được hay không. Thay đường dẫn ví dụ bằng đường dẫn LTHT hiển thị.

## Đọc kết quả demo

| Dấu hiệu | Cách hiểu |
| --- | --- |
| `planned` | Số tác vụ được lên kế hoạch khi chạy `-d`. |
| `succeeded` | Số tác vụ đã thực thi thành công trong lượt chạy thật. |
| `skipped` | Tác vụ được bỏ qua. Ví dụ user đã tồn tại hoặc bạn chọn `no` khi xác nhận xóa. |
| `failed` | Số tác vụ gặp lỗi. Mở log để xem lý do. |
| `PASS`, `FAIL`, `SKIP` | Kết quả từng mục hậu kiểm. Kiểm tra đăng nhập bằng mật khẩu có thể được bỏ qua khi tệp chỉ mô tả việc cấp mật khẩu. |
| `match`, `missing`, `drift` | Giá trị trong CSV đối chiếu. `match` khớp, `missing` thiếu đối tượng, `drift` xác định khác biệt giữa kỳ vọng và thực tế. |

Một câu trình bày ngắn khi bảo vệ là “Em nạp danh sách lớp, xem trước rồi cấp tài khoản. Sau khi em chuyển nhóm của một người, báo cáo chỉ đúng sai khác. Cuối cùng em kiểm tra bản sao home trước khi xác nhận xóa tài khoản thử.”
