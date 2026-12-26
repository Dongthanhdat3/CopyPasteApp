import AppKit
import ScreenCaptureKit

@MainActor final class DocumentWindowPicker: NSObject, SCContentSharingPickerObserver {
  static let shared = DocumentWindowPicker()
  private var target: ClipItem?

  func choose(_ item: ClipItem) {
    guard target == nil else { return }
    target = item
    let picker = SCContentSharingPicker.shared
    var options = SCContentSharingPickerConfiguration()
    options.allowedPickerModes = [.singleWindow]
    options.allowsChangingSelectedContent = false
    picker.defaultConfiguration = options
    picker.add(self)
    picker.isActive = true
    picker.present(using: .window)
  }

  private func close() {
    target = nil
    SCContentSharingPicker.shared.remove(self)
    SCContentSharingPicker.shared.isActive = false
  }

  private func failure() {
    let alert = NSAlert()
    alert.messageText = "Chưa tạo được ảnh xem trước"
    alert.informativeText = "Mở đúng tab tài liệu trong trình duyệt, giữ tab đó ở phía trước và thử lại. CP cần quyền Trợ năng để đối chiếu địa chỉ."
    alert.runModal()
  }

  nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
    Task { @MainActor in
      guard let item = target else { return }
      let ok = await BrowserSubject.pickedPreview(filter, item: item)
      close()
      if ok { AppController.shared.showBar(immediate: true) } else { failure() }
    }
  }
  nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
    Task { @MainActor in close() }
  }
  nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
    Task { @MainActor in close(); failure() }
  }
}
