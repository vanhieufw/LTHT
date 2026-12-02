# Giải thích mã nguồn và 10 câu vấn đáp

## Đọc code theo luồng để nắm toàn bộ logic

1. Đọc `main.sh`: `getopts`, quyền root, nạp thư viện bằng đường dẫn script,
   chọn OS, tạo lock và workspace. Xác định chỗ parse toàn file trước vòng lặp.
2. Đọc `parser.sh`: CRLF/BOM → bỏ comment → chọn separator → đếm trường → kiểm
   giá trị → xuất record có số dòng. Dữ liệu này không bao giờ được thực thi.
3. Đọc `common.sh`: lookup thật/giả lập, kiểm symlink, shell và trạng thái quyền.
   Dry-run dùng file passwd/group riêng; có dependency giữa các lệnh mà không
   cần tạo tài khoản thật.
4. Đọc `group_ops.sh`, `user_ops.sh`, `perm_ops.sh`: kiểm điều kiện trước, gọi
   lệnh OS sau. Hàm operation dùng subshell để biến tạm không ghi đè biến dispatcher.
   Kết quả `0/1/2` lần lượt là hoàn tất/lỗi/bỏ qua.
5. Đọc `logger.sh`: quote tham số để hiển thị, che thông tin mật khẩu, giữ file
   descriptor append cho log. Không chạy chuỗi vừa dựng; lệnh thật dùng `"$@"`.
6. Đọc `tests/verify.sh`: thu gọn lịch sử task thành kỳ vọng cuối rồi so với OS.
   Không kiểm “user phải tồn tại” cho user đã bị xóa ở phần sau file.

Mỗi khi giải thích một task, lần theo một ví dụ từ dòng config → tên hàm → lệnh
OS → return code → summary → điều kiện hậu kiểm, thay vì học thuộc toàn script.

## 1. `/etc/passwd` khác `/etc/master.passwd` trên NetBSD ở đâu?

`master.passwd` là nguồn dữ liệu nhạy cảm chỉ root đọc, có 10 trường, gồm hash,
login class và các mốc hết hạn. `passwd` là bản công khai 7 trường do `pwd_mkdb`
sinh, trường password được thay bằng `*`. Không suy ra tài khoản bị khóa chỉ từ
`*` trong `getent passwd`. Dùng công cụ quản lý user hoặc `vipw` để giữ database
nhất quán, không sửa `passwd` bằng `echo`.

