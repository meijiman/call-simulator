# Call Simulator

Ứng dụng iOS mô phỏng cuộc gọi đến/đi để kiểm tra đường audio khi iPhone kết nối với Head Unit qua Bluetooth hoặc Apple CarPlay. Ứng dụng không cần SIM và không thực hiện cuộc gọi qua mạng.

## Tính năng

- Cuộc gọi đi qua giao diện CallKit của iOS.
- Giả lập cuộc gọi đến ngay lập tức hoặc sau 5 giây.
- Audio hai chiều ở chế độ `voiceChat`, cho phép iOS chọn route Bluetooth/CarPlay.
- Phát test tone ở đầu nhận và hiển thị mức microphone để kiểm tra cả hai chiều.
- Chọn route audio bằng bảng route chuẩn của iOS.
- Mute, speaker và kết thúc cuộc gọi.

## Chạy thử

1. Mở `CallSimulator.xcodeproj` bằng Xcode.
2. Chọn Development Team và đổi Bundle Identifier nếu cần.
3. Build lên **iPhone thật**. CallKit và Bluetooth/CarPlay audio không thể được kiểm thử đầy đủ trên Simulator.
4. Cho phép microphone và notification khi được hỏi.
5. Kết nối iPhone với Head Unit, mở app, sau đó chọn cuộc gọi đến hoặc đi.

## Giới hạn nền tảng

- Đây là cuộc gọi VoIP cục bộ được trình bày qua CallKit, không phải cuộc gọi cellular; iOS không cho ứng dụng bên thứ ba giả mạo cuộc gọi SIM.
- Không có remote peer. Test tone đóng vai audio từ đầu bên kia, còn đồng hồ microphone xác nhận đường uplink.
- Audio route do iOS quyết định. Với CarPlay, app có thể route audio khi đang chạy trên điện thoại, nhưng không thể cung cấp UI CarPlay nếu chưa được Apple cấp CarPlay entitlement.
- Incoming call khi app đã bị force-quit cần VoIP push server (PushKit). Bản này chủ động mô phỏng từ trong app hoặc local notification.

## Kiến trúc

- `CallManager`: CallKit transactions và trạng thái cuộc gọi.
- `AudioController`: `AVAudioSession` + `AVAudioEngine`, test tone và đo microphone.
- SwiftUI: màn hình điều khiển và trạng thái route hiện tại.
