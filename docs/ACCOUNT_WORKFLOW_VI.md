# Quản lý tài khoản theo danh sách trên NetBSD

## Demo trọn luồng

Chạy bằng `root` trong cửa sổ NetBSD, từ thư mục chứa `main.sh`.

```sh
sh examples/demo.sh
```

Script tự tạo dữ liệu thử, trình diễn cả bốn phần, rồi dọn user, nhóm và home
demo. Khi xem bản sao lưu, gõ `no` ở lần đầu để chứng minh giữ được tài khoản,
sau đó gõ `yes` ở lần hai để thử xóa. Cuối buổi, mở thư mục `Results` được in
trên màn hình để xem `audit-match.csv`, `audit-drift.csv`, log và hai bản sao.

## 1. Nhập danh sách từ Excel

Lưu danh sách dưới dạng **CSV UTF-8** với bốn cột `username`, `full_name`, `class`
và `role`. `class` là nhóm chính. `role` là nhóm phụ và có thể để trống. Có thể
bắt đầu từ [tệp mẫu](../examples/roster.csv). Trình nhập đọc CSV phân cách bằng
dấu phẩy hoặc chấm phẩy, chấp nhận BOM và CRLF, và báo số dòng khi dữ liệu sai
hoặc username bị trùng. Họ tên tối đa 128 byte, nhận dấu tiếng Việt và khoảng
trắng. Không dùng dấu hai chấm, dấu phẩy, dấu `|`, dấu nháy kép hoặc xuống dòng
trong họ tên vì tên được lưu trong trường GECOS của tài khoản Unix.
Tên đăng nhập trên NetBSD 10.1 tối đa 16 byte. Bước chạy chính kiểm giới hạn
của máy đích cả khi tệp tác vụ được tạo trên Windows.

```sh
umask 077
sh import-roster.sh -f examples/roster.csv > roster-tasks.conf
sh main.sh -f roster-tasks.conf -d
sh main.sh -f roster-tasks.conf
```

Trình nhập sinh tác vụ tạo nhóm trước tác vụ tạo người dùng. Nhóm đã có sẽ được
bỏ qua, cũng như user đã tồn tại. Dùng `-b /home/tenlop` nếu muốn đổi thư mục
gốc của home. Sau khi tạo, tài khoản chưa có mật khẩu dùng được. Quản trị viên
cấp mật khẩu riêng bằng `passwd username`.

## 2. Chuyển nhóm và đặt ngày hết hạn

Thêm các dòng sau vào tệp tác vụ, rồi chạy `main.sh` như trên. Nhóm đích phải có
sẵn hoặc được tạo ở dòng trước.

```text
GROUP_ADD:ltht_qa:-
USER_MOD:an01:PRIMARY_GROUP:ltht_qa
USER_MOD:an01:REMOVE_GROUP:ltht_student
USER_MOD:an01:EXPIRE:2030-06-01
```

`REMOVE_GROUP` gỡ một nhóm phụ. Nếu nhóm đó đang là nhóm chính, đổi nhóm chính
trước. Ngày hết hạn tính từ đầu ngày UTC. Dùng `EXPIRE:-` để xóa ngày hết hạn.
Thay đổi quyền nhóm có hiệu lực cho phiên đăng nhập mới. Kiểm tra riêng quyền
của các tệp đã tạo và những phiên còn mở.

## 3. Đối chiếu hệ thống và xuất CSV

```sh
sh audit.sh -f examples/roster.csv > audit.csv
sh main.sh -f examples/expected_dirs.conf
sh audit.sh -f examples/roster.csv -p examples/expected_dirs.conf > audit-with-dirs.csv
```

Tệp `examples/expected_dirs.conf` gồm các dòng `DIR_PERM` theo định dạng hiện có. Báo cáo
gồm `status,kind,target,field,expected,actual`, với trạng thái `match`, `missing`
hoặc `drift`. Báo cáo kiểm tên hiển thị, nhóm chính và tư cách thành viên nhóm
phụ được khai báo. Khi cung cấp `-p`, báo cáo kiểm thêm UID, GID và mode của thư
mục. `audit.sh` đọc trạng thái hệ thống và trả `0` nếu mọi mục khớp, `1` nếu có
sai khác, `2` nếu đầu vào hoặc việc đọc hệ thống bị lỗi.

## 4. Sao lưu home trước khi xóa

Tạo thư mục lưu trữ do root sở hữu. Đưa một dòng `USER_DEL` có trường cuối là
đường dẫn thư mục này vào tệp tác vụ.

```sh
install -d -m 700 /var/backups/ltht
printf '%s\n' 'USER_DEL:an01:yes:/var/backups/ltht' > remove.conf
sh main.sh -f remove.conf -d
sh main.sh -f remove.conf
```

Chương trình kiểm tra và hiển thị đường dẫn `home.tar.gz` riêng cho mỗi lượt.
Gõ `yes` trực tiếp trong terminal để cập nhật lại bản sao, kiểm tra lần cuối
và xóa. Nếu từ chối, tar lỗi hoặc kiểm tra thất bại, chương trình giữ tài khoản
và home. Bản sao đã hoàn tất vẫn được giữ. Phiên bản này dành cho home cục bộ
đã ngừng ghi dữ liệu. Tắt các dịch vụ còn ghi vào home trước khi chạy. Chương
trình từ chối home có điểm gắn hệ thống tệp bên trong.

## Kịch bản bảo vệ

Đối chiếu danh sách trước khi nhập. Chạy thử rồi tạo tài khoản hàng loạt. Đối
chiếu lại để thấy dữ liệu khớp. Chuyển nhóm của một người và dùng báo cáo để
chỉ ra sai khác so với CSV ban đầu. Cuối cùng sao lưu home và thử cả hai lựa
chọn từ chối và xác nhận xóa trên một tài khoản demo.
