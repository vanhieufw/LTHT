# Checklist triển khai và kịch bản demo

## Trạng thái đã cài trên VM của bạn

Ngày 02/12/2026, dự án đã được commit/push lên GitHub `main` và clone vào:

- Bản mã nguồn của tài khoản thường: `/home/nguyenvanhieu/LTHT`.
- Bản chạy được root kiểm soát: `/root/projects/LTHT`.
- Snapshot trước khi cài: `LTHT-before-install-20261202`.

Đã chạy thật trên NetBSD 10.1: 22 task, 21 thành công, 1 SKIP, 0 lỗi. Hậu kiểm
sau sửa cách đọc special bits của `stat`: **45 PASS, 0 FAIL, 5 SKIP**. Các mục
SKIP không xác thực mật khẩu. Không có password đăng nhập VM trong repository.

Để vào xem mã và kiểm tra kết quả hiện tại:

```sh
ssh -p 2222 nguyenvanhieu@127.0.0.1
cd /home/nguyenvanhieu/LTHT
ls
su -
cd /root/projects/LTHT
sh tests/verify.sh -f examples/sample_tasks.conf
tail -n 30 logs/execution.log
```

Nhập password khi SSH và `su` hỏi; không ghi password vào câu lệnh. Các bước
clone/chuẩn bị bên dưới là hướng dẫn tái lập trên VM sạch, không cần làm lại
để xem bản đã cài. Không replay nguyên sample trên trạng thái hiện tại vì
`/home/ltht_keep` được giữ lại có chủ đích; có thể chạy hậu kiểm nhiều lần.

## 1. Đọc đúng hai ảnh hiện tại

Ảnh danh sách lớp xác nhận đề tài quản lý user/group; ảnh không có định dạng
file đầu vào hay rubric chi tiết. Định dạng trong dự án là giao ước do mình thiết
kế và cần trình bày rõ khi bảo vệ.

Ảnh terminal cho thấy đã đăng nhập **NetBSD 10.1** thành công bằng:

```sh
ssh -p 2222 nguyenvanhieu@127.0.0.1
```

Port phải đi sau `-p`. Lệnh `ssh 2222 ...` hiểu `2222` là hostname; `ssh 2222 -p
nguyenvanhieu@...` lại đưa tên đăng nhập vào vị trí port. Dấu `$` sau khi đăng
nhập cho biết cần kiểm tra quyền, không được mặc định đang là root.

## 2. Windows / VS Code → GitHub

Bản dự án đã được tạo tại `D:\LTHT`. Dùng PowerShell:

```powershell
Set-Location D:\LTHT
code .
git status
git remote -v
git branch --show-current
git add --renormalize .
git add .
git update-index --chmod=+x main.sh tests/verify.sh
git diff --cached --check
git diff --cached --stat
git commit -m "Implement modular user and group management for NetBSD"
git branch -M main
git push -u origin main
```

Repo ban đầu được kiểm tra là trống; hiện dự án đã được commit và push lên
`main`. Các lệnh trên mô tả quy trình commit/push cho những lần sửa tiếp theo.
Nếu Git yêu cầu danh tính, dùng tên/email thật của mình; nếu GitHub yêu cầu
đăng nhập, hoàn tất luồng đăng nhập của Git trên Windows. Không đưa token vào
mã nguồn hoặc URL remote. `git add --renormalize .` xử lý các tệp đã tracked;
`git add .` đưa các tệp mới vào index theo `.gitattributes`.

`.editorconfig` giúp editor lưu LF; `.gitattributes` quy định nội dung khi Git
checkout. Nếu file script đã bị chép CRLF thủ công, sửa LF trong VS Code rồi lưu
lại. Parser có xử lý CRLF của **file dữ liệu**, nhưng không thể sửa chính một
script đang lỗi cú pháp do CRLF.

Có WSL Ubuntu như môi trường hiện tại thì chạy bộ kiểm tra cách ly:

