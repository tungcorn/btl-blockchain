// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title Crowdfunding
 * @notice A secure, decentralized crowdfunding smart contract with target goal and deadline.
 * @dev Implements the Checks-Effects-Interactions (CEI) pattern, Reentrancy Guard,
 *      and Pull-over-Push payment architecture for safe individual refunds.
 */
contract Crowdfunding {
    // =============================================================
    //                           ERRORS
    // =============================================================
    error Unauthorized();
    error CampaignActive();
    error CampaignEnded();
    error GoalNotReached();
    error GoalAlreadyReached();
    error GoalCannotBeZero();
    error InvalidDuration();
    error ZeroPledge();
    error AlreadyClaimed();
    error NothingToRefund();
    error TransferFailed();
    error ReentrancyGuardTriggered();

    // =============================================================
    //                           EVENTS
    // =============================================================
    event Launch(address indexed creator, uint256 goal, uint64 startAt, uint64 endAt);
    event Pledge(address indexed backer, uint256 amount, uint256 totalPledged);
    event Unpledge(address indexed backer, uint256 amount, uint256 totalPledged);
    event Claim(address indexed creator, uint256 totalAmount);
    event Refund(address indexed backer, uint256 amount);
    event Sweep(address indexed creator, uint256 amount);

    // =============================================================
    //                        ENUMS & TYPES
    // =============================================================
    enum CampaignState {
        Active,      // Campaign is ongoing (time remaining, accepting pledges)
        Successful,  // Goal reached, waiting or ready for creator claim
        Failed,      // Deadline passed without reaching goal, refunds open
        Claimed      // Funds claimed by creator
    }

    // =============================================================
    //                       STORAGE VARIABLES
    // =============================================================
    /// @notice Creator and beneficiary of the campaign
    address public immutable creator;

    /// @notice Target funding goal in wei
    uint256 public immutable goal;

    /// @notice Total amount of wei pledged across all backers
    uint256 public pledged;

    /// @notice Campaign start timestamp (Unix epoch seconds)
    /// @dev uint64 (NOT uint32): uint32 overflows in Feb 2106 and silently truncates on cast.
    ///      Because these are `immutable` (embedded in bytecode, zero storage slots),
    ///      the extra 4 bytes only cost bytecode size — negligible vs. the safety win.
    uint64 public immutable startAt;

    /// @notice Campaign deadline timestamp (Unix epoch seconds, safe until year ~5.8e11)
    uint64 public immutable endAt;

    /// @notice Flag tracking if funds have been claimed by creator
    bool public claimed;

    /// @notice Reentrancy lock status (1 = Unlocked, 2 = Locked)
    uint8 private _reentrancyStatus;

    /// @notice Mapping of backer address to their contributed amount in wei
    mapping(address => uint256) public pledgedAmount;

    /// @notice Addresses with positive recorded pledges during the active phase
    /// @dev Full unpledge decrements this count; refund does not. Not an all-time
    ///      unique-backer count or a count of unrefunded backers after failure.
    uint256 public contributorCount;

    // =============================================================
    //                         MODIFIERS
    // =============================================================
    modifier onlyCreator() {
        // Chặn ngay mọi địa chỉ khác chủ dự án trước khi tốn gas chạy kiểm tra điều kiện
        if (msg.sender != creator) revert Unauthorized();
        _;
    }

    /**
     * @dev Custom storage-based defense-in-depth mutex; not an OpenZeppelin import.
     *      Does not require transient storage (EIP-1153), allowing pre-Cancun EVMs.
     *      Gas costs depend on compiled code and storage access; no fixed saving
     *      is claimed without a controlled benchmark. Applied to functions that
     *      transfer ETH (unpledge, claim, refund, sweep). The unguarded pledge and
     *      receive entry points perform no external calls; this modifier does not
     *      imply that every cross-function callback is rejected.
     */
    modifier nonReentrant() {
        if (_reentrancyStatus == 2) revert ReentrancyGuardTriggered();
        _reentrancyStatus = 2;
        _;
        _reentrancyStatus = 1;
    }

    // =============================================================
    //                        CONSTRUCTOR
    // =============================================================
    /**
     * @notice Initializes a new Crowdfunding campaign
     * @param _creator Address of the project creator / beneficiary
     * @param _goal Target amount of funds in wei
     * @param _durationSeconds Duration of campaign in seconds
     *
     * Khởi tạo chiến dịch gọi vốn mới (TV2 - Ngô Quang Tùng).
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
    //                      EXTERNAL FUNCTIONS
    // =============================================================

    /**
     * @notice Pledge ETH to the campaign while it is active
     * @dev No external calls are made here, so this entry point omits the guard.
     *      A receiver may call pledge during a pre-deadline unpledge callback;
     *      the new contribution is accounted for under the ordinary pledge rules.
     *      During claim/refund callbacks the deadline has already been reached,
     *      so pledge reverts CampaignEnded regardless of guard placement.
     *      No fixed gas saving or universal callback-safety claim is implied.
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
     * @notice Allows a backer to retract part or all of their pledge while the campaign is still active
     * @param _amount Amount of wei to retract
     */
    function unpledge(uint256 _amount) external nonReentrant {
        if (block.timestamp >= endAt) revert CampaignEnded();
        uint256 currentAmount = pledgedAmount[msg.sender];
        if (_amount == 0 || currentAmount < _amount) revert NothingToRefund();

        // Checks-Effects-Interactions Pattern
        pledged -= _amount;
        pledgedAmount[msg.sender] = currentAmount - _amount;

        if (currentAmount == _amount && contributorCount > 0) {
            contributorCount--;
        }

        emit Unpledge(msg.sender, _amount, pledged);

        // Interaction: External ETH transfer
        (bool success, ) = payable(msg.sender).call{value: _amount}("");
        if (!success) revert TransferFailed();
    }

    /**
     * @notice Allows the creator to withdraw funds if the goal was reached and deadline passed
     * @dev Sends address(this).balance (not just `pledged`) so accidentally or
     *      forcibly transferred ETH (including SELFDESTRUCT after EIP-6780) is
     *      included in this successful claim. Note the emitted totalAmount
     *      may exceed `pledged` when forced ETH is present — indexers beware.
     *      In a FAILED campaign the excess cannot go through here; the creator
     *      must use sweepExcessEther().
     *
     * Giải ngân quỹ cho chủ dự án khi chiến dịch thành công (TV2 - Ngô Quang Tùng).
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
     * @notice Allows individual backers to reclaim their contribution if the campaign failed
     * @dev Pull over Push pattern avoids DoS if one recipient reverts.
     *      Decrements `pledged` as well, preserving the core invariant
     *      `pledged == Σ pledgedAmount` (which sweepExcessEther() relies on).
     */
    function refund() external nonReentrant {
        if (block.timestamp < endAt) revert CampaignActive();
        if (pledged >= goal) revert GoalAlreadyReached();

        uint256 balance = pledgedAmount[msg.sender];
        if (balance == 0) revert NothingToRefund();

        // Checks-Effects-Interactions (CEI): Zero out balance BEFORE transfer
        pledgedAmount[msg.sender] = 0;
        pledged -= balance; // preserve invariant: pledged == Σ pledgedAmount

        emit Refund(msg.sender, balance);

        (bool success, ) = payable(msg.sender).call{value: balance}("");
        if (!success) revert TransferFailed();
    }

    /**
     * @notice Withdraws only the ETH balance that exceeds the accounted `pledged` total
     * @dev SELFDESTRUCT can force ETH here before or after EIP-6780; that EIP
     *      restricts code/storage deletion, not balance transfer. Excess ETH in
     *      a FAILED campaign is not paid out by refund(), because refund()
     *      pays strictly per pledgedAmount. Never touches backer funds: it reverts
     *      unless balance > pledged, so refunds always stay solvent.
     * @return swept The exact amount of excess wei transferred to the creator
     */
    function sweepExcessEther() external onlyCreator nonReentrant returns (uint256 swept) {
        if (address(this).balance <= pledged) revert NothingToRefund();

        swept = address(this).balance - pledged;

        emit Sweep(creator, swept);

        (bool success, ) = payable(creator).call{value: swept}("");
        if (!success) revert TransferFailed();
    }

    // =============================================================
    //                       VIEW FUNCTIONS
    // =============================================================

    /**
     * @notice Returns the current computed status of the campaign
     *
     * Tính động trạng thái chiến dịch (TV2 - Ngô Quang Tùng).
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
     * @notice Returns remaining time in seconds (0 if ended)
     */
    function timeLeft() external view returns (uint256) {
        if (block.timestamp >= endAt) return 0;               // tránh tràn số âm (underflow) khi đã qua hạn
        return endAt - block.timestamp;
    }

    /**
     * @notice Returns progress towards goal in basis points (10000 = 100%)
     */
    function progressBasisPoints() external view returns (uint256) {
        if (goal == 0) return 0;
        return (pledged * 10000) / goal;                      // dùng phần vạn (basis points) vì EVM không có số thực
    }

    // =============================================================
    //                       FALLBACK
    // =============================================================
    /// @dev Direct ETH transfers will automatically trigger pledge()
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