Liên hệ code: lookup công khai qua `getent passwd`; verifier đọc riêng trường
password của user cần kiểm trong `master.passwd` khi là root, không in hash.
[Nguồn: passwd(5)](https://man.netbsd.org/NetBSD-10.1/passwd.5).

## 2. `pwhash` làm gì? Vì sao không truyền password rõ vào `useradd -p`?

`pwhash` tạo hash có salt. `useradd -p` và `usermod -p` trên NetBSD đòi hash đã
tạo, không tự biến plaintext thành hash. Code đưa plaintext qua stdin của
`pwhash -b 12` rồi truyền kết quả vào `-p`; `12` là cost Blowfish. Đây là hash
một chiều, không phải mã hóa có thể giải mã để lấy lại password. Salt làm hai
lần đặt cùng password thường cho chuỗi hash khác nhau. Không dùng so sánh trực
tiếp hai hash ngẫu nhiên để chứng minh password giống nhau.

Giới hạn 72 byte ngăn cắt ngắn âm thầm theo giới hạn Blowfish. Hash có thể tạm
xuất hiện trong argv của lệnh `-p`; code che log nhưng không thể thay đổi giao
diện hệ điều hành này. Không bật shell tracing khi có credential.
[Nguồn: pwhash(1)](https://man.netbsd.org/NetBSD-10.1/pwhash.1).

## 3. Vì sao `ADD_GROUP` phải chia nhánh NetBSD/Linux?

NetBSD `usermod -G group user` bổ sung membership. Linux shadow-utils cần
`usermod -a -G group user`; bỏ `-a` có thể thay danh sách group phụ và làm mất
các group đang có. Code kiểm membership trước để bỏ qua lần thêm trùng.
Primary group nằm ở trường GID của passwd; group phụ được biểu diễn qua các
membership, không thay đổi primary group khi thêm phụ.
[Nguồn NetBSD: usermod(8)](https://man.netbsd.org/NetBSD-10.0/usermod.8).

## 4. Số `2` trong `2770` và số `1` trong `1777` nghĩa là gì?

`2770` gồm SGID `2000` và quyền `0770`: owner/group có rwx, others không có
quyền. Trên Linux, SGID thư mục giúp file con nhận group của thư mục. NetBSD
`open(2)` và `mkdir(2)` đã quy định đối tượng mới nhận group của thư mục cha;
không được kết luận rằng chỉ nhờ bật SGID mà NetBSD mới có cơ chế này. Khi demo,
phân biệt rõ bit quyền đang được đặt với ngữ nghĩa tạo file của hệ điều hành.
Bit SGID không ép file mới có group-write; quyền tạo file còn chịu
umask. `1777` là sticky + rwx cho mọi người: quyền xóa/đổi tên entry bị giới hạn
theo owner của file, owner thư mục hoặc quyền đặc biệt của root. Nó không tự
ngăn đọc/ghi nội dung file nếu file đang cho phép.

Liên hệ code: `chmod` sau `chown`, verifier kiểm số mode thực, không chỉ nhìn
chuỗi `ls` có ký tự `s/t`.
[Nguồn: chmod(1)](https://man.netbsd.org/NetBSD-10.1/chmod.1),
[chmod(2)](https://man.netbsd.org/NetBSD-10.1/chmod.2),
[open(2)](https://man.netbsd.org/NetBSD-10.1/open.2),
[mkdir(2)](https://man.netbsd.org/NetBSD-10.1/mkdir.2).

## 5. Lock tránh race condition như thế nào? Sao không `test -e` rồi `touch`?

Hai process có thể cùng thấy file chưa tồn tại trước khi cùng `touch`. `mkdir`
trên cùng một path là thao tác nguyên tử: chỉ một process tạo được thư mục,
process còn lại nhận lỗi. Tên `.lock` là một directory, bên trong có PID.
Chỉ process đã lấy được lock mới dọn lock. Verifier cũng lấy cùng lock để không
đọc giữa một phiên thay đổi của dự án. Lock này không chặn quản trị viên chạy
`useradd` riêng; công cụ OS vẫn có cơ chế khóa database của nó.

Liên hệ code: `LOCK_HELD` và trap trong `main.sh`. Không tự phá lock cũ bằng
timeout, vì một task chậm vẫn có thể đang chạy.

## 6. `trap` xử lý Ctrl+C ra sao? Có bắt được mọi trường hợp không?

Ctrl+C thường gửi SIGINT tới foreground process group. Trap INT ghi nhận rồi
thoát `130`; trap exit chạy cleanup, xóa đúng các file tạm đã biết và bỏ lock
nếu đang giữ. TERM thoát `143`, HUP thoát `129`. `trap ... 0` là cú pháp exit
trap của POSIX sh. Cleanup lưu `$?` trước để không làm mất exit status ban đầu,
rồi bỏ trap trước khi thoát để tránh lặp.

Không bắt được SIGKILL, kernel crash hoặc mất điện; khi đó kiểm tra stale lock
thủ công. Shell có thể chờ lệnh con kết thúc trước khi xử lý trap. Cleanup
không hoàn tác tài khoản đã tạo, vì vậy không gọi nó là rollback transaction.

## 7. Tính lũy đẳng trong dự án được bảo đảm đến mức nào?

Group tồn tại với GID phù hợp → SKIP; GID khác → FAIL để không nhận nhầm trạng
thái. User tồn tại → SKIP, không reset password. Xóa đối tượng đã vắng → SKIP.
Shell, group membership và quyền thư mục khớp → SKIP. Khóa/mở khóa lặp vẫn dùng
flag OS; đổi password là thao tác có chủ đích, không hứa không sinh hash mới.

Lũy đẳng từng thao tác không có nghĩa mọi chuỗi tạo-xóa đều replay được: sample
giữ home khi xóa `ltht_keep`, nên lần tạo lại bị từ chối. Đây là chính sách bảo
vệ dữ liệu cũ; muốn demo lại toàn vòng đời thì dùng snapshot sạch. Verifier có
thể báo drift nếu user có sẵn nhưng attribute không giống USER_ADD trong input.

## 8. Tại sao phải `pgrep` trước khi xóa user? Còn hạn chế gì?

Process hoạt động bằng UID/GID số, không phụ thuộc việc tên còn trong passwd.
Xóa user không tự dừng các process của user đó; file ngoài home cũng còn lại.
Code kiểm cả effective UID (`-u`) và real UID (`-U`), gặp process hoặc lỗi
`pgrep` thì từ chối xóa. Exit `1` là không có process; các mã lỗi khác không
được coi như “an toàn”. Đây vẫn là precheck: process mới có thể phát sinh ngay
sau phép kiểm. Không có tự động kill; cần quản lý phiên đăng nhập phù hợp.
[Nguồn: pgrep(1)](https://man.netbsd.org/NetBSD-10.1/pgrep.1).

## 9. Vì sao không `eval` input? Parser xử lý CSV tùy ý được không?

`eval` khiến dữ liệu như `$(command)` có thể bị hiểu thành chương trình. Code
chỉ split/validate rồi truyền đối số đã quote, thực thi bằng `"$@"`. Config
không được source, password không bị ghi nguyên dòng vào log. Kiểm tra toàn
file trước ngăn lỗi cú pháp dòng cuối làm tài khoản ở dòng đầu được tạo dở.

CSV có quote, dấu phân cách trong field và escape không thể xử lý chính xác
bằng thay toàn bộ `,` thành `:`. Dự án công bố subset không quote, chọn separator
theo từng dòng và dùng `;` trong danh sách group phụ. Với format hai cột, hỏi
nghĩa cột rồi dùng adapter có kiểm tra; không hứa hiểu mọi text file.

## 10. Hậu kiểm PASS có chứng minh hệ thống đúng “100%” không?

PASS chỉ chứng minh các postcondition được kiểm tại thời điểm đọc. Verifier
thu gọn lịch sử nên đúng với user bị tạo rồi xóa, shell sửa nhiều lần, lock rồi
unlock và thư mục đổi mode. Nó kiểm số UID/GID/mode thay vì tin lệnh thành công.
Không xác thực password plaintext nên in SKIP; không biết home cũ của USER_DEL
đơn lẻ thì cũng SKIP. Khóa password không đồng nghĩa chặn SSH key hay chấm dứt
session. Dry-run không dự đoán được mọi lỗi OS, full disk hoặc thay đổi đồng thời.

Phân biệt rõ bằng chứng: test giả lập xác minh logic/chọn flag; chạy thật trên
NetBSD mới xác minh tích hợp hệ điều hành. Không nhận kết quả Linux/WSL là kết
quả đã chạy NetBSD. Nêu giới hạn đúng giúp bảo vệ thiết kế thuyết phục hơn một
cam kết tuyệt đối không có bằng chứng.
