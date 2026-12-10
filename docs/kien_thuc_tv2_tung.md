# Kiến thức Bảo vệ & Vấn đáp — Thành viên 2 (Ngô Quang Tùng)

> **Phạm vi phụ trách:** **Điều kiện giải ngân thành công (`claim`)** và **Đầu mối tích hợp Web3**.  
> **Luận điểm cốt lõi:** *"Đủ mục tiêu vốn (`goal`) chưa đủ để giải ngân: hợp đồng phải hết hạn (`block.timestamp >= endAt`), đúng chủ dự án (`msg.sender == creator`), và chưa rút trước đó (`!claimed`)."*

---

## 1. Phần của tôi làm gì và nằm ở đâu?

| Thành phần | Làm gì? | Ở đâu? (File & Vị trí) |
| :--- | :--- | :--- |
| **Khởi tạo chiến dịch** | Kiểm tra `_goal > 0`, `0 < _durationSeconds <= 365 days`; gán `creator` (nếu truyền `address(0)` thì lấy `msg.sender`), `goal`, `startAt`, `endAt`, `_reentrancyStatus = 1`; phát event `Launch`. | [`Crowdfunding.sol`](../contracts/Crowdfunding.sol) — `constructor` (dòng 115–133) |
| **Phân quyền chủ dự án** | Chặn mọi ví không phải `creator` bằng custom error `Unauthorized()` trước khi chạy thân hàm `claim()` hoặc `sweepExcessEther()`. | [`Crowdfunding.sol`](../contracts/Crowdfunding.sol) — `onlyCreator` (dòng 85–89) |
| **Máy trạng thái động** | Tính trạng thái `CampaignState` (`Active`, `Successful`, `Failed`, `Claimed`) tại thời điểm gọi view. Đủ goal nhưng chưa hết hạn vẫn là `Active`. | [`Crowdfunding.sol`](../contracts/Crowdfunding.sol) — `state()`, `timeLeft()`, `progressBasisPoints()` (dòng 262–290) |
| **Hàm giải ngân (`claim`)** | Kiểm tra 3 điều kiện (hết hạn, đủ goal, chưa claim) → đặt `claimed = true` → chuyển **toàn bộ `address(this).balance`** cho `creator` → lỗi thì revert `TransferFailed()` và rollback `claimed`. | [`Crowdfunding.sol`](../contracts/Crowdfunding.sol) — `claim()` (dòng 196–211) |
| **Factory tạo nhiều chiến dịch** *(hỏi sâu)* | `createCampaign()` triển khai `Crowdfunding` mới với `creator = msg.sender` (không phải địa chỉ Factory); `getCampaigns()` phân trang có giới hạn `MAX_PAGE_SIZE = 100` chống RPC DoS. | [`CrowdfundingFactory.sol`](../contracts/CrowdfundingFactory.sol) — `createCampaign()`, `getCampaigns()` (dòng 47–108) |
| **Kiểm thử EVM (Hardhat)** | Kiểm tra khởi tạo, đủ goal trước hạn (`endAt - 1`), đúng giây `endAt`, sai quyền (`Unauthorized`), claim 2 lần (`AlreadyClaimed`), vượt goal (11 ETH), claim lỗi rollback/retry, và Factory. | [`Crowdfunding.evm.test.js`](../test/Crowdfunding.evm.test.js) — Nhóm 1 (dòng 35–70), Nhóm 3 (dòng 166–240), test TV2 rollback (dòng 365–394), Nhóm 7 (dòng 527–600) |
| **Sandbox & Tích hợp Web3** | Mô phỏng giải ngân (`handleClaim`), kết nối MetaMask/Provider/Signer, kiểm tra chain hợp lệ (`11155111`, `31337`, `1337`), đọc trạng thái on-chain (`refreshOnChainState`), gửi `claim()` qua `web3Claim()` và giải mã lỗi Solidity. | [`demo/app.js`](../demo/app.js) — `handleClaim()` (dòng 362–388), `WEB3` & `web3Claim()` (dòng 873–1366) |

---

## 2. Luồng khi chạy diễn ra như thế nào?

