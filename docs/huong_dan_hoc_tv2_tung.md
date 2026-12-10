# Lộ trình học từ Báo cáo DOCX đến Code — Ngô Quang Tùng (TV2)

> **Bối cảnh:** Thầy chủ yếu mở laptop hỏi trực tiếp vào **code phần bạn làm** và **những gì ghi trong báo cáo**.  
> **Phạm vi cốt lõi của bạn (TV2):** **Điều kiện giải ngân thành công (`claim`)**, **máy trạng thái (`state`)**, **kiến trúc Factory** và **tích hợp Web3/Sandbox**.  
> **Tài liệu gốc đối chiếu:** [`btl-blockchain-final.docx`](btl-blockchain-final.docx), [`kien_thuc_tv2_tung.md`](kien_thuc_tv2_tung.md), [`huong_dan_noi_tung_viet.md`](huong_dan_noi_tung_viet.md).

---

## Tổng quan 5 bước ôn tập (~75 phút)

1. **Bước 1 — Lấy khung từ `.docx` (10 phút):** Chỉ đọc các bảng/hình cốt lõi trong [`btl-blockchain-final.docx`](btl-blockchain-final.docx), **không học thuộc Chương 1–2**.
2. **Bước 2 — Đọc thẳng code đã comment tiếng Việt (35 phút):** Đối chiếu từng bảng trong `.docx` vào đúng hàm và số dòng trong Solidity / JS.
3. **Bước 3 — Luyện phản xạ "Thử phá code" & chạy test EVM (15 phút):** Nắm 3 lệnh chạy terminal và biết nếu sửa 1 dòng thì test nào đỏ.
4. **Bước 4 — Demo Web trên tab `Mô phỏng` (Sandbox) & Trả lời thầy (5 phút):** Tập bấm kịch bản 3 bước và trả lời đúng ranh giới Sandbox vs Solidity.
5. **Bước 5 — Khớp lại phần mở đầu & số liệu (10 phút):** Nắm đúng các con số khi thay nhóm trưởng giới thiệu chung.

---

## Bước 1: Lấy khung từ `btl-blockchain-final.docx` (10 phút)

Mở [`btl-blockchain-final.docx`](btl-blockchain-final.docx) và đi thẳng tới **6 điểm neo** sau (bỏ qua phần lý thuyết dài dòng):

| Mục / Bảng / Hình trong `.docx` | Trang | Cần nắm ý gì? |
| :--- | :---: | :--- |
| **Bảng 1.2** *(Phân công công việc)* | 5 | Luận điểm chính của bạn: chứng minh 4 điều kiện giải ngân, đối chiếu số dư thực tế với sổ sách, Factory & Web3. |
| **Mục 2.2 & Hình 2.2** | 8, 13 | Tại sao dùng `uint64`, `immutable`, `Custom Errors`; luồng `Ethers.js v6` + MetaMask (`eth_call` đọc vs `tx.wait()` ghi). |
| **Hình 3.2 & Bảng 3.1** *(Máy trạng thái)* | 15–16 | 4 trạng thái (`Active`, `Successful`, `Failed`, `Claimed`). Điểm chốt: đủ goal trước hạn vẫn `Active` và `claim()` bị chặn `CampaignActive`. |
| **Bảng 3.2 & Bảng 3.3** *(Biến, lỗi, hàm)* | 17–18 | Vai trò các biến `immutable`, cờ `claimed`, `onlyCreator`, `claim()`, `state()` và quy tắc giữ sổ sách lịch sử. |
| **Bảng 3.5** *(Đối chiếu trước/sau)* | 21 | Đọc thuộc **3 ca EVM của Ngô Quang Tùng**: (1) `endAt - 1` chặn `CampaignActive`; (2) người lạ chặn `Unauthorized`; (3) `endAt` rút thành công về `0` (sổ sách giữ nguyên). |
| **Bảng 3.7** *(Orbit Sandbox)* | 23 | Kịch bản demo của Tùng: `10/10 ETH` ở `6,9 ngày` vẫn khóa $\rightarrow$ sang `7,0 ngày`, ví thường bị chặn, Creator mới rút được. |

---

## Bước 2: Đọc code đối chiếu từ `.docx` (35 phút)

Mở sẵn đúng **4 tab** trong editor; toàn bộ các đoạn của bạn đều đã có block comment tiếng Việt (*Nguyên lý / Đặc trưng / Điều kiện / Lưu ý*) ở đầu hàm:

### Tab 1 — Hợp đồng chính [`contracts/Crowdfunding.sol`](../contracts/Crowdfunding.sol)

| Từ khóa trong `.docx` | Mở tới hàm / dòng | Nội dung phải chỉ và giải thích được trên code |
| :--- | :--- | :--- |
| Phân quyền chủ dự án (`Unauthorized`) | `onlyCreator` (`L85`) | Kiểm tra `msg.sender != creator` **đầu tiên** trước mọi điều kiện thời gian/mục tiêu nên người lạ luôn nhận `Unauthorized()`. |
| Khởi tạo & `immutable` (`Bảng 3.2`) | `constructor` (`L121`) | Chặn `_goal == 0` (`GoalCannotBeZero`), chặn `_durationSeconds` ngoài `[1s, 365 days]` (`InvalidDuration`). Nếu `_creator == address(0)` thì lấy `msg.sender`; gắn `uint64` cho `startAt`, `endAt` và `_reentrancyStatus = 1`. |
| Giải ngân (`Bảng 3.3`, `Bảng 3.5`) | `claim()` (`L207`) | Đi qua 4 chốt: `onlyCreator` $\rightarrow$ `block.timestamp < endAt` (`CampaignActive`) $\rightarrow$ `pledged < goal` (`GoalNotReached`) $\rightarrow$ `claimed` (`AlreadyClaimed`). Đặt `claimed = true` **trước** `.call` (CEI), chuyển `address(this).balance` (gồm cả góp vượt/forced ETH), giữ nguyên `pledged`/`pledgedAmount`. Lỗi `.call` $\rightarrow$ `revert TransferFailed()` làm rollback `claimed`. |
| Máy trạng thái (`Hình 3.2`) | `state()` (`L280`) | Hàm `view` tính động khi có người gọi (EVM không tự chạy khi hết giờ). Ưu tiên: `claimed` $\rightarrow$ `Claimed`; `ts < endAt` $\rightarrow$ `Active` (kể cả đã đủ goal); ngược lại xét `pledged >= goal`. |
| Đọc thời gian & tiến độ | `timeLeft()` (`L292`), `progressBasisPoints()` (`L300`) | `timeLeft()` trả `0` khi hết hạn (tránh underflow); `progressBasisPoints()` nhân `10000` (basis points) vì Solidity không có số thực. |

> **Đọc lướt thêm (vì Uyên vắng mặt hôm bảo vệ):** Xem nhanh `pledge()` (`L151`) và `unpledge()` (`L170`) trong [`Crowdfunding.sol`](../contracts/Crowdfunding.sol) để nắm cách `pledged` và `pledgedAmount[msg.sender]` cùng tăng/giảm trước khi tới bước `claim()`.

### Tab 2 — Hợp đồng nhà máy [`contracts/CrowdfundingFactory.sol`](../contracts/CrowdfundingFactory.sol)

| Từ khóa trong `.docx` | Mở tới hàm / dòng | Nội dung phải chỉ và giải thích được trên code |
| :--- | :--- | :--- |
| Tạo nhiều chiến dịch (`Mục 3.2.3`) | `createCampaign()` (`L52`) | Truyền **`msg.sender`** làm `_creator` (không dùng `address(this)` kẻo nhầm Factory thành chủ dự án); lưu vào `deployedCampaigns` và `creatorCampaigns[msg.sender]`. |
| Phân trang chống DoS RPC | `getCampaigns()` (`L99`) | Nếu `offset >= total` trả mảng rỗng (không revert); nếu `limit > MAX_PAGE_SIZE (100)` tự cắt về `100` để tránh nút RPC trả mảng quá lớn trong 1 lần `eth_call`. |

### Tab 3 — Bộ test EVM [`test/Crowdfunding.evm.test.js`](../test/Crowdfunding.evm.test.js)

