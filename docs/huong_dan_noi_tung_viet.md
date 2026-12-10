# Hướng dẫn nói bảo vệ 2 người (Tùng & Việt) — Bám sát báo cáo DOCX

> **Bối cảnh buổi bảo vệ:** Nhóm trưởng **Nguyễn Hà Phương Uyên (TV1)** vắng mặt và báo cáo vào buổi sau; **Ngô Quang Tùng (TV2)** và **Phạm Văn Việt (TV3)** trình bày chung trong ~7–8 phút.  
> **Tài liệu đối chiếu:** `D:\Downloads\btl-blockchain.docx`, [`kien_thuc_tv2_tung.md`](kien_thuc_tv2_tung.md), [`defense-slides.md`](defense-slides.md), [`slither-report.md`](security/slither-report.md).

---

## 1. Phân chia thời lượng & vai trò

| Thành viên | Thời lượng | Nội dung phụ trách theo cấu trúc `.docx` |
| :--- | :--- | :--- |
| **Ngô Quang Tùng** | ~4.5 phút | **Phần 1** (thay nhóm trưởng) $\rightarrow$ **Phần 2** (lướt ý cốt lõi) $\rightarrow$ **Mục 3.1, 3.2** $\rightarrow$ **Bảng 3.3, 3.4** (dòng Uyên tóm tắt + dòng Tùng trọng tâm) $\rightarrow$ **Mục 3.4** (Demo Sandbox Orbit + nhắc MetaMask/Playwright) |
| **Phạm Văn Việt** | ~3 phút | **Mục 2.3** (gắn CEI/Pull-over-Push/Forced ETH vào `refund`) $\rightarrow$ **Bảng 3.4** (dòng Việt) $\rightarrow$ **Bảng 3.5** (Slither 0.11.6) $\rightarrow$ **Bảng 3.6** (kịch bản Failed/Refund) $\rightarrow$ **Phần 4** (Kết luận, 7 hạn chế, 5 hướng phát triển) |

---

## 2. Kịch bản nói chi tiết của Tùng (bám theo từng mục trong `.docx`)

### 2.1. Trang bìa & Phần 1 — Đặt vấn đề (~45 giây)

- **Trang bìa & Mục 1.5 (Phân công công việc):**
  > *"Em chào thầy, em là Ngô Quang Tùng, hôm nay em và bạn Phạm Văn Việt đại diện nhóm trình bày Đề tài Đề W: Hợp đồng thông minh gọi vốn cộng đồng (Crowdfunding) có mục tiêu và hạn thời gian trên nền tảng Ethereum. Bạn Uyên (nhóm trưởng) bận việc nên sẽ báo cáo vào buổi sau; hôm nay em xin phép trình bày phần mở đầu, tóm tắt luồng góp/rút và phần chính của em là giải ngân; bạn Việt sẽ trình bày phần hoàn tiền, bảo mật và tổng kết."*

- **Mục 1.1 – 1.4 & Bảng 1.1:**
  > *"Về bài toán (Bảng 1.1): thay vì phụ thuộc bên trung gian Web2 dễ gặp rủi ro lưu ký và chậm hoàn tiền, nhóm thiết kế hợp đồng vận hành theo nguyên tắc **All-or-Nothing** bằng đồng **native ETH**, ràng buộc bởi mục tiêu vốn (`goal`) và thời hạn (`endAt`). Các mở rộng như ERC-20, giải ngân theo mốc hay DAO được đặt ngoài phạm vi cài đặt và nêu ở hướng phát triển."*

---

### 2.2. Phần 2 — Cơ sở lý thuyết & Công nghệ (~30 giây — chỉ chốt ý dùng cho code)

*(Không đọc lại định nghĩa sách giáo khoa; chỉ nhấn 3 điểm trực tiếp quyết định thiết kế code)*

- **Mục 2.1 (Bảng 2.1):**
  > *"Ở Phần 2, điểm quan trọng nhất là hợp đồng thông minh mang tính **bị động**: hợp đồng không tự chạy khi đồng hồ hết giờ mà mọi thay đổi trạng thái đều cần một giao dịch từ EOA trả gas. Mọi tính toán tiền dùng đơn vị nguyên `wei`, **Storage** là nguồn chân lý duy nhất, còn **Events** chỉ để giao diện đọc log."*

- **Mục 2.2 (Solidity 0.8.20):**
  > *"Thời hạn dựa trên `block.timestamp` (theo slot 12 giây của PoS, lưu bằng `uint64`), các tham số cố định dùng `immutable`, và dùng `Custom Errors` 4-byte thay cho chuỗi lỗi dài."*

