# CopyPaste App

Trình quản lý lịch sử sao chép cho macOS.

[**Tải CP-1.20.dmg**](https://github.com/Dongthanhdat3/CopyPasteApp/releases/download/v1.20/CP-1.20.dmg) · macOS 26 trở lên · Apple Silicon

Tìm lại văn bản, bảng, ảnh, video, tệp và liên kết. Ghim những mục cần dùng lại hoặc dán trực tiếp từ bàn phím.

- **Tệp trong Finder** dùng Quick Look để xem nội dung khi định dạng hỗ trợ.
- **Tài liệu trên web** có thể hiện trang Docs, bảng Sheets hoặc bìa Slides và Canva. Mở đúng tab, đợi nội dung hiện ra rồi sao chép địa chỉ. Nếu trang có hộp thoại che nội dung, hãy đóng hộp thoại rồi chép lại.
- **Quyền riêng tư**. Trợ năng hỗ trợ đối chiếu tab và dán. Quyền Ghi màn hình cho phép CP lấy vùng tài liệu từ cửa sổ đã đối chiếu. Ảnh thu nhỏ tài liệu được lưu cục bộ theo lịch sử. Với tệp nhạy cảm, kiểm tra cả tùy chọn giữ bản sao ảnh và video trong phần Quyền riêng tư.

CP phát triển từ [Pesty](https://github.com/momenbasel/pesty). Xem [giấy phép MIT](LICENSE) và [nguồn biểu tượng](Sources/Pesty/SiteIcons/Sources.txt).

## Cài đặt

Mở DMG và kéo CP vào Applications. Bản này ký cục bộ, chưa được Apple công chứng. macOS có thể yêu cầu cấp lại quyền khi thay bản.

## Biên dịch từ mã nguồn

Dùng bộ công cụ Swift có SDK macOS 26 trở lên. Chạy `./build.sh` để tạo `CP.app`. Nếu đã cài `dmgbuild`, chạy `./build.sh --dmg` để đóng gói.

## Kiểm tra bản tải xuống

Chạy `shasum -a 256 CP-1.20.dmg` trong thư mục chứa tệp và so sánh với giá trị dưới đây.

```
ac27a8fa174a050866e35cfdb884f72d7ad1aa6e7556d7a19ef13fcaf9bed884
```