```powershell
wsl -d Ubuntu-22.04 --exec python3 /mnt/d/LTHT/tests/regression.py
```

Các lệnh kiểm tra tài khoản trong bộ test đều là lệnh giả lập, không thay đổi
tài khoản Windows/WSL. Bộ test dùng lock cố định trong `/tmp`, vì vậy chạy tuần tự
và không chạy cùng một phiên demo thật trên cùng hệ thống.

## 3. Vào NetBSD và tải code

Trong Git Bash hoặc PowerShell:

```sh
ssh -p 2222 nguyenvanhieu@127.0.0.1
```

Trong NetBSD, xác nhận:

```sh
uname -s
uname -r
id
pwd
```

Chọn **một** trong hai cách tải; cần commit đã tồn tại trên GitHub trước.

Nếu có Git:

```sh
git clone -b main https://github.com/vanhieufw/LTHT.git
cd LTHT
chmod +x main.sh tests/verify.sh
```

Nếu không có Git, dùng `ftp` của NetBSD để tải HTTPS:

```sh
ftp -o LTHT-main.tar.gz https://codeload.github.com/vanhieufw/LTHT/tar.gz/refs/heads/main
tar -xzf LTHT-main.tar.gz
cd LTHT-main
chmod +x main.sh tests/verify.sh
```

Ghi lại đường dẫn tuyệt đối bằng `pwd`. Không chạy hai nhánh lệnh tải chồng lên
một bản dự án cũ. `ftp` là tên chương trình; đường truyền ở đây là HTTPS.

## 4. Chuyển sang bản chạy do root kiểm soát

Tạo snapshot VM sạch trước lần demo thay đổi tài khoản. Giả sử bản Git được tải
vào `/home/nguyenvanhieu/LTHT`, dùng:

```sh
su -
id -u
mkdir -p /root/projects
cp -R /home/nguyenvanhieu/LTHT /root/projects/LTHT
chown -R root:wheel /root/projects/LTHT
chmod -R go-w /root/projects/LTHT
cd /root/projects/LTHT
```

`id -u` phải in `0`. Nếu dùng archive, đổi nguồn sao chép sang đường dẫn thật của
`LTHT-main`. Các lệnh này giả định chưa có `/root/projects/LTHT`; khi cập nhật,
chuẩn bị thư mục mới sau khi xem diff thay vì ghi đè tùy tiện lên thư mục cũ.
Nếu `su -` bị từ chối, cần quản trị viên VM cấp quyền đúng chính sách, ví dụ
membership `wheel`; không tự sửa cấu hình đăng nhập khi chưa hiểu lỗi.

Kiểm tra trước khi chạy:

```sh
command -v groupadd groupdel useradd usermod userdel pwhash getent pgrep stat
cat /etc/shells
getent group ltht_dev
getent passwd ltht_hieu
ls -ld /home /var/tmp
sh -n main.sh
for script in lib/*.sh tests/verify.sh; do sh -n "$script" || break; done
```

Các tài khoản/group mẫu nên chưa tồn tại; `/home/ltht_*` cũng phải chưa tồn tại.
Nếu `/home` là symlink trong bản cài của mình, đổi home trong sample sang đường
dẫn thật như `/usr/home/...`, vì dự án chủ động từ chối đường dẫn qua symlink.
Các GID 24010–24013 phải còn trống; có thể đổi cả bốn GID trong sample.

## 5. Kịch bản trình diễn khoảng 5–7 phút

1. **Giới thiệu, 30 giây:** chỉ cây thư mục, đầu vào và luồng parse → dispatch
   → lệnh hệ điều hành → log → hậu kiểm. Giải thích chính sách lỗi cú pháp và lỗi
   runtime khác nhau.
2. **Dry-run, 1 phút:** chạy lệnh sau, chỉ các dòng PLAN và mật khẩu bị che.

   ```sh
   sh main.sh -f examples/sample_tasks.conf -d
   echo $?
   getent passwd ltht_hieu
   ```

   Tài khoản chưa được tạo. Dry-run vẫn tạo log và file tạm; không gọi nó là chế
   độ “không ghi bất cứ thứ gì”.
