// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title Crowdfunding
 * @notice Hợp đồng thông minh gọi vốn cộng đồng phi tập trung theo mục tiêu và thời hạn.
 * @dev Áp dụng mẫu Checks-Effects-Interactions (CEI), khóa chống tái nhập (Reentrancy Guard),
 *      và kiến trúc thanh toán Pull-over-Push để hoàn tiền an toàn cho từng người góp.
 */
contract Crowdfunding {
    // =============================================================
    //                         MÃ LỖI (ERRORS)
    // =============================================================
    error Unauthorized();             // Không phải chủ dự án (onlyCreator chặn claim / sweep)
    error CampaignActive();           // Chiến dịch chưa hết hạn -> chặn claim / refund
    error CampaignEnded();            // Chiến dịch đã hết hạn -> chặn pledge / unpledge
    error GoalNotReached();           // Hết hạn nhưng chưa đủ goal -> chặn claim
    error GoalAlreadyReached();       // Hết hạn và đã đủ goal -> chặn refund
    error GoalCannotBeZero();         // Mục tiêu khởi tạo bằng 0 -> constructor từ chối
    error InvalidDuration();          // Thời lượng bằng 0 hoặc > 365 ngày -> constructor từ chối
    error ZeroPledge();               // Đóng góp 0 ETH -> chặn pledge / receive
    error AlreadyClaimed();           // Chủ dự án đã giải ngân trước đó -> chặn claim lần 2
    error NothingToRefund();          // Không có số dư hợp lệ để rút/hoàn/quét
    error TransferFailed();           // Lệnh .call chuyển ETH thất bại -> revert & rollback toàn bộ
    error ReentrancyGuardTriggered(); // Phát hiện gọi lại lồng nhau qua nonReentrant

    // =============================================================
    //                         SỰ KIỆN (EVENTS)
    // =============================================================
    event Launch(address indexed creator, uint256 goal, uint64 startAt, uint64 endAt);
    event Pledge(address indexed backer, uint256 amount, uint256 totalPledged);
    event Unpledge(address indexed backer, uint256 amount, uint256 totalPledged);
    event Claim(address indexed creator, uint256 totalAmount);
    event Refund(address indexed backer, uint256 amount);
    event Sweep(address indexed creator, uint256 amount);

    // =============================================================
    //                     KIỂU DỮ LIỆU & TRẠNG THÁI
    // =============================================================
    enum CampaignState {
        Active,      // Chiến dịch đang mở (còn thời hạn, vẫn nhận góp vốn / rút sớm)
        Successful,  // Đã đạt mục tiêu và hết hạn, chờ chủ dự án giải ngân
        Failed,      // Đã hết hạn mà chưa đạt mục tiêu, mở cổng hoàn tiền
        Claimed      // Chủ dự án đã giải ngân xong toàn bộ quỹ
    }

    // =============================================================
    //                       BIẾN TRẠNG THÁI (STORAGE)
    // =============================================================
    /// @notice Địa chỉ chủ dự án và người thụ hưởng quỹ
    address public immutable creator;

    /// @notice Mục tiêu huy động vốn tính theo đơn vị wei
    uint256 public immutable goal;

    /// @notice Tổng số wei đang được cam kết bởi toàn bộ người góp vốn
    uint256 public pledged;

    /// @notice Mốc thời gian bắt đầu chiến dịch (Unix epoch, tính bằng giây)
    /// @dev Dùng uint64 (KHÔNG dùng uint32): uint32 bị tràn số vào tháng 2/2106 và âm thầm cắt bit khi ép kiểu.
    ///      Vì biến là `immutable` (nhúng thẳng vào bytecode, không tốn slot storage),
    ///      việc thêm 4 byte chỉ tăng rất nhỏ kích thước bytecode so với lợi ích an toàn.
    uint64 public immutable startAt;

    /// @notice Mốc thời gian kết thúc chiến dịch (Unix epoch giây, an toàn tới ~5.8e11 năm)
    uint64 public immutable endAt;

    /// @notice Cờ đánh dấu quỹ đã được chủ dự án giải ngân hay chưa
    bool public claimed;

    /// @notice Trạng thái khóa chống tái nhập (1 = Mở khóa, 2 = Đang khóa)
    uint8 private _reentrancyStatus;

    /// @notice Bảng ánh xạ từ địa chỉ người góp tới số wei họ đã đóng góp
    mapping(address => uint256) public pledgedAmount;

    /// @notice Số lượng địa chỉ đang có khoản góp dương trong giai đoạn còn hạn
    /// @dev Rút toàn bộ trước hạn (unpledge hết) sẽ giảm bộ đếm này; hoàn tiền (refund) thì không.
    ///      Đây không phải tổng số người từng góp mọi thời điểm hay số người chưa hoàn tiền sau khi thất bại.
    uint256 public contributorCount;

    // =============================================================
    //                    MODIFIER KIỂM SOÁT QUYỀN
    // =============================================================
    modifier onlyCreator() {
        // Chặn ngay mọi địa chỉ khác chủ dự án trước khi tốn gas chạy kiểm tra điều kiện
        if (msg.sender != creator) revert Unauthorized();
        _;
    }

    /**
     * @dev Khóa chống tái nhập tự cài đặt trên storage (phòng vệ đa lớp, không import OpenZeppelin).
     *      Không phụ thuộc transient storage (EIP-1153), nên chạy được cả trên EVM trước nâng cấp Cancun.
     *      Chi phí gas phụ thuộc bytecode biên dịch và truy cập storage; không khẳng định tỷ lệ tiết kiệm cố định
     *      khi chưa đo đối chứng. Gắn cho mọi hàm có chuyển ETH ra ngoài (unpledge, claim, refund, sweep).
     *      Hai cổng nhận tiền pledge/receive không gọi ra ngoài nên không gắn khóa; khóa này không đồng nghĩa
     *      chặn mọi callback chéo hàm trong mọi ngữ cảnh.
     */
    modifier nonReentrant() {
        if (_reentrancyStatus == 2) revert ReentrancyGuardTriggered();
        _reentrancyStatus = 2;
        _;
        _reentrancyStatus = 1;
    }

    // =============================================================
    //                         HÀM KHỞI TẠO
    // =============================================================
    /**
     * @notice Khởi tạo một chiến dịch Crowdfunding mới (TV2 - Ngô Quang Tùng).
     * @param _creator Địa chỉ chủ dự án / người thụ hưởng
     * @param _goal Mục tiêu vốn cần huy động (đơn vị wei)
     * @param _durationSeconds Thời lượng chiến dịch (tính bằng giây)
     *
     * Đặc trưng thiết kế:
     *   - Tham số cấu hình (creator, goal, startAt, endAt) dùng `immutable`:
     *     nhúng thẳng vào bytecode, không tốn slot storage mỗi lần đọc.
     *   - Chấp nhận _creator == address(0) để tự lấy msg.sender khi deploy trực tiếp;
     *     còn khi gọi qua Factory thì Factory truyền msg.sender của người tạo vào.
     */
    constructor(
        address _creator,
        uint256 _goal,
        uint64 _durationSeconds
    ) {
        // --- Bước 1: Kiểm tra tham số đầu vào hợp lệ ---
        if (_goal == 0) revert GoalCannotBeZero();                                       // mục tiêu tối thiểu > 0 wei
        if (_durationSeconds == 0 || _durationSeconds > 365 days) revert InvalidDuration(); // thời lượng trong [1s, 365 ngày]

        // --- Bước 2: Gán các biến bất biến & mở khóa tái nhập ---
        creator = _creator == address(0) ? msg.sender : _creator; // tránh nhầm Factory thành chủ dự án
        goal = _goal;
        startAt = uint64(block.timestamp);                        // mốc bắt đầu theo timestamp khối hiện tại
        endAt = startAt + _durationSeconds;                       // mốc hết hạn cố định (uint64 tránh tràn 2106)
        _reentrancyStatus = 1;                                    // 1 = Mở khóa, 2 = Đang khóa

        emit Launch(creator, _goal, startAt, endAt);
    }

    // =============================================================
    //                       CÁC HÀM NGHIỆP VỤ
    // =============================================================

    /**
     * @notice Góp ETH vào chiến dịch khi chiến dịch vẫn đang mở (trước hạn).
     * @dev Hàm không thực hiện lời gọi ngoài nào nên không cần gắn khóa nonReentrant.
     *      Nếu một hợp đồng nhận tiền gọi pledge() ngay trong callback của unpledge() trước hạn,
     *      khoản góp mới vẫn được hạch toán bình thường theo quy tắc góp vốn.
     *      Trong callback của claim()/refund() thì đã hết hạn nên pledge() luôn revert CampaignEnded().
     */
    function pledge() external payable {
        if (block.timestamp >= endAt) revert CampaignEnded();
        if (msg.value == 0) revert ZeroPledge();

        uint256 prevAmount = pledgedAmount[msg.sender];
        if (prevAmount == 0) {
            contributorCount += 1;
        }

        pledged += msg.value;
        pledgedAmount[msg.sender] = prevAmount + msg.value;

        emit Pledge(msg.sender, msg.value, pledged);
    }

    /**
     * @notice Cho phép người góp rút lại một phần hoặc toàn bộ khoản góp khi chiến dịch còn hạn.
     * @param _amount Số lượng wei muốn rút sớm
     */
    function unpledge(uint256 _amount) external nonReentrant {
        if (block.timestamp >= endAt) revert CampaignEnded();
        uint256 currentAmount = pledgedAmount[msg.sender];
        if (_amount == 0 || currentAmount < _amount) revert NothingToRefund();

        // Mẫu Checks-Effects-Interactions: cập nhật sổ sách trước khi chuyển tiền
        pledged -= _amount;
        pledgedAmount[msg.sender] = currentAmount - _amount;

        if (currentAmount == _amount && contributorCount > 0) {
            contributorCount--;
        }

        emit Unpledge(msg.sender, _amount, pledged);

        // Tương tác ngoài: chuyển ETH trả lại người góp vốn
        (bool success, ) = payable(msg.sender).call{value: _amount}("");
        if (!success) revert TransferFailed();
    }

    /**
     * @notice Cho phép chủ dự án rút toàn bộ quỹ khi đã đạt mục tiêu và hết thời hạn (TV2 - Ngô Quang Tùng).
     * @dev Chuyển toàn bộ address(this).balance (không chỉ `pledged`), nên các khoản ETH gửi nhầm
     *      hoặc gửi ép (gồm cả SELFDESTRUCT sau EIP-6780) cũng được rút cùng khi chiến dịch thành công.
     *      Lưu ý: tham số totalAmount trong sự kiện Claim có thể lớn hơn `pledged` nếu có forced ETH.
     *      Nếu chiến dịch THẤT BẠI, phần dư này không đi qua đây mà chủ dự án phải dùng sweepExcessEther().
     *
     * Nguyên lý:
     *   Đủ vốn (`pledged >= goal`) CHƯA đủ để rút. Hợp đồng buộc phải qua cả 4 chốt chặn:
     *   (1) Đúng creator (`onlyCreator`), (2) Hết hạn (`block.timestamp >= endAt`),
     *   (3) Đủ mục tiêu (`pledged >= goal`), và (4) Chưa rút trước đó (`!claimed`).
     *
     * Lưu ý bảo vệ:
     *   - Không xóa `pledged` và `pledgedAmount` về 0: giữ lại làm sổ sách lịch sử đối chiếu
     *     (backer vẫn không thể gọi refund() vì `claimed = true` đã khóa state ở Claimed).
     *   - Chuyển toàn bộ `address(this).balance` (gồm cả góp vượt goal hoặc forced ETH).
     */
    function claim() external onlyCreator nonReentrant {
        // --- Giai đoạn 1 (Checks): Đủ 3 điều kiện mới cho giải ngân (sau onlyCreator) ---
        if (block.timestamp < endAt) revert CampaignActive(); // chưa hết hạn -> vẫn Active (kể cả đã đủ goal)
        if (pledged < goal) revert GoalNotReached();          // thiếu dù chỉ 1 wei -> không được claim
        if (claimed) revert AlreadyClaimed();                 // chặn rút lặp lần thứ hai

        // --- Giai đoạn 2 (Effects): Chốt trạng thái TRƯỚC khi chuyển tiền (CEI) ---
        claimed = true;                                       // khóa state() sang Claimed, chặn luôn refund()
        uint256 balanceToClaim = address(this).balance;       // lấy số dư thực tế (có thể >= pledged nếu vượt/forced ETH)

        emit Claim(creator, balanceToClaim);                  // ghi log lịch sử; chưa phải chuyển tiền xong nếu call sau lỗi

        // --- Giai đoạn 3 (Interactions): Chuyển ETH; lỗi thì revert hoàn tác toàn bộ ---
        (bool success, ) = payable(creator).call{value: balanceToClaim}("");
        if (!success) revert TransferFailed();                // tự động rollback `claimed` về false để creator retry sau
    }

    /**
     * @notice Cho phép từng người góp tự rút lại tiền đã đóng góp nếu chiến dịch thất bại.
     * @dev Áp dụng mẫu Pull-over-Push để tránh lỗi DoS nếu một địa chỉ nhận từ chối nhận ETH.
     *      Đồng thời trừ `pledged` để giữ bất biến kế toán `pledged == Σ pledgedAmount`
     *      (cơ sở để hàm sweepExcessEther() tính đúng phần dư).
     */
    function refund() external nonReentrant {
        if (block.timestamp < endAt) revert CampaignActive();
        if (pledged >= goal) revert GoalAlreadyReached();

        uint256 balance = pledgedAmount[msg.sender];
        if (balance == 0) revert NothingToRefund();

        // Mẫu CEI: xóa khoản ghi nhận về 0 TRƯỚC khi chuyển tiền ra ngoài
        pledgedAmount[msg.sender] = 0;
        pledged -= balance; // bảo toàn bất biến: pledged == Σ pledgedAmount

        emit Refund(msg.sender, balance);

        (bool success, ) = payable(msg.sender).call{value: balance}("");
        if (!success) revert TransferFailed();
    }

    /**
     * @notice Chỉ rút phần số dư ETH vượt quá tổng vốn cam kết `pledged` trên sổ sách.
     * @dev Lệnh SELFDESTRUCT vẫn chuyển được ETH vào hợp đồng trước và sau EIP-6780 (EIP này chỉ siết
     *      việc xóa bytecode/storage cùng giao dịch, không chặn chuyển ETH). Ở chiến dịch THẤT BẠI,
     *      tiền dôi dư không trả qua refund() vì refund() chỉ trả đúng theo pledgedAmount.
     *      Hàm không bao giờ đụng vào tiền hoàn trả của người góp: revert nếu balance <= pledged.
     * @return swept Số lượng wei dôi dư đã chuyển cho chủ dự án
     */
    function sweepExcessEther() external onlyCreator nonReentrant returns (uint256 swept) {
        if (address(this).balance <= pledged) revert NothingToRefund();

        swept = address(this).balance - pledged;

        emit Sweep(creator, swept);

        (bool success, ) = payable(creator).call{value: swept}("");
        if (!success) revert TransferFailed();
    }

    // =============================================================
    //                     CÁC HÀM TRUY VẤN (VIEW)
    // =============================================================

    /**
     * @notice Trả về trạng thái tính toán hiện tại của chiến dịch (TV2 - Ngô Quang Tùng).
     *
     * Nguyên lý:
     *   Storage KHÔNG tự cập nhật khi đồng hồ chạm `endAt` (EVM bị động theo giao dịch).
     *   Hàm `view` này tính trạng thái tức thời theo thứ tự ưu tiên:
     *     1. Đã giải ngân (`claimed == true`)         -> Claimed (3)
     *     2. Còn trong hạn (`block.timestamp < endAt`) -> Active (0)  [kể cả đã đủ goal!]
     *     3. Đã hết hạn: đủ goal -> Successful (1), thiếu goal -> Failed (2)
     */
    function state() external view returns (CampaignState) {
        if (claimed) return CampaignState.Claimed;            // ưu tiên 1: đã claim thì khóa vĩnh viễn ở Claimed
        if (block.timestamp < endAt) {
            return CampaignState.Active;                      // ưu tiên 2: còn hạn vẫn Active để backer còn unpledge
        } else {
            return pledged >= goal ? CampaignState.Successful : CampaignState.Failed;
        }
    }

    /**
     * @notice Trả về số giây còn lại của chiến dịch (trả về 0 nếu đã hết hạn).
     */
    function timeLeft() external view returns (uint256) {
        if (block.timestamp >= endAt) return 0;               // tránh tràn số âm (underflow) khi đã qua hạn
        return endAt - block.timestamp;
    }

    /**
     * @notice Trả về tiến độ đạt mục tiêu theo đơn vị phần vạn (10000 = 100%).
     */
    function progressBasisPoints() external view returns (uint256) {
        if (goal == 0) return 0;
        return (pledged * 10000) / goal;                      // dùng phần vạn (basis points) vì EVM không có số thực
    }

    // =============================================================
    //                     HÀM NHẬN ETH TRỰC TIẾP
    // =============================================================
    /// @dev Chuyển ETH trực tiếp vào địa chỉ hợp đồng sẽ tự động ghi nhận như lời gọi pledge()
    receive() external payable {
        if (block.timestamp >= endAt) revert CampaignEnded();
        if (msg.value == 0) revert ZeroPledge();

        if (pledgedAmount[msg.sender] == 0) {
            contributorCount++;
        }

        pledged += msg.value;
        pledgedAmount[msg.sender] += msg.value;

        emit Pledge(msg.sender, msg.value, pledged);
    }
}
