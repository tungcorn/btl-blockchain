# Giải thích từng dòng `test/Crowdfunding.evm.test.js` — Phần của Ngô Quang Tùng (TV2)

> **File gốc đối chiếu:** [`test/Crowdfunding.evm.test.js`](../test/Crowdfunding.evm.test.js)  
> **Phạm vi gồm:** Phần khởi tạo dùng chung (`L1–28`), Nhóm 1 (`L37–72`), **Nhóm 3 — Trọng tâm (`L170–252`)**, Test rollback `claim` (`L377–411`), và Nhóm 7 `CrowdfundingFactory` (`L548–619`).

---

## Hướng dẫn chạy trên Terminal

Mở **Terminal** trong VS Code (`Ctrl + ~`) hoặc PowerShell, di chuyển vào thư mục dự án:

```powershell
cd D:\Hoc\BlockChain\BTL\lab02-crowdfunding-smart-contract
```

Chọn 1 trong các lệnh dưới đây tùy tình huống thầy hỏi:

1. **Chạy 3 test tiêu biểu của phần TV2** *(nhanh nhất khi bảo vệ — ra `3 passing`)*:
   ```powershell
   npx hardhat test test/Crowdfunding.evm.test.js --grep "TV2: đủ goal|Người lạ claim|claim hợp lệ TẠI"
   ```
2. **Chạy toàn bộ 18 test thuộc phần bạn** *(Nhóm 1 + Nhóm 3 `claim` + Test rollback + Nhóm 7 `Factory` — ra `18 passing`)*:
   ```powershell
   npx hardhat test test/Crowdfunding.evm.test.js --grep "1\. Khởi tạo|3\. Vòng đời THÀNH CÔNG|TV2: claim lỗi rollback|7\. CrowdfundingFactory"
   ```
3. **Chạy riêng 1 nhóm hoặc 1 test cụ thể khi thầy hỏi sâu:**
   - Chỉ chạy Nhóm 3 (`claim` — 7 test):
     ```powershell
     npx hardhat test test/Crowdfunding.evm.test.js --grep "3\. Vòng đời THÀNH CÔNG"
     ```
   - Chỉ chạy test rollback `RejectingReceiver`:
     ```powershell
     npx hardhat test test/Crowdfunding.evm.test.js --grep "TV2: claim lỗi rollback"
     ```
   - Chỉ chạy Nhóm 7 (`CrowdfundingFactory` — 5 test):
     ```powershell
     npx hardhat test test/Crowdfunding.evm.test.js --grep "7\. CrowdfundingFactory"
     ```
4. **Chạy toàn bộ 41 test EVM của cả nhóm:**
   ```powershell
   npm run test:evm
   ```

---

## 0. Từ điển cú pháp Hardhat / Chai (đọc trước 1 phút)

| Cú pháp trong file test | Nghĩa là gì? |
| :--- | :--- |
| `1n`, `0n`, `86400n` | Kiểu **BigInt** trong JS (có chữ `n` ở cuối) dùng để chứa số `uint256` lớn như `wei` mà không bị mất độ chính xác. |
| `ethers.parseEther("10")` | Đổi `"10"` ETH thành `10 * 10^18` wei (`BigInt`). |
| `campaign.connect(alice)` | Đóng vai ví `alice` để gửi giao dịch (trong Solidity, `msg.sender` lúc này là `alice.address`). |
| `await expect(...).to.be.revertedWithCustomError(c, "X")` | Khẳng định giao dịch **phải thất bại** và trả về đúng Custom Error `X()` của hợp đồng `c`. |
| `await expect(...).to.emit(c, "Claim").withArgs(...)` | Khẳng định giao dịch **thành công** và phát ra sự kiện `Claim` với đúng các tham số kèm theo. |
| `helpers.time.setNextBlockTimestamp(t)` | Đặt đồng hồ cho **block kế tiếp** (khi gọi 1 giao dịch ngay sau đó như `claim()` hoặc `refund()`). |
| `helpers.time.increaseTo(t)` | Tua đồng hồ tới mốc `t` **và tự mine ngay 1 block mới** (bắt buộc phải mine block thì hàm đọc `state()` mới thấy thời gian mới). |

---

## 1. Khởi tạo thư viện & Hàm dùng chung (`L1–28`)