3. **Thực thi, 1–2 phút:**

   ```sh
   sh main.sh -f examples/sample_tasks.conf
   run_status=$?
   printf 'Exit status: %s\n' "$run_status"
   ```

   Diễn giải số SUCCESS/SKIP/FAIL theo **task**, không theo số lệnh con. Một lần
   `DIR_PERM` có thể gọi ba lệnh nhưng chỉ tăng một task.
4. **Hậu kiểm, 1 phút:**

   ```sh
   sh tests/verify.sh -f examples/sample_tasks.conf
   verify_status=$?
   printf 'Verify status: %s\n' "$verify_status"
   id ltht_hieu
   getent group ltht_dev
   ls -ld /var/tmp/ltht /var/tmp/ltht/team /var/tmp/ltht/dropbox
   ls -ld /home/ltht_keep
   getent passwd ltht_keep
   ```

   `ltht_keep` không còn tài khoản nhưng home vẫn còn; `ltht_remove` và home bị
   xóa. Hậu kiểm kiểm trạng thái cuối, nên không báo lỗi vì user đã bị xóa sau
   khi tạo. SKIP kiểm mật khẩu là chủ ý, không được nói đã xác minh đăng nhập.
5. **Tính lũy đẳng, 30 giây:** dùng phép thử nhỏ sau, tránh replay toàn bộ file
   có home cố ý được giữ lại:

   ```sh
   printf '%s\n' 'GROUP_ADD:ltht_dev:24010' > examples/repeat.conf
   sh main.sh -f examples/repeat.conf
   sh main.sh -f examples/repeat.conf
   ```

   Cả hai lần group đã tồn tại nên SKIP. Replay toàn bộ sample sẽ từ chối tạo
   `ltht_keep` do `/home/ltht_keep` còn lại; muốn chạy lại toàn bộ thì khôi phục
   snapshot sạch. Đây là chính sách tránh nhận nhầm dữ liệu home cũ.
6. **Log, 30 giây:**

   ```sh
   tail -n 30 logs/execution.log
   ```

   Chỉ timestamp, PID, mức độ và kết quả; không dùng `cat` các file password DB
   để trình chiếu hash trước lớp.

Muốn chứng minh lỗi parse không chạy task nào, tạo file riêng:

```sh
printf '%s\n' 'GROUP_ADD:ltht_should_not_exist:24050' 'USER_ADD:wrong:fieldcount' > examples/bad.conf
sh main.sh -f examples/bad.conf
echo $?
getent group ltht_should_not_exist
```

Exit phải là `2`, group không được tạo. Muốn chứng minh phát hiện sai quyền,
sau khi chạy sample hãy đổi mode trong môi trường demo:

```sh
chmod 0770 /var/tmp/ltht/team
sh tests/verify.sh -f examples/sample_tasks.conf
chmod 2770 /var/tmp/ltht/team
sh tests/verify.sh -f examples/sample_tasks.conf
```

## 6. Thay đổi dữ liệu ngay tại phòng thi

Mở sample bằng `vi examples/sample_tasks.conf`, nhấn `i` để sửa, `Esc`, gõ
`:wq` rồi Enter. Dùng user/group mới với prefix `ltht_`, chọn GID trống, group
phải xuất hiện trước user và user/group trước thư mục. Dry-run trước lần chạy thật.
Không thể hứa đọc mọi file text/CSV không có schema; phải xác nhận ý nghĩa cột,
header, separator, password mặc định và chính sách thư mục trước.

### Nếu nhận file hai cột username,groupname

Ví dụ `incoming.csv` không có header:

```text
exam_hieu,exam_dev
exam_bach,exam_qa
```

Cách ít sửa code nhất là chuyển sang giao ước hiện có:

```sh
umask 077
awk -F, '
function trim(s) { sub(/^[ \t]+/,"",s); sub(/[ \t]+$/,"",s); return s }
{ gsub(/\r/, ""); if ($0 ~ /^[ \t]*(#|$)/) next }
NF != 2 { print "Expected exactly two columns at line " NR > "/dev/stderr"; bad=1; next }
{
    user=trim($1); group=trim($2)
    if (length(user)>31 || length(group)>31 || user !~ /^[a-z_][a-z0-9_-]*$/ || group !~ /^[a-z_][a-z0-9_-]*$/) {
        print "Invalid name at line " NR > "/dev/stderr"; bad=1; next
    }
    print "GROUP_ADD:" group ":-"
    print "USER_ADD:" user ":Exam-Demo-2026!:" group ":-:/home/" user ":/bin/sh"
}
END { if (bad) exit 1 }
' incoming.csv > examples/imported.conf
import_status=$?
if [ "$import_status" -eq 0 ]; then
    sh main.sh -f examples/imported.conf -d
fi
```

Chỉ chạy bản chuyển đổi khi `import_status=0`; lỗi ở cuối file có thể để lại bản
output một phần. Lệnh parser chính vẫn kiểm tra lại toàn bộ file. Password trên
là password demo đã công khai; nếu không được phép đặt password chung, phải
thống nhất cách cấp credential với giảng viên. Không tự suy đoán mật khẩu thật.

Nếu giảng viên **yêu cầu sửa trực tiếp `lib/parser.sh`**, chèn đoạn dưới ngay
trước dòng `separator = index(line, ":") ? ":" : ","` trong chương trình AWK.
Các hàm `name_ok`, `trim`, `problem` đã có sẵn. Nhánh này dùng riêng cho buổi
test file hai cột không có header, vẫn giữ hỗ trợ `GROUP_DEL,group`:

```awk
        if (!index(line, ":") && split(line, pair, ",") == 2 &&
            toupper(trim(pair[1])) != "GROUP_DEL") {
            pair_user = trim(pair[1])
            pair_group = trim(pair[2])
            if (!name_ok(pair_user) || !name_ok(pair_group)) {
                problem("invalid names in two-column input")
                next
            }
            printf "%d|GROUP_ADD|%s|\n", NR, pair_group
            printf "%d|USER_ADD|%s|Exam-Demo-2026!|%s||/home/%s|/bin/sh\n", NR, pair_user, pair_group, pair_user
            records += 2
            next
        }
```

Không chèn cả adapter lẫn chuyển đổi vào cùng một luồng. Sau sửa chạy `sh -n
lib/parser.sh`, dry-run rồi mới chạy thật. Verifier dùng cùng parser nên hiểu
cùng adapter. Dòng `username,groupname` sẽ được coi là dữ liệu, vì vậy phải xóa
header hoặc thống nhất một quy tắc header tường minh trước. GID tự chọn giúp
không đoán một dải GID tại phòng thi. Có thể chuẩn bị sẵn đoạn này trong tài
liệu để thao tác nhanh, thay vì thay toàn bộ parser đã được kiểm thử.

## 7. Xử lý lock bị sót

Chỉ làm khi chương trình báo lock có sẵn:

```sh
ls -ld /tmp/ltht_usermgmt.lock
cat /tmp/ltht_usermgmt.lock/pid
```

Đọc PID, rồi dùng số thực tế, ví dụ `ps -p 1234 -o pid,ppid,user,args`. Kiểm tra
cả tiến trình chính và tiến trình con đang làm thay đổi tài khoản. PID có thể
được tái sử dụng nên “PID tồn tại” chưa chứng minh là đúng phiên cũ. Không xóa
lock của tiến trình còn chạy. Sau khi quản trị viên xác nhận lock thực sự stale:

```sh
rm /tmp/ltht_usermgmt.lock/pid
rmdir /tmp/ltht_usermgmt.lock
```

Không dùng `rm -rf` hay tự phá lock sau một khoảng timeout tùy ý. `trap` không
bắt được SIGKILL hoặc mất điện, nên không có cam kết dọn dẹp tuyệt đối.
