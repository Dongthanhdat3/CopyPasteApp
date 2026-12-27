# CopyPaste App

Trình quản lý lịch sử sao chép cho macOS.

[**Tải CP-1.22.dmg**](https://github.com/Dongthanhdat3/CopyPasteApp/releases/download/v1.22/CP-1.22.dmg) · macOS 26 trở lên · Apple Silicon

Tìm lại văn bản, bảng, ảnh, video, tệp và liên kết. Ghim những mục cần dùng lại hoặc dán trực tiếp từ bàn phím.

- **Tệp trong Finder** dùng Quick Look để xem nội dung khi định dạng hỗ trợ.
- **Tài liệu trên web** có thể hiện trang Docs, bảng Sheets hoặc bìa Slides và Canva. Mở đúng tab, đợi nội dung hiện ra rồi sao chép địa chỉ. Nếu trang có hộp thoại che nội dung, hãy đóng hộp thoại rồi chép lại.
- **Quyền riêng tư**. Trợ năng hỗ trợ đối chiếu tab và dán. Quyền Ghi màn hình cho phép CP lấy vùng tài liệu từ cửa sổ đã đối chiếu. Ảnh thu nhỏ tài liệu được lưu cục bộ theo lịch sử. Với tệp nhạy cảm, kiểm tra cả tùy chọn giữ bản sao ảnh và video trong phần Quyền riêng tư.

CP phát triển từ [Pesty](https://github.com/momenbasel/pesty). Xem [giấy phép MIT](LICENSE) và [nguồn biểu tượng](Sources/Pesty/SiteIcons/Sources.txt).

## Dán nhiều mục

Mở CP từ ứng dụng đích. Giữ ⌘ và bấm từng thẻ, hoặc giữ Shift để chọn một dải. Nhấn Return, ⌘V hoặc bấm đúp một thẻ đã chọn. Một thẻ chứa nhiều tệp từ Finder cũng có thể dán cả nhóm.

- **Word** nhận các ảnh trong cùng một lần dán và giữ từng ảnh riêng để chỉnh sửa. Với nhóm trên 100 ảnh, vượt 48 MiB dữ liệu ảnh hoặc có định dạng không chuyển được, CP chuyển sang cách dán từng mục khi có Trợ năng.
- **PowerPoint** có thể đặt nhiều video chồng lên nhau. Bấm vào vùng trống trên slide trước khi dán, rồi kéo video trên cùng sang bên để sắp xếp.
- Với **Codex**, CP gửi lần lượt từng mục khi đã có quyền Trợ năng. Giữ nguyên ô nhập trong khi dán. Nếu chuyển ứng dụng hoặc sao chép nội dung khác, CP dừng chuỗi dán. Khi thiếu quyền, CP chuyển cả nhóm dưới dạng danh sách tệp. Số mục và định dạng nhận được tùy ứng dụng đích.

## Cài đặt

Mở DMG và kéo CP vào Applications. Bản này ký cục bộ, chưa được Apple công chứng. macOS có thể yêu cầu cấp lại quyền khi thay bản.

## Biên dịch từ mã nguồn

Dùng bộ công cụ Swift có SDK macOS 26 trở lên. Chạy `./build.sh` để tạo `CP.app`. Nếu đã cài `dmgbuild`, chạy `./build.sh --dmg` để đóng gói.

## Kiểm tra bản tải xuống

Chạy `shasum -a 256 CP-1.22.dmg` trong thư mục chứa tệp và so sánh với giá trị dưới đây.

```
a56af842b55c3200448ac7aba17b27703de50d31bc44c2151deac324592fc616
```