| Dòng | Code | Giải thích từng dòng |
| :--- | :--- | :--- |
| `L1` | `const { expect } = require("chai");` | Nạp hàm `expect(...)` của thư viện Chai để viết các câu kiểm tra đúng/sai. |
| `L2` | `const { ethers } = require("hardhat");` | Nạp Ethers.js tích hợp sẵn trong Hardhat để deploy và gọi hàm hợp đồng. |
| `L3` | `const helpers = require("@nomicfoundation/hardhat-network-helpers");` | Nạp bộ công cụ điều khiển đồng hồ/block trên mạng Hardhat cục bộ. |
| `L5` | `const ONE = ethers.parseEther("1");` | Hằng số `1 ETH` tính bằng wei (`10^18` wei) cho gọn khi viết test. |
| `L6` | `const DAY = 86400n;` | Hằng số `1 ngày` = `86.400` giây (kiểu `BigInt`). |
| `L18` | `async function deployCampaign(goalEth = "10", durationSec = 7n * DAY)` | Hàm tiện ích triển khai nhanh 1 chiến dịch mới (mặc định goal `10 ETH`, hạn `7 ngày`). |
| `L19` | `const [creator, alice, bob, charlie, hacker] = await ethers.getSigners();` | Lấy 5 tài khoản ví test mở khóa sẵn từ Hardhat; ví đầu tiên (`creator`) mặc định dùng để deploy. |
| `L20` | `const Factory = await ethers.getContractFactory("Crowdfunding");` | Lấy khuôn mẫu bytecode + ABI của hợp đồng `Crowdfunding`. |
| `L21–25` | `const campaign = await Factory.deploy(creator.address, ethers.parseEther(goalEth), durationSec);` | Gửi giao dịch deploy `Crowdfunding` với 3 tham số truyền vào `constructor`. |
| `L26` | `await campaign.waitForDeployment();` | Chờ block xác nhận triển khai hợp đồng hoàn tất. |
| `L27` | `return { campaign, creator, alice, bob, charlie, hacker };` | Trả về thực thể hợp đồng và 5 ví để các bài test dùng lại. |

---

## 2. Nhóm 1: Khởi tạo & Validation constructor (`L37–72`)

### Test 1.1 (`L38–45`): Khởi tạo hợp lệ
- `L39`: Deploy chiến dịch mục tiêu `10 ETH`, thời lượng `7 ngày`.
- `L40`: Kiểm tra `creator()` trên contract đúng bằng `creator.address`.
- `L41`: Kiểm tra `goal()` đúng bằng `10 ETH` (tính theo wei).
- `L42`: Kiểm tra khoảng thời gian `endAt() - startAt()` đúng bằng `7 ngày` (`7n * DAY`).
- `L43`: Kiểm tra `state()` trả về `0n` (`Active`).
- `L44`: Kiểm tra `timeLeft()` vẫn lớn hơn `6 ngày`.

### Test 1.2 (`L47–51`): Chặn `goal = 0`
- `L48`: Lấy factory của `Crowdfunding`.
- `L49–50`: Thử deploy với `_goal = 0n` $\rightarrow$ bắt buộc phải revert với lỗi `GoalCannotBeZero`.

### Test 1.3 (`L53–57`): Chặn `duration = 0`
- `L54–56`: Thử deploy với `_durationSeconds = 0n` $\rightarrow$ bắt buộc phải revert với lỗi `InvalidDuration`.

### Test 1.4 (`L59–63`): Chặn `duration > 365 ngày`
- `L60–62`: Thử deploy với thời lượng `365 ngày + 1 giây` (vượt đúng 1 giây ở biên trên) $\rightarrow$ bắt buộc revert `InvalidDuration`.

### Test 1.5 (`L65–71`): Truyền `address(0)` tự lấy `msg.sender`
- `L66`: Lấy ví `alice` (bỏ qua ví `creator` ở vị trí đầu bằng dấu `,`).
- `L67–68`: Dùng ví `alice` (`.connect(alice)`) deploy và cố tình truyền `_creator = ethers.ZeroAddress` (`address(0)`).
- `L69–70`: Chờ deploy xong và kiểm tra `c.creator()` tự động gán thành `alice.address`.

---

## 3. Nhóm 3: Vòng đời THÀNH CÔNG (`claim`) (`L170–252`) — **TRỌNG TÂM CỦA BẠN**