| Từ khóa trong `.docx` | Mở tới khối / dòng | Kịch bản kiểm chứng |
| :--- | :--- | :--- |
| Nhóm 1 (`Bảng 3.4`) | `1. Khởi tạo & Validation constructor` (`L37`) | Deploy hợp lệ, chặn `goal = 0`, `duration = 0` / `> 365 days`, `address(0)` $\rightarrow$ `msg.sender`. |
| Nhóm 3 (`Bảng 3.5` - 3 ca chính) | `3. Vòng đời THÀNH CÔNG (claim)` (`L170`) | Ca 1: `endAt - 1` revert `CampaignActive`; Ca 2: người lạ revert `Unauthorized`; Ca 3: đúng giây `endAt` claim thành công; thêm ca `AlreadyClaimed` và oversubscribed `11 ETH`. |
| Test hỏi sâu rollback | `TV2: claim lỗi rollback...` (`L377`) | `RejectingReceiver` chặn ETH $\rightarrow$ `TransferFailed()` rollback `claimed = false`, tiền vẫn còn; bật nhận lại ETH $\rightarrow$ retry thành công. |
| Nhóm 7 Factory | `7. CrowdfundingFactory` (`L549`) | Kiểm tra `creator == alice`, phân trang `offset/limit`, test 101 chiến dịch để tách giới hạn `MAX_PAGE_SIZE = 100` khỏi tổng số chiến dịch, và tính độc lập số dư giữa 2 chiến dịch. |

### Tab 4 — Giao diện Sandbox & Web3 [`demo/app.js`](../demo/app.js)

| Từ khóa trong `.docx` | Mở tới hàm / dòng | Nội dung phải chỉ và giải thích được trên code |
| :--- | :--- | :--- |
| Dự án Orbit (`Bảng 3.7`) | `handleClaim()` (`L373`) | Mô phỏng JS: chỉ cho rút khi `Successful`, đúng `creator` và `!appState.claimed`; sau rút số dư quỹ về 0 nhưng `pledgedEth` và `contributions` giữ nguyên. |
| Kết nối ví & giải mã lỗi (`Mục 2.4`) | `web3DecodeError()` (`L1015`), `handleWeb3AccountsChanged()` (`L1093`), `connectMetaMask()` (`L1144`) | Chặn ngoài 3 mạng test (`11155111`, `31337`, `1337`); xin quyền ví, kiểm tra `goal()`, tự cập nhật signer khi đổi ví và đổi mã `4001`/4-byte selector sang tiếng Việt. |
| Đọc RPC & khóa nút UI (`Mục 3.4.2`) | `refreshOnChainState()` (`L1268`) | Đọc song song bằng `eth_call` (miễn phí gas), đối chiếu `sessionVersion` chống race condition khi đổi ví; nút bị khóa chỉ là UX, Solidity mới là lớp kiểm tra cuối. |
| Vòng đời 5 bước MetaMask | `submitWeb3Transaction()` (`L1355`) & `web3Claim()` (`L1440`) | Khóa nút (`txPending`) $\rightarrow$ kiểm tra lại `chainId` $\rightarrow$ ký (`tx.hash`) $\rightarrow$ chờ `await tx.wait()` (`receipt.blockNumber`) $\rightarrow$ giải mã lỗi (`4001` hoặc 4-byte selector) $\rightarrow$ làm mới số liệu trong `finally`. |

---

## Bước 3: Luyện phản xạ "Thử phá code" & Chạy test EVM (15 phút)

### 3.1. Cách mở Terminal & chạy các mức test phần của bạn

Mở **Terminal** trong VS Code (`Ctrl + ~`) hoặc PowerShell và di chuyển đúng thư mục dự án:

```powershell
cd D:\Hoc\BlockChain\BTL\lab02-crowdfunding-smart-contract
```

Chọn 1 trong 3 lệnh sau tùy mức thầy yêu cầu:

1. **Chạy nhanh 3 test tiêu biểu của TV2** *(khuyên dùng nhất khi bảo vệ — mất ~2 giây, ra `3 passing`)*:
   ```powershell
   npx hardhat test test/Crowdfunding.evm.test.js --grep "TV2: đủ goal|Người lạ claim|claim hợp lệ TẠI"
   ```
   *(Chứng minh: đủ goal tại `endAt - 1` bị chặn `CampaignActive`, người lạ bị chặn `Unauthorized`, đúng giây `endAt` claim thành công.)*

2. **Chạy toàn bộ 18 test thuộc phần bạn** *(Khởi tạo + toàn bộ vòng đời `claim` + rollback `claim` + `CrowdfundingFactory`, ra `18 passing`)*:
   ```powershell
   npx hardhat test test/Crowdfunding.evm.test.js --grep "1\. Khởi tạo|3\. Vòng đời THÀNH CÔNG|TV2: claim lỗi rollback|7\. CrowdfundingFactory"
   ```