### 2.1. Luồng 1: Khởi tạo & Tính trạng thái động (`constructor` → `state()`)
1. Khi deploy `Crowdfunding(_creator, _goal, _durationSeconds)`:
   - Nếu `_goal == 0` → revert `GoalCannotBeZero()`.
   - Nếu `_durationSeconds == 0` hoặc `> 365 days` → revert `InvalidDuration()`.
   - Gán các biến `immutable` (`creator`, `goal`, `startAt`, `endAt`) vào bytecode để tiết kiệm slot storage.
2. Trong quá trình chiến dịch chạy, **`state()` không tự động cập nhật bằng đồng hồ**, mà chỉ được tính động khi có người gọi (`eth_call` hoặc bên trong giao dịch) theo thứ tự ưu tiên:
   - Nếu `claimed == true` → trả `Claimed (3)`.
   - Ngược lại, nếu `block.timestamp < endAt` → trả `Active (0)` (**dù `pledged >= goal` vẫn là `Active`**, backer vẫn góp/rút được và creator chưa thể claim).
   - Khi `block.timestamp >= endAt`: nếu `pledged >= goal` → `Successful (1)`, ngược lại → `Failed (2)`.

### 2.2. Luồng 2: Giải ngân thành công (`claim()`)
1. **Người dùng / Creator gọi `claim()`** (ví dụ qua nút *Rút vốn* trên UI hoặc gọi trực tiếp tới contract):
   - **Lớp bảo vệ 1 (`onlyCreator`)**: Kiểm tra `msg.sender == creator`. Nếu sai → revert `Unauthorized()` ngay lập tức.
   - **Lớp bảo vệ 2 (`nonReentrant`)**: Đặt `_reentrancyStatus = 2` (khóa tái nhập), xong hàm mới trả về `1`.
   - **Checks (Kiểm tra điều kiện)**:
     - `block.timestamp < endAt` → revert `CampaignActive()`.
     - `pledged < goal` → revert `GoalNotReached()`.
     - `claimed == true` → revert `AlreadyClaimed()`.
   - **Effects (Cập nhật trạng thái trước khi gửi tiền — CEI)**:
     - Đặt `claimed = true`.
     - Lấy `balanceToClaim = address(this).balance` (rút toàn bộ số dư thực tế trong hợp đồng, bao gồm cả khoản góp vượt mục tiêu hoặc ETH bị ép qua `selfdestruct`).
     - **Lưu ý quan trọng:** `pledged` và `pledgedAmount[backer]` **không bị xóa về 0** sau khi `claim()`, chúng được giữ lại làm sổ sách lịch sử đối chiếu (vì `claimed == true` đã chặn mọi lời gọi rút lại).
     - Phát event `Claim(creator, balanceToClaim)`.
   - **Interactions (Chuyển ETH)**:
     - Gọi `payable(creator).call{value: balanceToClaim}("")`.
     - Nếu `success == false` (ví dụ `creator` là một contract từ chối nhận ETH) → revert `TransferFailed()`. Toàn bộ giao dịch hoàn tác, **`claimed` rollback về `false`**, tiền vẫn nằm nguyên trong contract để creator sửa lỗi và gọi lại (`retry`) sau.

### 2.3. Luồng 3: Tạo chiến dịch qua `CrowdfundingFactory` (Hỏi sâu)
1. Người dùng gọi `factory.createCampaign(_goal, _durationSeconds)`.
2. Factory thực thi `new Crowdfunding(msg.sender, _goal, _durationSeconds)`:
   - Truyền `msg.sender` làm `_creator` để người gọi mới là chủ dự án thực sự (tránh lỗi biến địa chỉ Factory thành creator).
   - Mỗi chiến dịch là một contract độc lập hoàn toàn về storage và số dư ETH.
3. Ghi địa chỉ mới vào `deployedCampaigns` và `creatorCampaigns[msg.sender]`, phát event `CampaignCreated`.
4. Frontend gọi `getCampaigns(offset, limit)` để phân trang danh sách; Factory tự chặn `limit` tối đa `MAX_PAGE_SIZE = 100` để tránh quá tải RPC.