- **Mục 2.4 & Hình 2.2 (Tương tác Web3):**
  > *"Phía máy khách dùng `Ethers.js 6.17.0` kết nối ví MetaMask (Hình 2.2), tách biệt truy vấn đọc miễn phí qua `eth_call` với vòng đời giao dịch ghi: ký $\rightarrow$ tx hash $\rightarrow$ receipt."*  
  *(Mục 2.3 về an ninh để Việt gắn trực tiếp vào phần `refund()` ở lượt sau.)*

---

### 2.3. Phần 3 — Phân tích, Thiết kế & Thực nghiệm (~3 phút — Trọng tâm)

#### Mục 3.1: Kiến trúc & Máy trạng thái (Hình 3.1, Hình 3.2, Bảng 3.1)
- **Chỉ Hình 3.1 (Mục 3.1.1):**
  > *"Hệ thống gồm 2 tầng (Hình 3.1): phía on-chain áp dụng **Factory Pattern** — `CrowdfundingFactory` tạo và quản lý danh sách các hợp đồng `Crowdfunding` độc lập hoàn toàn về storage và số dư."*
- **Chỉ Hình 3.2 & Bảng 3.1 (Mục 3.1.2 – 3.1.3):**
  > *"Trạng thái chiến dịch không lưu cứng mà được tính động qua hàm `state()` gồm 4 trạng thái: `Active (0)`, `Successful (1)`, `Failed (2)`, `Claimed (3)`. Điểm mấu chốt ở Bảng 3.1 là: **dù đã đủ mục tiêu trước hạn, trạng thái vẫn là `Active`** — lệnh `claim()` vẫn bị chặn bằng lỗi `CampaignActive` để bảo vệ quyền rút sớm của người góp."*

#### Mục 3.2: Thiết kế chi tiết hợp đồng (Bảng 3.2)
- **Mục 3.2.1 – 3.2.2 (Bảng 3.2):**
  > *"Mã nguồn gồm `Crowdfunding.sol` (308 dòng) và `CrowdfundingFactory.sol` trong `contracts/`. Hợp đồng chính có 4 nhóm hàm (Bảng 3.2):"*
  - **Tóm tắt luồng TV1 của Uyên (2 câu):**
    > *"Nhóm tiếp nhận & rút sớm (`pledge`, `receive`, `unpledge`) chỉ chạy trước hạn, cập nhật đồng thời sổ sách cá nhân `pledgedAmount` và tổng cam kết `pledged`; nếu rút sớm chuyển tiền lỗi thì hoàn tác toàn bộ."*
  - **Nhấn mạnh luồng TV2 của Tùng:**
    > *"Nhóm quyết toán (`claim`) chỉ chạy tại hoặc sau hạn khi đạt mục tiêu và đúng `creator` (nhờ `onlyCreator`, sai quyền báo `Unauthorized`). Hàm bật `claimed = true` trước khi chuyển **toàn bộ số dư thực tế** của hợp đồng (kể cả góp vượt hoặc ETH gửi ép), và giữ nguyên sổ sách lịch sử."*
- **Mục 3.2.3 (`CrowdfundingFactory.sol`):**
  > *"Factory truyền trực tiếp `msg.sender` làm chủ dự án (không phải địa chỉ Factory), lập chỉ mục kép theo tổng danh sách và theo người tạo, đồng thời giới hạn `MAX_PAGE_SIZE = 100` trong `getCampaigns()` để chống DoS tầng RPC."*

#### Mục 3.3: Kiểm thử & Bảng đối chiếu (Bảng 3.3, Bảng 3.4)
- **Mục 3.3.1 (Bảng 3.3):**
  > *"Về kiểm chứng, lệnh `npm test` đạt **18/18** kịch bản mô hình JavaScript và **41/41** kịch bản thực thi bytecode trên Hardhat EVM (`solc 0.8.20`, tối ưu 200 runs)."*
- **Mục 3.3.2 (Bảng 3.4):**
  > *"Trong Bảng 3.4 đối chiếu trạng thái trước/sau:"*
  - **Dòng Uyên:** *"Ở luồng góp/rút: Alice góp 3 ETH, rút sớm 1 ETH còn 2 ETH, tổng vốn giảm còn 2 ETH; rút tại đúng mốc hết hạn bị chặn."*
  - **Dòng Tùng:** *"Ở luồng giải ngân: Đủ `10/10 ETH` trước hạn 1 giây vẫn bị chặn `CampaignActive`; người lạ gọi bị chặn `Unauthorized`; chủ dự án `claim()` đúng hạn đưa số dư quỹ về `0`, chuyển trạng thái `Claimed`, còn sổ sách lịch sử giữ nguyên."*

