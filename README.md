# Sixtwo Stash 1.31

Trình quản lý lịch sử sao chép cho macOS.

macOS 26 trở lên · Apple Silicon

Tìm lại văn bản, bảng, ảnh, video, tệp và liên kết. Ghim những mục cần dùng lại hoặc dán trực tiếp từ bàn phím.

- **Tệp trong Finder** dùng Quick Look để xem nội dung khi định dạng hỗ trợ.
- **Tài liệu trên web** có thể hiện trang Docs, bảng Sheets hoặc bìa Slides và Canva. Mở đúng tab, đợi nội dung hiện ra rồi sao chép địa chỉ. Nếu trang có hộp thoại che nội dung, hãy đóng hộp thoại rồi chép lại.
- **Quyền riêng tư**. Trợ năng hỗ trợ đối chiếu tab và dán. Quyền Ghi màn hình cho phép Sixtwo Stash lấy vùng tài liệu từ cửa sổ đã đối chiếu. Ảnh thu nhỏ tài liệu được lưu cục bộ theo lịch sử. Với tệp nhạy cảm, kiểm tra cả tùy chọn giữ bản sao ảnh và video trong phần Quyền riêng tư.

Ghi nhận mã nguồn [Pesty](https://github.com/momenbasel/pesty) theo [giấy phép MIT](LICENSE) và [nguồn biểu tượng](Sources/Stash/SiteIcons/Sources.txt).

## Kéo ảnh

Kéo thẻ ảnh ra phía ngoài dải thẻ để thả vào ứng dụng nhận ảnh hoặc tệp PNG. Kéo dọc theo dải để sắp xếp lại. Nhấn Esc để hủy.

## Dán nhiều mục

Mở Sixtwo Stash từ ứng dụng đích. Giữ ⌘ và bấm từng thẻ, hoặc giữ Shift để chọn một dải. Nhấn Return, ⌘V hoặc bấm đúp một thẻ đã chọn. Một thẻ chứa nhiều tệp từ Finder cũng có thể dán cả nhóm.

- **Word** nhận các ảnh trong cùng một lần dán và giữ từng ảnh riêng để chỉnh sửa. Với nhóm trên 100 ảnh, vượt 48 MiB dữ liệu ảnh hoặc có định dạng không chuyển được, Sixtwo Stash chuyển sang cách dán từng mục khi có Trợ năng.
- **PowerPoint** có thể đặt nhiều video chồng lên nhau. Bấm vào vùng trống trên slide trước khi dán, rồi kéo video trên cùng sang bên để sắp xếp.
- Với **Codex**, Sixtwo Stash gửi lần lượt từng mục khi đã có quyền Trợ năng. Giữ nguyên ô nhập trong khi dán. Nếu chuyển ứng dụng hoặc sao chép nội dung khác, Sixtwo Stash dừng chuỗi dán. Khi thiếu quyền, Sixtwo Stash chuyển cả nhóm dưới dạng danh sách tệp. Số mục và định dạng nhận được tùy ứng dụng đích.

## Cài đặt

Mở DMG, nhấp đúp biểu tượng ứng dụng trên phím sáng ở giữa. Bộ cài sẽ đóng bản đang chạy, cài Sixtwo Stash vào Applications rồi mở ứng dụng. Bản phát hành ký bằng Apple Development, chưa được Apple công chứng. macOS có thể yêu cầu cấp lại quyền khi thay bản.

## Biên dịch từ mã nguồn

Dùng bộ công cụ Swift có SDK macOS 26 trở lên. Chạy `./build.sh` để tạo `Sixtwo Stash.app`. Cài `dmgbuild==2.0.0` trong môi trường Python rồi chạy `./build.sh --dmg` để đóng gói.

Chạy `cd SixtwoArtwork && swift Hardware.swift /tmp/SixtwoIcons` để xuất lại bộ icon từ ảnh gốc.