3. **Chạy cả 41 test EVM của toàn nhóm**:
   ```powershell
   npm run test:evm
   ```

### 3.2. Bài tập tự "phá code" trước khi vào phòng (làm thử 2–3 lần rồi `Ctrl+Z` trả nguyên trạng)
1. Trong `claim()`, thử đổi `if (block.timestamp < endAt)` thành `<=` $\rightarrow$ chạy lại lệnh 1 xem test **biên thời gian tại đúng giây `endAt`** báo fail như thế nào.
2. Trong `claim()`, thử xóa `onlyCreator` $\rightarrow$ chạy lại lệnh 1 xem test **Người lạ claim** báo fail ra sao.
3. Trong `createCampaign()`, thử đổi `msg.sender` thành `address(this)` $\rightarrow$ chạy lại lệnh 2 xem test **Factory (`creator == alice`)** báo lỗi gì.

---

## Bước 4: Kịch bản Demo Web trên tab `Mô phỏng` (Sandbox) & Trả lời thầy

### 4.1. Khởi chạy Web Demo
Mở 1 tab Terminal (giữ nguyên để chạy web server), gõ:
```powershell
cd D:\Hoc\BlockChain\BTL\lab02-crowdfunding-smart-contract
npm run serve
```
Mở trình duyệt tại `http://127.0.0.1:3000`. Khi chiếu lên màn hình/máy chiếu, chuyển sang **Giao diện sáng** (nút ở góc trên bên phải) và giữ ở tab **`Mô phỏng` (Sandbox)** làm luồng trình bày chính (chạy offline 100%, không lo rớt mạng hay kẹt MetaMask).

### 4.2. Trình tự bấm 3 bước cho phần TV2
1. Bấm nút kịch bản **Đủ vốn · Chưa hết hạn**: chỉ vào `10/10 ETH` ở ngày `6,9` — dù đang chọn ví **Chủ dự án**, nút **Giải ngân** vẫn khóa (`Active`).
2. Kéo thanh thời gian sang `7,0d · Hạn`: đổi ví sang **Bob** để chứng minh đủ vốn + hết hạn nhưng sai người gọi vẫn bị chặn (`Unauthorized`).
3. Đổi lại ví **Chủ dự án** và bấm **Giải ngân**: chỉ vào hai con số — **quỹ trong hợp đồng về `0 ETH`**, còn **tổng góp ghi nhận vẫn là `10 ETH`** (giữ sổ sách lịch sử; backer vẫn không thể `refund()` vì trạng thái đã khóa ở `Claimed`).

### 4.3. Cách trả lời khi thầy hỏi *"Web này có chạy Solidity thật không?"*
> *"Dạ tab Mô phỏng (Sandbox) này chỉ chạy JS để minh họa trực quan quy tắc và dòng tiền; còn bằng chứng thực thi mã Solidity thật nằm ở bộ 41 test Hardhat EVM và bộ test giao diện nối Hardhat cục bộ ạ."*

Ngay sau câu này, chuyển sang tab Terminal thứ 2 và chạy lệnh **3 test tiêu biểu** (hoặc chạy bộ test giao diện nối Hardhat thật `npm run test:ui:evm`) để chứng minh.

---

## Bước 5: Chốt lại mạch nói mở đầu & số liệu (10 phút)

Trước khi bước vào phòng bảo vệ cùng Việt, rà lại nhanh 4 con số chốt từ [`btl-blockchain-final.docx`](btl-blockchain-final.docx):
- **Kiểm thử tự động:** `18/18` mô hình JS + `41/41` Hardhat EVM (`solc 0.8.20`, optimizer `200 runs`).
- **Phân tích tĩnh Slither 0.11.6:** `0` High, `0` Medium (`Crowdfunding.sol` 13 instance, `CrowdfundingFactory.sol` + phụ thuộc 16 instance).
- **Mạng hỗ trợ Web3:** Sepolia (`11155111`), Hardhat/Anvil (`31337`), Ganache (`1337`); `Ethers.js 6.17.0`.
- **Trung thực môi trường:** Sandbox JS chỉ mô phỏng giao diện, không thay đổi `block.timestamp` của EVM; các bằng chứng local dùng tài khoản mở khóa sẵn trên Hardhat node, chưa broadcast ký ví MetaMask thật lên Sepolia.