### 2.4. Luồng 4: Tích hợp Web3 từ giao diện tới Blockchain (`demo/app.js`)
1. **Kết nối ví (`connectMetaMask`)**: Khởi tạo `ethers.BrowserProvider(window.ethereum)`, kiểm tra `chainId` chỉ cho phép `11155111` (Sepolia), `31337` (Hardhat/Anvil) hoặc `1337` (Ganache), lấy `signer` và gắn `Contract(address, CROWDFUNDING_ABI, signer)`.
2. **Đọc trạng thái (`refreshOnChainState`)**: Dùng `eth_call` (không tốn gas) đọc `pledged`, `goal`, `state`, `timeLeft`, `pledgedAmount`, `creator`, số dư ví và số dư contract; từ đó bật/tắt nút trên UI theo đúng vai trò (`isCreator` và `stateId`).
3. **Gửi giao dịch giải ngân (`web3Claim` → `submitWeb3Transaction`)**:
   - Kiểm tra lại `chainId` và khóa nút chống bấm trùng (`WEB3.txPending = true`).
   - Gọi `c.claim()` → chờ MetaMask ký (`Awaiting Signature`) → nhận `tx.hash` và hiển thị link Etherscan (`Pending`) → chờ `await tx.wait()` lấy `receipt.blockNumber` (`Confirmed`) → gọi lại `refreshOnChainState()`.
   - Nếu người dùng hủy ký (code `4001`) hoặc contract revert, `web3DecodeError()` giải mã 4-byte selector của custom error sang tiếng Việt.

---

## 3. Lệnh chạy kiểm thử minh chứng cho phần của tôi

```bash
# 3 test tiêu biểu của TV2: đủ goal trước hạn, sai quyền, claim đúng giây endAt
npx hardhat test test/Crowdfunding.evm.test.js --grep "TV2: đủ goal|Người lạ claim|claim hợp lệ TẠI"

# Test hỏi sâu của TV2: claim lỗi chuyển ETH -> rollback claimed và retry thành công
npx hardhat test test/Crowdfunding.evm.test.js --grep "TV2: claim lỗi rollback"

# Toàn bộ nhóm Vòng đời thành công & Factory
npx hardhat test test/Crowdfunding.evm.test.js --grep "3\. Vòng đời THÀNH CÔNG|7\. CrowdfundingFactory"
```

---

## 4. Hỏi đáp nhanh khi bảo vệ (Checklist trả lời TV2)

1. **Đủ mục tiêu (10/10 ETH) trước hạn (ví dụ ngày 6.9) thì Creator rút được chưa?**
   - **Chưa.** Hàm `state()` vẫn trả về `Active` và `claim()` sẽ revert `CampaignActive()` vì `block.timestamp < endAt`. Mục đích là tôn trọng thời hạn chiến dịch (backer vẫn có quyền góp thêm hoặc `unpledge` trước khi hết hạn).
2. **`state()` có tự động cập nhật khi hết giờ không?**
   - **Không.** Blockchain không có bộ đếm tự chạy transaction. `state()` là hàm `view` tính toán động theo `block.timestamp` tại thời điểm được gọi. Muốn chuyển tiền thật vẫn cần 1 transaction (`claim` hoặc `refund`) và người gửi phải trả phí gas.
3. **Tại sao cần biến `claimed`? Xóa `pledged = 0` khi claim có được không?**
   - Cần `claimed` để chặn `claim()` lần hai (`AlreadyClaimed()`). Không xóa `pledged` và `pledgedAmount` để giữ lại sổ sách minh bạch lịch sử đóng góp; hơn nữa sau khi `claimed = true`, `state()` luôn trả `Claimed` nên backer cũng không thể gọi `refund()`.
4. **Nếu chiến dịch nhận vượt mục tiêu (ví dụ goal 10 ETH, góp 12 ETH) thì tiền dư đi đâu?**
   - `claim()` chuyển `address(this).balance` (toàn bộ 12 ETH), không chỉ `goal`.
5. **Nếu ví Creator là một smart contract từ chối nhận ETH thì tiền có bị mất hay kẹt luôn không?**
   - **Không.** `.call` trả `success == false` → revert `TransferFailed()`, toàn bộ thay đổi (`claimed = true`) được EVM rollback về `false` và ETH vẫn an toàn trong hợp đồng để retry sau.
6. **Vì sao nút trên giao diện Web bị khóa (`disabled`) khi chưa đủ điều kiện? Chỉ khóa trên UI có đủ an toàn không?**
   - **Không đủ.** Khóa nút trên UI chỉ để hướng dẫn người dùng (UX). Bất kỳ ai cũng có thể gọi thẳng vào contract qua script/Etherscan, nên lớp kiểm tra quyết định luôn nằm trong Solidity (`onlyCreator`, `CampaignActive`, `GoalNotReached`, `AlreadyClaimed`).
