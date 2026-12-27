# CopyPaste App · CP 1.22

CP lưu lịch sử sao chép trên Mac để bạn có thể lấy lại nội dung đã chép trước đó ngay trong ứng dụng đang dùng. Khi soạn báo cáo, bạn có thể chép một bảng từ Excel, vài ảnh từ Finder và đường dẫn tài liệu, rồi mở CP trong Word để chọn những mục cần dán.

## Tìm và sắp xếp nội dung

- Mở bảng bằng phím tắt hoặc từ thanh menu. Tìm theo từ khóa, lọc theo ứng dụng nguồn hoặc chọn loại nội dung như văn bản, văn bản định dạng, bảng, liên kết, ảnh, video và tệp.
- Nhận diện tài liệu qua tên và ảnh xem trước. CP dùng Quick Look cho tệp được hỗ trợ trong Finder. Với Google Docs, Sheets, Slides và Canva, CP có thể lấy ảnh từ tab đang mở khi xác định được đúng tài liệu và có quyền ghi màn hình.
- Ghim các mục thường dùng vào bảng riêng, đổi tên thẻ và kéo thả để sắp xếp. Bạn cũng có thể xem trước, chỉnh sửa văn bản và chia sẻ nội dung.

## Dán vào ứng dụng đang dùng

Chọn một thẻ bằng phím mũi tên rồi nhấn Return. Để chọn nhiều mục rời nhau, giữ ⌘ khi bấm từng thẻ. Giữ Shift để chọn một dải. Bạn cũng có thể dùng phím tắt đánh số trên thẻ để dán nhanh.

CP giữ thứ tự các mục đã chọn, hỗ trợ dán nhiều ảnh riêng trong Word và chuyển cả nhóm tệp từ Finder. Ứng dụng đích quyết định định dạng được nhận. Với văn bản, bạn có thể giữ định dạng gốc, dán chữ thuần, làm sạch định dạng hoặc chuyển sang Markdown.

## Lịch sử và quyền riêng tư

- Chọn giới hạn lịch sử, loại trừ ứng dụng nhạy cảm, tạm dừng ghi nhận hoặc bỏ qua nội dung tạm thời.
- Bật giữ bản sao ảnh và video từ Finder nếu bạn cần dán lại sau khi tệp gốc bị di chuyển. Có thể nhận nội dung từ thiết bị Apple ở gần và bật đồng bộ lịch sử qua iCloud Drive.
- Quyền Trợ năng cho phép CP dán trực tiếp. Khi chưa cấp quyền, dùng ⌘V trong ứng dụng đích.

Trong Cài đặt, bạn có thể đổi phím tắt, màu thẻ, nền Liquid Glass, âm thanh và tùy chọn mở khi đăng nhập.

[**Tải CP-1.22.dmg**](https://github.com/Dongthanhdat3/CopyPasteApp/releases/download/v1.22/CP-1.22.dmg) · macOS 26 trở lên · Apple Silicon

## Cài đặt

Mở DMG và kéo CP vào Applications. Bản này ký cục bộ, chưa được Apple công chứng. macOS có thể yêu cầu cấp lại quyền khi thay bản.

## Biên dịch từ mã nguồn

Dùng bộ công cụ Swift có SDK macOS 26 trở lên. Chạy `./build.sh` để tạo `CP.app`. Nếu đã cài `dmgbuild`, chạy `./build.sh --dmg` để đóng gói.

## Kiểm tra bản tải xuống

Chạy `shasum -a 256 CP-1.22.dmg` trong thư mục chứa tệp và so sánh với giá trị dưới đây.

```
a56af842b55c3200448ac7aba17b27703de50d31bc44c2151deac324592fc616
```