### Test 3.1 (`L171–180`): Chuyển trạng thái `Successful` $\rightarrow$ `Claimed`
- `L172`: Deploy chiến dịch mục tiêu `10 ETH`, hạn `1 ngày`.
- `L173`: `alice` góp đủ `10 ETH`.
- `L174`: Tua đồng hồ qua `endAt + 1` **và mine block** (`increaseTo`).
- `L175`: Đọc `state()` thấy chuyển sang `1n` (`Successful`).
- `L176`: `creator` gọi `claim()` rút quỹ.
- `L177`: Đọc `state()` thấy chuyển sang `3n` (`Claimed`).
- `L178`: Cờ `claimed()` chuyển thành `true`.
- `L179`: Số dư ETH thực tế của hợp đồng (`ethers.provider.getBalance`) giảm về `0n`.

### Test 3.2 (`L182–198`) — **[Test tiêu biểu 1 của TV2]**: Đủ goal nhưng claim tại `endAt - 1` vẫn bị chặn
- `L188`: Deploy chiến dịch mục tiêu `1 ETH`, hạn `1 ngày`.
- `L189`: `alice` góp đủ `1 ETH` (đạt 100% mục tiêu ngay lập tức).
- `L190`: Đặt timestamp của block kế tiếp là `endAt - 1` (trước hạn đúng 1 giây).
- `L191–192`: `creator` gọi `claim()` $\rightarrow$ bị chặn với lỗi `CampaignActive`.
- `L193`: `state()` vẫn là `0n` (`Active`) vì chưa qua hạn.
- `L194`: `timeLeft()` còn đúng `1` giây.
- `L195–197`: Cờ `claimed()` vẫn `false`, tổng sổ sách `pledged()` vẫn `1 ETH`, tiền trong contract vẫn giữ nguyên `1 ETH`.

### Test 3.3 (`L200–207`): Chặn claim lần 2
- `L201–203`: Deploy `1 ETH`, `alice` góp `1 ETH`, tua qua `endAt + 1`.
- `L204`: `creator` gọi `claim()` lần 1 thành công.
- `L205–206`: `creator` gọi `claim()` lần 2 $\rightarrow$ bị chặn với lỗi `AlreadyClaimed`.

### Test 3.4 (`L209–219`) — **[Test tiêu biểu 2 của TV2]**: Chặn người lạ claim
- `L214–216`: Deploy `10 ETH`, `alice` góp `11 ETH`, đặt thời gian sau hạn `endAt + 1`.
- `L217–218`: Ví `hacker` (không phải `creator`) gọi `claim()` $\rightarrow$ `onlyCreator` chặn ngay từ đầu bằng lỗi `Unauthorized`.

### Test 3.5 (`L221–230`): Góp vượt mục tiêu (`11 ETH` vs goal `10 ETH`)
- `L223–225`: Deploy `10 ETH`, `alice` góp `11 ETH`, qua hạn `endAt + 1`.
- `L226–228`: `creator` gọi `claim()` $\rightarrow$ phát sự kiện `Claim` với đủ `11 ETH` (`address(this).balance`), không cắt lại ở mức `10 ETH`.
- `L229`: Số dư contract về `0n`.

### Test 3.6 (`L232–238`): Đã thành công thì không được `refund`
- `L233–235`: Deploy `10 ETH`, `alice` góp `11 ETH`, qua hạn `endAt + 1`.
- `L236–237`: `alice` thử gọi `refund()` $\rightarrow$ bị chặn với lỗi `GoalAlreadyReached`.

### Test 3.7 (`L240–251`) — **[Test tiêu biểu 3 của TV2]**: Biên thời gian tại đúng giây `endAt`
- `L245–246`: Deploy `1 ETH`, `alice` góp `1 ETH`.
- `L247`: Đặt timestamp của block kế tiếp bằng **đúng `endAt`** (`block.timestamp == endAt`).
- `L248–250`: `creator` gọi `claim()` $\rightarrow$ điều kiện `block.timestamp < endAt` là **sai**, nên `claim()` hợp lệ ngay lập tức và phát sự kiện `Claim(creator.address, 1 ETH)`.

---

## 4. Test hỏi sâu: `claim` lỗi chuyển ETH $\rightarrow$ rollback & retry (`L377–411`)

### Giai đoạn chuẩn bị (`L382–390`)
- `L382–384`: Lấy ví `alice` và deploy hợp đồng test `RejectingReceiver` (mặc định ban đầu bật chế độ từ chối nhận ETH).
- `L385–388`: Deploy `Crowdfunding` với **chủ dự án chính là địa chỉ của `RejectingReceiver`** (`goal = 1 ETH`, `1 ngày`).
- `L389–390`: `alice` góp `1 ETH`, tua đồng hồ tới đúng `endAt`.