#### Mục 3.4: Demo giao diện & Kết nối Web3 (Bảng 3.6)
- **Thao tác trên Sandbox (`demo/index.html` — Dự án Orbit, Bảng 3.6):**
  1. **Kịch bản Góp và rút sớm (Uyên):** Alice góp `3 ETH` $\rightarrow$ rút `1 ETH` $\rightarrow$ chỉ còn `2 ETH`.
  2. **Kịch bản Đủ vốn theo thời gian (Tùng):** Tại `6.9d` đã đủ `10/10 ETH` nhưng nút giải ngân vẫn khóa $\rightarrow$ kéo thanh thời gian sang `7.0d` $\rightarrow$ đổi sang ví thường (bị chặn) $\rightarrow$ đổi sang **Creator** bấm giải ngân thành công.
- **Lời chốt & nhắc Web3 (Mục 3.4.2):**
  > *"Em lưu ý: thanh trượt thời gian trên Sandbox chỉ mô phỏng trong JavaScript, không thay đổi timestamp thật trên blockchain; bằng chứng chặn thật nằm ở 41 test EVM. Ngoài ra, ở chế độ Web3 (Mục 3.4.2), nhóm dùng `Ethers.js 6.17.0` hỗ trợ Sepolia (`11155111`), Hardhat (`31337`), Ganache (`1337`) và có 2 bộ kiểm thử Playwright (`test:ui` và `test:ui:evm`)."*

- **Câu chuyển lượt sang Việt:**
  > *"Trên đây là luồng góp/rút và giải ngân khi chiến dịch thành công. Trường hợp chiến dịch thất bại không đủ mục tiêu, quy trình hoàn tiền, bảo vệ an toàn tái nhập, phân tích tĩnh Slither và tổng kết hạn chế sẽ do bạn Việt trình bày tiếp."*

---

## 3. Lệnh demo & test mở sẵn khi thầy hỏi sâu

Chạy tại `D:\Hoc\BlockChain\BTL\lab02-crowdfunding-smart-contract`:

```bash
# Chạy toàn bộ test (18 mô hình JS + 41 Hardhat EVM)
npm test

# Lọc 3 test tiêu biểu của Tùng (TV2): đủ goal trước hạn, sai quyền, claim đúng giây endAt
npx hardhat test test/Crowdfunding.evm.test.js --grep "TV2: đủ goal|Người lạ claim|claim hợp lệ TẠI"

# Lọc test hỏi sâu của Tùng: claim chuyển ETH lỗi -> rollback claimed và retry thành công
npx hardhat test test/Crowdfunding.evm.test.js --grep "TV2: claim lỗi rollback"

# Lọc 3 test tiêu biểu của Uyên (TV1) nếu thầy hỏi thêm về góp/rút
npx hardhat test test/Crowdfunding.evm.test.js --grep "Nhiều backer góp:|Unpledge một phần:|TV1: unpledge tại đúng endAt"

# Mở giao diện demo Sandbox local
npm run serve
```

---

## 4. Ba câu dễ bị thầy hỏi vặn nhất ở phần Tùng gánh

1. **Hết hạn mà không ai gọi `claim()` hay `refund()` thì tiền nằm đâu?**  
   $\rightarrow$ Tiền nằm nguyên trong hợp đồng; EVM bị động theo giao dịch nên `state()` chỉ là hàm `view` tính toán động khi có người gọi.
2. **Khóa nút trên web thế kia thì người ta gọi thẳng contract bằng script có rút được không?**  
   $\rightarrow$ Khóa nút trên UI chỉ là hướng dẫn người dùng (UX); lớp chặn thật nằm trong modifier `onlyCreator` và các điều kiện `CampaignActive`, `GoalNotReached`, `AlreadyClaimed` trong Solidity.
3. **Sau `claim()`, sao không xóa `pledged` và `pledgedAmount` về 0? Người góp gọi `refund()` rút tiếp được không?**  
   $\rightarrow$ Giữ lại để làm sổ sách lịch sử đối chiếu; người góp không thể `refund()` vì `claimed = true` đã khóa `state()` ở trạng thái `Claimed` (không thể vào `Failed`).
