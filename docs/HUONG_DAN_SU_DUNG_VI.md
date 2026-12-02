# Hướng dẫn sử dụng LTHT trên NetBSD

LTHT đọc tệp tác vụ và thực hiện các thay đổi tài khoản, nhóm và quyền thư mục theo thứ tự trong tệp. Hướng dẫn này dùng NetBSD 10.1 và dữ liệu mẫu đi kèm dự án.

## 1. Mở bản LTHT trên NetBSD

Đăng nhập máy ảo bằng tài khoản NetBSD của bạn. Vào phiên `root` trước khi chạy các tác vụ thay đổi hệ thống.

```sh
su -
id -u
uname -sr
```

`id -u` phải in `0`. Nếu chưa có bản LTHT do `root` quản lý và NetBSD đã cài Git, tải mã như sau.

```sh
cd /root
git clone https://github.com/vanhieufw/LTHT.git
cd LTHT
```

Nếu đã có bản Git ở `/root/LTHT`, vào thư mục đó và cập nhật bằng `git pull --ff-only`. Mọi lệnh bên dưới chạy từ thư mục có `main.sh`. Xem [README](../README.md) nếu cần phương án tải bằng `ftp` hoặc máy ảo chưa có Git.

## 2. Chạy demo để bảo vệ

```sh
sh examples/demo.sh
```

Demo dùng hai tài khoản thử với tên riêng. Trên màn hình bạn sẽ thấy bốn phần.

1. Nhập CSV, xem kế hoạch, tạo tài khoản và kiểm tra kết quả.
2. Đối chiếu tài khoản, nhóm và quyền thư mục. Các mục ban đầu đều khớp.
3. Chuyển nhóm chính, gỡ nhóm phụ và đặt ngày hết hạn. Báo cáo chỉ ra hai sai khác so với danh sách ban đầu.
4. Sao lưu home rồi thử hai lựa chọn. Gõ `no` ở lần đầu để giữ tài khoản. Gõ `yes` ở lần hai để xóa tài khoản thử sau khi đã thấy đường dẫn bản sao hợp lệ.

Lượt kiểm thử trên NetBSD kết thúc với `Demo exit: 0` và hậu kiểm sau khi chuyển nhóm được `PASS=21 FAIL=0 SKIP=0`. Demo dọn các tài khoản, nhóm và home đã tạo. Thư mục `Results` in trên màn hình giữ lại `audit-match.csv`, `audit-drift.csv`, các log và hai bản sao lưu để mở khi thuyết trình.

## 3. Nhập danh sách của lớp hoặc nhóm

Lưu bảng Excel dưới dạng CSV UTF-8 với bốn cột theo [CSV mẫu](../examples/roster.csv).

| Cột | Nội dung | Ví dụ |
| --- | --- | --- |
| `username` | Tên đăng nhập duy nhất, tối đa 16 byte trên NetBSD 10.1 | `an01` |
| `full_name` | Họ tên, tối đa 128 byte UTF-8 | `Nguyễn Minh An` |
| `class` | Tên nhóm chính | `ltht2026a` |
| `role` | Nhóm phụ, có thể để trống | `ltht_student` |

Trình nhập chấp nhận dấu phẩy hoặc dấu chấm phẩy làm dấu phân cách. Họ tên có thể chứa dấu tiếng Việt và khoảng trắng. Tránh dùng dấu phẩy, dấu hai chấm, dấu `|`, nháy kép hoặc xuống dòng trong họ tên vì nó được lưu vào trường GECOS. Tên tài khoản và nhóm dùng chữ thường ASCII, chữ số, `_` và `-`, bắt đầu bằng chữ cái hoặc `_`.

```sh
umask 077
sh import-roster.sh -f examples/roster.csv > roster-tasks.conf &&
    sh main.sh -f roster-tasks.conf -d
```

Đọc bản xem trước. Khi đã kiểm tra danh sách và thấy `failed=0`, chạy thật và hậu kiểm.

```sh
sh main.sh -f roster-tasks.conf && sh tests/verify.sh -f roster-tasks.conf
```

Đổi `examples/roster.csv` thành đường dẫn tệp của bạn khi dùng dữ liệu thực. Các nhóm xuất hiện trước tài khoản trong tệp tác vụ. User đã có được bỏ qua. Tài khoản mới chưa có mật khẩu dùng được. Quản trị viên có thể cấp mật khẩu riêng bằng `passwd an01` trong NetBSD.

## 4. Chuyển nhóm hoặc đặt ngày hết hạn

Lưu các dòng sau vào `changes.conf` sau khi đã nhập danh sách mẫu.

```text
GROUP_ADD:ltht_qa:-
USER_MOD:an01:PRIMARY_GROUP:ltht_qa
USER_MOD:an01:REMOVE_GROUP:ltht_student
USER_MOD:an01:EXPIRE:2030-06-01
```

```sh
sh main.sh -f changes.conf -d
sh main.sh -f changes.conf && sh tests/verify.sh -f changes.conf
```

Đổi nhóm chính trước khi gỡ nhóm đang là nhóm chính. `REMOVE_GROUP` gỡ tư cách thành viên phụ của nhóm được chỉ định. Dùng `USER_MOD:an01:EXPIRE:-` để bỏ ngày hết hạn.

## 5. Xuất báo cáo CSV

Tạo thư mục thử theo [tệp quyền mẫu](../examples/expected_dirs.conf) sau khi có tài khoản và nhóm mẫu. Bỏ bước `DIR_PERM` và tham số `-p` nếu chỉ đối chiếu tài khoản.

```sh
sh main.sh -f examples/expected_dirs.conf
sh audit.sh -f examples/roster.csv -p examples/expected_dirs.conf > audit.csv
```

Mở `audit.csv` dưới định dạng UTF-8. Lọc cột `status` theo `missing` để tìm mục thiếu hoặc `drift` để tìm sai lệch. Nếu bạn đã đổi nhóm ở bước trên, báo cáo sẽ chỉ ra sai khác so với CSV ban đầu. `audit.sh` trả `0` khi mọi mục khớp, `1` khi có sai khác và `2` khi đầu vào hoặc việc đọc hệ thống bị lỗi.

## 6. Sao lưu home trước khi xóa tài khoản

Ví dụ dưới đây dùng tài khoản demo `an01`. Chọn đúng tài khoản trước khi chạy và dùng một thư mục sao lưu do `root` kiểm soát nằm ngoài home cần xóa.

```sh
install -d -m 700 /var/backups/ltht
printf '%s\n' 'USER_DEL:an01:yes:/var/backups/ltht' > remove.conf
sh main.sh -f remove.conf -d
sh main.sh -f remove.conf
```

Đọc đường dẫn `home.tar.gz` được in trên terminal. Nhập `yes` mới tiến hành xóa. Nhập `no` để giữ tài khoản và bản sao đã tạo. Chỉ dùng thao tác này với home cục bộ đã ngừng ghi dữ liệu. Cách kiểm tra nội dung tệp nén và ý nghĩa từng lệnh có trong [Giải thích lệnh](GIAI_THICH_LENH_VI.md).