### Giai đoạn 1 — Chuyển ETH thất bại (`L393–400`)
- `L393–394`: `receiver` gọi `claim()` $\rightarrow$ lệnh `.call` gửi 1 ETH bị `RejectingReceiver` từ chối $\rightarrow$ `claim()` revert `TransferFailed`.
- `L395–396`: Do giao dịch revert, biến `claimed` được EVM **rollback về `false`**, `state()` vẫn là `1n` (`Successful`).
- `L397–400`: Sổ sách `pledged`, `pledgedAmount[alice]` vẫn còn `1 ETH`; tiền nằm nguyên `1 ETH` trong `Crowdfunding`, ví `receiver` vẫn `0n`.

### Giai đoạn 2 — Sửa ví nhận & rút lại (`L403–410`)
- `L403`: Gọi `receiver.setRejectEther(false)` để tắt chế độ chặn ETH.
- `L404–405`: `receiver` gọi lại `claim()` lần nữa $\rightarrow$ rút thành công `1 ETH` và phát sự kiện `Claim`.
- `L406–410`: Cờ `claimed()` thành `true`, `state()` thành `3n` (`Claimed`), `pledged()` vẫn giữ `1 ETH` (sổ sách lịch sử không bị xóa), số dư contract về `0n` và `receiver` nhận đủ `1 ETH`.

---

## 5. Nhóm 7: `CrowdfundingFactory` (`L548–619`) — Phần hỏi sâu

### Hàm tiện ích `deployFactory()` (`L550–556`)
- `L551–555`: Lấy ví `alice`, `bob` và deploy một hợp đồng `CrowdfundingFactory` mới.

### Test 7.1 (`L558–572`): `createCampaign` tạo hợp đồng thật và đúng chủ dự án
- `L559–563`: `alice` gọi `factory.createCampaign(5 ETH, 3 ngày)` $\rightarrow$ khẳng định phát ra sự kiện `CampaignCreated`.
- `L564–566`: `totalCampaigns()` tăng lên `1n`; mảng `getCampaignsByCreator(alice.address)` có độ dài `1`.
- `L568–571`: Kết nối vào địa chỉ vừa tạo (`ethers.getContractAt("Crowdfunding", list[0])`) và kiểm tra `goal == 5 ETH`, **`creator == alice.address`** (chứng minh không bị nhầm thành địa chỉ Factory), và `endAt - startAt == 3 ngày`.

### Test 7.2 (`L574–584`): Phân trang `getCampaigns(offset, limit)`
- `L576–578`: Tạo 5 chiến dịch liên tiếp (`0, 1, 2, 3, 4`).
- `L579–583`: Gọi `getCampaigns(1, 2)` (bỏ qua phần tử 0, lấy 2 phần tử) $\rightarrow$ kiểm tra đúng độ dài `2` và khớp với phần tử `all[1]`, `all[2]`.

### Test 7.3 (`L586–590`): Khi `offset >= total`
- `L588–589`: Nhà máy chưa có chiến dịch nào (`total = 0`), gọi `getCampaigns(99, 10)` $\rightarrow$ trả mảng rỗng độ dài `0` (không bị revert).

### Test 7.4 (`L592–606`): Giới hạn trần `MAX_PAGE_SIZE = 100`
- `L594–596`: Tạo **101** chiến dịch (nhiều hơn mức trần 100 để phân biệt việc cắt theo `100` với việc hết mảng).
- `L598–600`: Gọi `getCampaigns(0, 150)` (đòi 150 phần tử) $\rightarrow$ bị cắt xuống còn đúng `100`.
- `L601–602`: Gọi trang tiếp theo `getCampaigns(100, 150)` $\rightarrow$ lấy nốt `1` chiến dịch thứ 101.
- `L603–605`: Đối chiếu phần tử cuối trang 1 (`page[99]`) khớp `deployedCampaigns(99)`, phần tử trang 2 (`tail[0]`) khớp `deployedCampaigns(100)`, và `MAX_PAGE_SIZE()` đúng bằng `100n`.

### Test 7.5 (`L608–619`): Các chiến dịch độc lập hoàn toàn
- `L610–614`: `alice` tạo chiến dịch `c1`, `bob` tạo chiến dịch `c2`.
- `L615–618`: `alice` góp `1 ETH` vào `c1` $\rightarrow$ kiểm tra `c1.pledged()` tăng lên `1 ETH`, còn `c2.pledged()` vẫn `0n` và `c1.pledgedAmount(bob.address)` vẫn `0n`.
